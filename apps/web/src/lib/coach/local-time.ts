// Local-time helpers for the Coach. Deliberately free of `server-only` and of
// DB imports: the bundled stdio MCP server (src/coach-mcp) and the Anthropic
// loop both reach this through tools.ts, and the unit tests run it directly.
//
// The Coach must reason and speak in the user's own timezone. Two pieces:
//   - a "Now:" line for prompts (current local date, time, weekday, zone), and
//   - `addLocalTimestamps`, which decorates tool results with a `*_local`
//     sibling for every UTC ISO timestamp so the model never converts by hand.

/** Used when the user has no (valid) `user_settings.tz`. */
export const DEFAULT_COACH_TIME_ZONE = "America/New_York";

function isValidTimeZone(tz: string): boolean {
  try {
    new Intl.DateTimeFormat("en-US", { timeZone: tz });
    return true;
  } catch {
    return false;
  }
}

/** The user's IANA zone, or America/New_York when unset or invalid. */
export function resolveCoachTimeZone(tz: string | null | undefined): string {
  if (typeof tz !== "string") return DEFAULT_COACH_TIME_ZONE;
  const trimmed = tz.trim();
  return trimmed && isValidTimeZone(trimmed) ? trimmed : DEFAULT_COACH_TIME_ZONE;
}

// Building an Intl.DateTimeFormat is far more expensive than using one, and a
// tool result can hold hundreds of timestamps, so formatters are cached per
// zone for the life of the process.
const partsFormatters = new Map<string, Intl.DateTimeFormat>();

function partsFormatter(tz: string): Intl.DateTimeFormat {
  let formatter = partsFormatters.get(tz);
  if (!formatter) {
    formatter = new Intl.DateTimeFormat("en-CA", {
      timeZone: tz,
      year: "numeric",
      month: "2-digit",
      day: "2-digit",
      hour: "2-digit",
      minute: "2-digit",
      second: "2-digit",
      hour12: false,
    });
    partsFormatters.set(tz, formatter);
  }
  return formatter;
}

type LocalParts = {
  year: string;
  month: string;
  day: string;
  hour: string;
  minute: string;
  second: string;
};

function localParts(date: Date, tz: string): LocalParts | null {
  try {
    const parts = partsFormatter(tz).formatToParts(date);
    const get = (type: string) => parts.find((p) => p.type === type)?.value ?? "";
    let hour = get("hour");
    // Some ICU versions render midnight as "24".
    if (hour === "24") hour = "00";
    const out = {
      year: get("year"),
      month: get("month"),
      day: get("day"),
      hour,
      minute: get("minute"),
      second: get("second"),
    };
    return Object.values(out).every(Boolean) ? out : null;
  } catch {
    return null;
  }
}

/**
 * Format a UTC ISO timestamp as a naive local ISO (YYYY-MM-DDTHH:MM:SS) in the
 * given IANA zone. DST-correct through ICU. Returns null on missing input or
 * an invalid zone so the surrounding payload still serialises cleanly.
 */
export function formatLocalIso(utcIso: string | null, tz: string): string | null {
  if (!utcIso) return null;
  const date = new Date(utcIso);
  if (Number.isNaN(date.getTime())) return null;
  const p = localParts(date, tz);
  return p ? `${p.year}-${p.month}-${p.day}T${p.hour}:${p.minute}:${p.second}` : null;
}

/** Calendar date (YYYY-MM-DD) of `now` in the given zone. */
export function localDate(now: Date, tz: string): string {
  const p = localParts(now, tz);
  return p ? `${p.year}-${p.month}-${p.day}` : now.toISOString().slice(0, 10);
}

