import "server-only";
/**
 * Keeps the `environment_daily` cache current for one location (flag
 * `ENVIRONMENT_PAGE=1`). Called from the Environment page in `after()`, so a
 * page view never waits on Open-Meteo; the page renders whatever is cached.
 *
 * Each run:
 *   1. Archive: every date in [backfillStart, today - ARCHIVE_LAG_DAYS] that
 *      has no archive row yet, grouped into spans of at most CHUNK_DAYS.
 *      The first run after the flag is turned on backfills the user's whole
 *      Whoop history (capped at MAX_BACKFILL_DAYS) in a handful of requests.
 *   2. Forecast: one request for the last week plus today, so recent nights
 *      have values before the archive catches up. Never overwrites archive.
 *   3. Air quality: every date never asked before, plus the last
 *      AQ_REFRESH_RECENT_DAYS (hours still filling in).
 *
 * A step that fails is logged and recorded; the others still run.
 * Frequency is bounded by a cooldown in `app_settings` (6h after success,
 * 1h after a failure, 10 min while a backfill gap remains) and a cross-
 * process setting lock, so concurrent page views make at most one run.
 */
import { shiftDate } from "@/lib/range";
import { parseDate } from "@/lib/whoop/upsert";
import { forModule } from "@/lib/logger";
import {
  acquireSettingLock,
  getEnvironmentRange,
  getSetting,
  releaseSettingLock,
  setSetting,
  upsertEnvironmentAirQuality,
  upsertEnvironmentWeather,
  type EnvironmentDayRow,
} from "@/lib/db";
import {
  ARCHIVE_LAG_DAYS,
  FORECAST_PAST_DAYS,
  buildAirQualityUrl,
  buildArchiveUrl,
  buildForecastUrl,
  fetchOpenMeteoJson,
  parseAirQualityHourly,
  parseWeatherDaily,
  type EnvironmentLocation,
  type FetchLike,
} from "./open-meteo";

const log = forModule("environment");

export const REFRESH_OK_COOLDOWN_MS = 6 * 60 * 60 * 1000;
export const REFRESH_FAIL_COOLDOWN_MS = 60 * 60 * 1000;
/** While cached history does not yet reach the backfill start. */
export const REFRESH_GAP_COOLDOWN_MS = 10 * 60 * 1000;
export const REFRESH_LOCK_TTL_MS = 3 * 60 * 1000;
/** ~5 years: the most history a backfill will ask for. */
export const MAX_BACKFILL_DAYS = 1827;
/** With no Whoop history yet, still show the last quarter's weather. */
export const DEFAULT_BACKFILL_DAYS = 90;
/** Maximum days per archive / air-quality request. */
export const CHUNK_DAYS = 366;
/** Bound on requests per step per run; the rest waits for the next run. */
export const MAX_CHUNKS_PER_STEP = 6;
/** Re-ask air quality for this many most-recent days on every run. */
export const AQ_REFRESH_RECENT_DAYS = 3;
/** Gaps of up to this many cached days are fetched through, not split. */
const MERGE_GAP_DAYS = 30;

export type RefreshState = {
  last_attempt: string;
  last_ok: string | null;
  status: "ok" | "error";
  error: string | null;
};

export function refreshStateKey(loc: EnvironmentLocation): string {
  return `environment_refresh:${loc.key}`;
}

function lockKey(loc: EnvironmentLocation): string {
  return `environment_refresh_lock:${loc.key}`;
}

export function readRefreshState(loc: EnvironmentLocation): RefreshState | null {
  const raw = getSetting(refreshStateKey(loc));
  if (!raw) return null;
  try {
    const v = JSON.parse(raw) as Partial<RefreshState>;
    if (typeof v.last_attempt !== "string") return null;
    return {
      last_attempt: v.last_attempt,
      last_ok: typeof v.last_ok === "string" ? v.last_ok : null,
      status: v.status === "error" ? "error" : "ok",
      error: typeof v.error === "string" ? v.error : null,
    };
  } catch {
    return null;
  }
}

/** Today's calendar date at the location. */
export function locationToday(loc: EnvironmentLocation, now: Date): string {
  return parseDate(now.toISOString(), loc.timezone);
}

