import type {
  ActivityResponse,
  ActivitySession,
  ActivityWeek,
} from "@/app/api/ios/activity/contract";
import { shiftDate } from "@/lib/range";
import type { WorkoutSource } from "@/lib/workout-sources";

// Pure assembly of the Activity tab payload. No DB access: the route reads the
// rows (the same selection the workouts list uses) and hands them in, so the
// bucketing and records logic is testable with synthetic rows.

/**
 * Sessions shorter than this are dropped from the log, its totals, records and
 * the year counts. Whoop and HealthKit auto-detect false starts and blips (a
 * two-minute "run" before the real one); showing them splits a day's run into
 * "Two runs" and inflates the session count.
 */
export const MIN_SESSION_SEC = 3 * 60;

/**
 * A HealthKit-only session that overlaps another source's session by at least
 * this share of the shorter one is the same session logged twice. HealthKit
 * often labels it with a generic sport ("workout" against Whoop's "soccer"),
 * which the ingest sport match refuses to merge, so it is dropped here instead.
 */
export const DUPLICATE_OVERLAP = 0.8;

export const DEFAULT_WEEKS = 6;
export const MAX_WEEKS = 26;
/** Length of the weekly running-distance series. */
export const RUN_SERIES_WEEKS = 12;

/** Run sports as the data names them: Whoop "running", HealthKit "running". */
const RUN_SPORTS = new Set(["running", "trail running", "trail-running", "treadmill running"]);

export function isRunSport(sport: string | null | undefined): boolean {
  return RUN_SPORTS.has((sport ?? "").trim().toLowerCase());
}

/** The slice of a `workouts` row this payload needs. */
export type ActivityRow = {
  id: string;
  /** Stored local date; only used when the row has no start timestamp. */
  date: string;
  sport: string | null;
  duration_sec: number | null;
  avg_hr: number | null;
  strain: number | null;
  distance_m: number | null;
  start_utc: string | null;
};

export type ActivityInput = {
  now: Date;
  tz: string;
  rows: ActivityRow[];
  weeks: number;
  /** Only weeks starting strictly before this local date. */
  before: string | null;
  sources: Record<string, WorkoutSource[]>;
  routeIds: Set<string>;
  /** Ids of rows whose own source is HealthKit (not Whoop rows enriched by it). */
  healthKitOnlyIds?: Set<string>;
  /** Scored recovery by local date. */
  recovery: { date: string; recovery_score: number | null }[];
  /** Non-nap asleep hours by local date (one row per sleep). */
  sleep: { date: string; hours: number | null }[];
  /** Steps per local day (and walking distance where known), any order. */
  steps?: { date: string; steps: number; distance_m: number | null }[];
};

const dayFormatters = new Map<string, Intl.DateTimeFormat>();

function formatter(tz: string): Intl.DateTimeFormat {
  let f = dayFormatters.get(tz);
  if (!f) {
    f = new Intl.DateTimeFormat("en-CA", {
      timeZone: tz,
      year: "numeric",
      month: "2-digit",
      day: "2-digit",
    });
    dayFormatters.set(tz, f);
  }
  return f;
}

/** Calendar date at `instant` in `tz`. Unknown tz falls back to UTC. */
export function dateInTz(instant: Date, tz: string): string {
  try {
    return formatter(tz).format(instant);
  } catch {
    return formatter("UTC").format(instant);
  }
}

/** Monday of the calendar week containing `date`. */
export function weekStart(date: string): string {
  const dow = new Date(`${date}T00:00:00Z`).getUTCDay(); // 0 = Sunday
  return shiftDate(date, -((dow + 6) % 7));
}

type Session = ActivitySession & { isRun: boolean; sortKey: string };

function toSessions(input: ActivityInput): Session[] {
  const out: Session[] = [];
  for (const r of input.rows) {
    if (r.duration_sec == null || !(r.duration_sec >= MIN_SESSION_SEC)) continue;
    let date = r.date;
    // The instant, not the stored date, decides the local day: a session late
    // on Sunday evening is already Monday in UTC.
    if (r.start_utc) {
      const t = new Date(r.start_utc);
      if (!Number.isNaN(t.getTime())) date = dateInTz(t, input.tz);
    }
    if (!date) continue;
    const sport = r.sport ?? "Unknown";
    out.push({
      id: r.id,
      date,
      start: r.start_utc ?? null,
      sport,
      duration_sec: r.duration_sec,
      distance_m: r.distance_m != null && r.distance_m > 0 ? r.distance_m : null,
      strain: r.strain,
      avg_hr: r.avg_hr,
      sources: input.sources[r.id] ?? [],
      has_route: input.routeIds.has(r.id),
      isRun: isRunSport(r.sport),
      sortKey: r.start_utc ?? `${date}T00:00:00Z`,
    });
  }
  dropHealthKitDuplicates(out, input.healthKitOnlyIds ?? new Set());
  // Newest first; the id keeps equal timestamps in a stable order.
  out.sort((a, b) =>
    a.date !== b.date
      ? (a.date < b.date ? 1 : -1)
      : a.sortKey !== b.sortKey
        ? (a.sortKey < b.sortKey ? 1 : -1)
        : a.id < b.id
          ? -1
          : 1,
  );
  return out;
}