/** "UTC-05:00" / "UTC+05:30" / "UTC+00:00" for `now` in the given zone. */
export function utcOffsetLabel(now: Date, tz: string): string {
  const p = localParts(now, tz);
  if (!p) return "UTC+00:00";
  // Treat the local wall-clock as if it were UTC; the gap to the real instant
  // is the zone's offset. Truncate both to the minute so seconds don't matter.
  const asUtc = Date.UTC(
    Number(p.year),
    Number(p.month) - 1,
    Number(p.day),
    Number(p.hour),
    Number(p.minute),
  );
  const instant = Math.floor(now.getTime() / 60_000) * 60_000;
  const offsetMin = Math.round((asUtc - instant) / 60_000);
  const sign = offsetMin < 0 ? "-" : "+";
  const abs = Math.abs(offsetMin);
  const hh = String(Math.floor(abs / 60)).padStart(2, "0");
  const mm = String(abs % 60).padStart(2, "0");
  return `UTC${sign}${hh}:${mm}`;
}

const weekdayFormatters = new Map<string, Intl.DateTimeFormat>();

function weekdayName(now: Date, tz: string): string {
  let formatter = weekdayFormatters.get(tz);
  if (!formatter) {
    formatter = new Intl.DateTimeFormat("en-US", { timeZone: tz, weekday: "long" });
    weekdayFormatters.set(tz, formatter);
  }
  return formatter.format(now);
}

/**
 * The per-turn clock line, e.g.
 * "Now: Wednesday 2026-12-02 23:37 America/New_York (UTC-05:00)".
 */
export function formatNowLine(now: Date, tz: string): string {
  const p = localParts(now, tz);
  const date = p ? `${p.year}-${p.month}-${p.day}` : now.toISOString().slice(0, 10);
  const time = p ? `${p.hour}:${p.minute}` : now.toISOString().slice(11, 16);
  return `Now: ${weekdayName(now, tz)} ${date} ${time} ${tz} (${utcOffsetLabel(now, tz)})`;
}

// A full UTC (or explicit-offset) ISO instant. Naive strings such as the
// already-local `start_local`, and plain YYYY-MM-DD dates, never match.
const UTC_ISO = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}(?::\d{2}(?:\.\d+)?)?(?:Z|[+-]\d{2}:?\d{2})$/;

/** `start_utc` -> `start_local`; anything else -> `<field>_local`. */
function localKeyFor(key: string): string {
  return key.endsWith("_utc") ? `${key.slice(0, -4)}_local` : `${key}_local`;
}

const MAX_DEPTH = 12;

function decorate(value: unknown, tz: string, depth: number): unknown {
  if (depth > MAX_DEPTH || value === null || typeof value !== "object") return value;
  if (Array.isArray(value)) {
    let changed = false;
    const out = value.map((item) => {
      const next = decorate(item, tz, depth + 1);
      if (next !== item) changed = true;
      return next;
    });
    return changed ? out : value;
  }
  const source = value as Record<string, unknown>;
  const keys = Object.keys(source);
  let out: Record<string, unknown> | null = null;
  for (const key of keys) {
    const item = source[key];
    let next = item;
    if (typeof item === "string") {
      if (item.length >= 16 && UTC_ISO.test(item)) {
        const localKey = localKeyFor(key);
        // Never overwrite or duplicate: query_workouts already ships
        // start_local/end_local, and a row may carry its own `<field>_local`.
        if (!(localKey in source)) {
          const local = formatLocalIso(item, tz);
          if (local) {
            out ??= { ...source };
            out[localKey] = local;
          }
        }
      }
    } else if (item !== null && typeof item === "object") {
      next = decorate(item, tz, depth + 1);
      if (next !== item) {
        out ??= { ...source };
        out[key] = next;
      }
    }
  }
  return out ?? value;
}

/**
 * Return `value` with a `<field>_local` sibling next to every UTC ISO
 * timestamp string in it (nested objects and arrays included). The UTC field
 * is kept, plain dates and null values are left alone, an existing `_local`
 * key is never replaced, and the input is not mutated. Subtrees with nothing
 * to add are returned as-is, so the common no-timestamp case allocates nothing.
 */
export function addLocalTimestamps<T>(value: T, tz: string): T {
  return decorate(value, tz, 0) as T;
}