/** Where the cache should start: the user's first Whoop day, capped. */
export function backfillStartFor(earliestWhoopDate: string | null, today: string): string {
  const floor = shiftDate(today, -(MAX_BACKFILL_DAYS - 1));
  if (!earliestWhoopDate) return shiftDate(today, -(DEFAULT_BACKFILL_DAYS - 1));
  return earliestWhoopDate < floor ? floor : earliestWhoopDate;
}

export type Span = { start: string; end: string };

function daysBetween(a: string, b: string): number {
  return Math.round((Date.parse(`${b}T00:00:00Z`) - Date.parse(`${a}T00:00:00Z`)) / 86_400_000);
}

/**
 * Turn a sorted list of needed dates into request spans: runs separated by
 * at most MERGE_GAP_DAYS are merged (re-fetching a few cached days is cheaper
 * than another request), then each run is cut into CHUNK_DAYS pieces.
 */
export function datesToSpans(dates: string[]): Span[] {
  const runs: Span[] = [];
  for (const d of dates) {
    const last = runs[runs.length - 1];
    if (last && daysBetween(last.end, d) <= MERGE_GAP_DAYS + 1) last.end = d;
    else runs.push({ start: d, end: d });
  }
  const out: Span[] = [];
  for (const r of runs) {
    let s = r.start;
    while (s <= r.end) {
      const e = shiftDate(s, CHUNK_DAYS - 1);
      out.push({ start: s, end: e < r.end ? e : r.end });
      s = shiftDate(s, CHUNK_DAYS);
    }
  }
  return out;
}

function eachDate(start: string, end: string): string[] {
  const out: string[] = [];
  for (let d = start; d <= end; d = shiftDate(d, 1)) out.push(d);
  return out;
}

export type RefreshPlan = { archive: Span[]; airQuality: Span[]; forecast: boolean };

/** Pure: what to fetch, given what is cached. Spans are capped per step. */
export function planRefresh(
  rows: EnvironmentDayRow[],
  backfillStart: string,
  today: string,
): RefreshPlan {
  const byDate = new Map(rows.map((r) => [r.date, r]));
  const archiveEnd = shiftDate(today, -ARCHIVE_LAG_DAYS);
  const archiveNeeded =
    backfillStart <= archiveEnd
      ? eachDate(backfillStart, archiveEnd).filter((d) => byDate.get(d)?.weather_source !== "archive")
      : [];
  const aqRecentStart = shiftDate(today, -(AQ_REFRESH_RECENT_DAYS - 1));
  const aqNeeded = eachDate(backfillStart, today).filter(
    (d) => d >= aqRecentStart || !byDate.get(d)?.aq_fetched_at,
  );
  return {
    archive: datesToSpans(archiveNeeded).slice(0, MAX_CHUNKS_PER_STEP),
    airQuality: datesToSpans(aqNeeded).slice(0, MAX_CHUNKS_PER_STEP),
    forecast: true,
  };
}

/** True when the cache has no archive row at or before the backfill start. */
export function hasBackfillGap(rows: EnvironmentDayRow[], backfillStart: string, today: string): boolean {
  const archiveEnd = shiftDate(today, -ARCHIVE_LAG_DAYS);
  if (backfillStart > archiveEnd) return false;
  const first = rows.find((r) => r.weather_source === "archive");
  return !first || first.date > backfillStart;
}

/** Pure cooldown decision. */
export function isRefreshDue(
  state: RefreshState | null,
  now: Date,
  backfillGap: boolean,
): boolean {
  if (!state) return true;
  const last = Date.parse(state.last_attempt);
  if (!Number.isFinite(last)) return true;
  const elapsed = now.getTime() - last;
  if (state.status === "error") return elapsed >= REFRESH_FAIL_COOLDOWN_MS;
  if (backfillGap) return elapsed >= REFRESH_GAP_COOLDOWN_MS;
  return elapsed >= REFRESH_OK_COOLDOWN_MS;
}

export type RefreshResult = {
  ran: boolean;
  archiveDays: number;
  forecastDays: number;
  airQualityDays: number;
  errors: string[];
};