function span(s: Session): [number, number] | null {
  if (!s.start) return null;
  const t = Date.parse(s.start);
  return Number.isNaN(t) ? null : [t, t + s.duration_sec * 1000];
}

/** Removes, in place, HealthKit-only sessions that duplicate another source's. */
function dropHealthKitDuplicates(sessions: Session[], healthKitOnly: Set<string>): void {
  if (healthKitOnly.size === 0) return;
  const others = sessions
    .filter((s) => !healthKitOnly.has(s.id))
    .map(span)
    .filter((x): x is [number, number] => x != null);
  for (let i = sessions.length - 1; i >= 0; i--) {
    if (!healthKitOnly.has(sessions[i].id)) continue;
    const a = span(sessions[i]);
    if (!a) continue;
    const duplicate = others.some((b) => {
      const overlap = Math.min(a[1], b[1]) - Math.max(a[0], b[0]);
      return overlap > 0 && overlap >= DUPLICATE_OVERLAP * Math.min(a[1] - a[0], b[1] - b[0]);
    });
    if (duplicate) sessions.splice(i, 1);
  }
}

function mean(values: number[]): number | null {
  if (values.length === 0) return null;
  return values.reduce((a, b) => a + b, 0) / values.length;
}

function round(n: number | null, decimals: number): number | null {
  if (n == null) return null;
  const p = 10 ** decimals;
  return Math.round(n * p) / p;
}

function runMeters(s: Session): number {
  return s.isRun ? s.distance_m ?? 0 : 0;
}

/** The newest week start to return: the last Monday strictly before `before`. */
export function newestWeekStart(today: string, before: string | null): string {
  const current = weekStart(today);
  if (before == null) return current;
  const candidate = weekStart(shiftDate(before, -1));
  return candidate < current ? candidate : current;
}

export function buildActivity(input: ActivityInput): ActivityResponse {
  const today = dateInTz(input.now, input.tz);
  const currentWeek = weekStart(today);
  const sessions = toSessions(input);

  const newest = newestWeekStart(today, input.before);
  const weekStarts: string[] = [];
  for (let i = 0; i < input.weeks; i++) weekStarts.push(shiftDate(newest, -7 * i));
  const oldest = weekStarts[weekStarts.length - 1];

  const bySession = new Map<string, Session[]>();
  const runMetersByWeek = new Map<string, number>();
  for (const s of sessions) {
    const w = weekStart(s.date);
    const list = bySession.get(w);
    if (list) list.push(s);
    else bySession.set(w, [s]);
    if (s.isRun) runMetersByWeek.set(w, (runMetersByWeek.get(w) ?? 0) + runMeters(s));
  }

  const recoveryByWeek = new Map<string, number[]>();
  for (const r of input.recovery) {
    if (r.recovery_score == null || r.date > today) continue;
    const w = weekStart(r.date);
    const list = recoveryByWeek.get(w);
    if (list) list.push(r.recovery_score);
    else recoveryByWeek.set(w, [r.recovery_score]);
  }
  const sleepByWeek = new Map<string, number[]>();
  for (const s of input.sleep) {
    if (s.hours == null || s.date > today) continue;
    const w = weekStart(s.date);
    const list = sleepByWeek.get(w);
    if (list) list.push(s.hours);
    else sleepByWeek.set(w, [s.hours]);
  }

  const stepsByWeek = new Map<string, ActivityWeek["steps"]>();
  for (const d of input.steps ?? []) {
    if (d.date > today || !(d.steps > 0)) continue;
    const w = weekStart(d.date);
    const entry = { date: d.date, steps: d.steps, distance_m: d.distance_m };
    const list = stepsByWeek.get(w);
    if (list) list.push(entry);
    else stepsByWeek.set(w, [entry]);
  }
  for (const list of stepsByWeek.values()) list.sort((a, b) => (a.date < b.date ? -1 : 1));

  const weeks: ActivityWeek[] = weekStarts.map((start) => {
    const inWeek = bySession.get(start) ?? [];
    return {
      start,
      end: shiftDate(start, 6),
      is_current: start === currentWeek,
      sessions: inWeek.map(({ isRun: _r, sortKey: _k, ...s }) => {
        void _r;
        void _k;
        return s;
      }),
      totals: {
        sessions: inWeek.length,
        duration_sec: inWeek.reduce((sum, s) => sum + s.duration_sec, 0),
        run_distance_m: runMetersByWeek.get(start) ?? 0,
      },
      recovery_avg: round(mean(recoveryByWeek.get(start) ?? []), 1),
      sleep_avg_hours: round(mean(sleepByWeek.get(start) ?? []), 2),
      steps: stepsByWeek.get(start) ?? [],
    };
  });

  const run_distance_by_week: { start: string; distance_m: number }[] = [];
  const steps_by_week: ActivityResponse["steps_by_week"] = [];
  for (let i = RUN_SERIES_WEEKS - 1; i >= 0; i--) {
    const start = shiftDate(newest, -7 * i);
    run_distance_by_week.push({ start, distance_m: runMetersByWeek.get(start) ?? 0 });
    const days = stepsByWeek.get(start) ?? [];
    steps_by_week.push({
      start,
      avg_steps: days.length > 0 ? Math.round(days.reduce((sum, d) => sum + d.steps, 0) / days.length) : null,
    });
  }

  // Oldest session still unseen, so paging stops when history runs out.
  const earliest = sessions.length > 0 ? sessions[sessions.length - 1].date : null;
  const next_before = earliest != null && earliest < oldest ? oldest : null;

  return {
    today,
    week_start_day: "monday",
    weeks,
    run_distance_by_week,
    steps_by_week,
    records: buildRecords(sessions, today),
    year: buildYear(sessions, today),
    next_before,
  };
}