function errText(err: unknown): string {
  const msg = err instanceof Error ? err.message : String(err);
  return msg.slice(0, 300);
}

/**
 * Run one refresh now (no cooldown check). Holds a cross-process setting
 * lock; returns `ran: false` if another run holds it.
 */
export async function runEnvironmentRefresh(opts: {
  loc: EnvironmentLocation;
  backfillStart: string;
  now?: Date;
  fetchImpl?: FetchLike;
}): Promise<RefreshResult> {
  const { loc, backfillStart } = opts;
  const now = opts.now ?? new Date();
  const fetchImpl = opts.fetchImpl ?? fetch;
  const result: RefreshResult = { ran: false, archiveDays: 0, forecastDays: 0, airQualityDays: 0, errors: [] };
  const lock = acquireSettingLock(lockKey(loc), REFRESH_LOCK_TTL_MS);
  if (!lock) return result;
  result.ran = true;
  const today = locationToday(loc, now);
  const fetchedAt = now.toISOString();
  try {
    const rows = getEnvironmentRange(loc.key, backfillStart, today);
    const plan = planRefresh(rows, backfillStart, today);

    for (const span of plan.archive) {
      try {
        const days = parseWeatherDaily(
          await fetchOpenMeteoJson(buildArchiveUrl(loc, span.start, span.end), fetchImpl),
        );
        upsertEnvironmentWeather(loc.key, days, "archive", fetchedAt);
        result.archiveDays += days.length;
      } catch (err) {
        result.errors.push(`archive ${span.start}..${span.end}: ${errText(err)}`);
      }
    }

    if (plan.forecast) {
      try {
        const forecastStart = shiftDate(today, -FORECAST_PAST_DAYS);
        // The forecast response also carries tomorrow onward on some
        // settings; keep only past days and today.
        const days = parseWeatherDaily(
          await fetchOpenMeteoJson(buildForecastUrl(loc), fetchImpl),
        ).filter((d) => d.date >= forecastStart && d.date <= today);
        upsertEnvironmentWeather(loc.key, days, "forecast", fetchedAt);
        result.forecastDays += days.length;
      } catch (err) {
        result.errors.push(`forecast: ${errText(err)}`);
      }
    }

    for (const span of plan.airQuality) {
      try {
        const days = parseAirQualityHourly(
          await fetchOpenMeteoJson(buildAirQualityUrl(loc, span.start, span.end), fetchImpl),
        ).filter((d) => d.date >= span.start && d.date <= span.end);
        upsertEnvironmentAirQuality(loc.key, days, fetchedAt);
        result.airQualityDays += days.length;
      } catch (err) {
        result.errors.push(`air-quality ${span.start}..${span.end}: ${errText(err)}`);
      }
    }
  } catch (err) {
    result.errors.push(errText(err));
  } finally {
    const prev = readRefreshState(loc);
    const ok = result.errors.length === 0;
    const state: RefreshState = {
      last_attempt: fetchedAt,
      last_ok: ok ? fetchedAt : prev?.last_ok ?? null,
      status: ok ? "ok" : "error",
      error: ok ? null : result.errors[0],
    };
    setSetting(refreshStateKey(loc), JSON.stringify(state));
    releaseSettingLock(lock);
  }
  if (result.errors.length > 0) {
    log.warn({ location: loc.key, errors: result.errors.slice(0, 3) }, "environment_refresh_partial_failure");
  } else {
    log.info(
      {
        location: loc.key,
        archive_days: result.archiveDays,
        forecast_days: result.forecastDays,
        aq_days: result.airQualityDays,
      },
      "environment_refresh_ok",
    );
  }
  return result;
}

let inFlight: Promise<RefreshResult> | null = null;

/** In-process de-dup around `runEnvironmentRefresh`; never throws. */
export function refreshEnvironmentInBackground(opts: {
  loc: EnvironmentLocation;
  backfillStart: string;
}): Promise<RefreshResult | null> {
  if (!inFlight) {
    inFlight = runEnvironmentRefresh(opts).finally(() => {
      inFlight = null;
    });
  }
  return inFlight.catch((err) => {
    log.error({ location: opts.loc.key, err: errText(err) }, "environment_refresh_failed");
    return null;
  });
}