function buildRecords(sessions: Session[], today: string): ActivityResponse["records"] {
  // Longest run: all history. Ties go to the most recent run, whose previous
  // best then equals it ("matched your longest").
  const runs = sessions.filter((s) => s.isRun && s.distance_m != null); // newest first
  let longestAt = -1;
  runs.forEach((r, i) => {
    if (longestAt < 0 || (r.distance_m as number) > (runs[longestAt].distance_m as number)) {
      longestAt = i;
    }
  });
  let longest_run: ActivityResponse["records"]["longest_run"] = null;
  if (longestAt >= 0) {
    const longest = runs[longestAt];
    // `runs` is newest first, so everything after the record run is earlier.
    const earlier = runs.slice(longestAt + 1).map((r) => r.distance_m as number);
    longest_run = {
      workout_id: longest.id,
      date: longest.date,
      distance_m: longest.distance_m as number,
      previous_best_m: earlier.length > 0 ? Math.max(...earlier) : null,
    };
  }

  // Biggest running week of the current calendar year. A week that straddles
  // New Year counts only the runs dated inside the year.
  const yearPrefix = today.slice(0, 4);
  const perWeek = new Map<string, number>();
  for (const s of runs) {
    if (!s.date.startsWith(yearPrefix)) continue;
    const w = weekStart(s.date);
    perWeek.set(w, (perWeek.get(w) ?? 0) + (s.distance_m as number));
  }
  let bestStart: string | null = null;
  let bestMeters = 0;
  for (const [start, m] of perWeek) {
    if (m > bestMeters || (m === bestMeters && bestStart != null && start > bestStart)) {
      bestStart = start;
      bestMeters = m;
    }
  }
  let biggest_run_week: ActivityResponse["records"]["biggest_run_week"] = null;
  if (bestStart != null && bestMeters > 0) {
    let previous: number | null = null;
    for (const [start, m] of perWeek) {
      if (start >= bestStart) continue;
      if (previous == null || m > previous) previous = m;
    }
    biggest_run_week = { start: bestStart, distance_m: bestMeters, previous_best_m: previous };
  }

  return { longest_run, biggest_run_week };
}

function buildYear(sessions: Session[], today: string): ActivityResponse["year"] {
  const year = Number(today.slice(0, 4));
  const prefix = `${year}-`;
  const prevPrefix = `${year - 1}-`;
  let count = 0;
  let duration = 0;
  let runMetersTotal = 0;
  let previous = 0;
  const sports = new Map<string, number>();
  for (const s of sessions) {
    if (s.date.startsWith(prevPrefix)) previous++;
    if (!s.date.startsWith(prefix) || s.date > today) continue;
    count++;
    duration += s.duration_sec;
    runMetersTotal += runMeters(s);
    sports.set(s.sport, (sports.get(s.sport) ?? 0) + 1);
  }
  return {
    year,
    sessions: count,
    duration_sec: duration,
    run_distance_m: runMetersTotal,
    sports: [...sports.entries()]
      .map(([sport, n]) => ({ sport, sessions: n }))
      .sort((a, b) => b.sessions - a.sessions || (a.sport < b.sport ? -1 : 1)),
    previous_year_sessions: previous,
  };
}
