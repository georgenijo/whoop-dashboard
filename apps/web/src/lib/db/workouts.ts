import "server-only";
import { dateRangeClause } from "./connection";
import { forUser } from "./scoped";
import type { WorkoutSourceMarker } from "@/lib/workout-sources";

export type WorkoutRow = {
  id: string;
  date: string;
  sport: string | null;
  duration_sec: number | null;
  avg_hr: number | null;
  max_hr: number | null;
  strain: number | null;
  kilojoule: number | null;
  distance_m: number | null;
  zone_0_ms: number | null;
  zone_1_ms: number | null;
  zone_2_ms: number | null;
  zone_3_ms: number | null;
  zone_4_ms: number | null;
  zone_5_ms: number | null;
  // UTC ISO timestamps pulled from raw JSON. Local-time variants
  // (`start_local`/`end_local`) are derived at the coach-tool boundary using
  // the user's IANA tz from `user_settings`; rows surfaced to the dashboard
  // page don't need them and they remain optional on the type.
  start_utc: string | null;
  end_utc: string | null;
  start_local?: string | null;
  // Coach-tool boundary only: distance converted into the user's preferred
  // unit (see lib/coach/distance-unit.ts).
  distance_unit?: "km" | "mi";
  distance_in_unit?: number | null;
  end_local?: string | null;
};

const WORKOUT_COLUMNS =
  "id, date, sport, duration_sec, avg_hr, max_hr, strain, kilojoule, distance_m, zone_0_ms, zone_1_ms, zone_2_ms, zone_3_ms, zone_4_ms, zone_5_ms, json_extract(raw, '$.start') AS start_utc, json_extract(raw, '$.end') AS end_utc";

// Workouts run 1-3/day, so 500 = ~6 months — covers any reasonable single-query use.
const DEFAULT_WORKOUTS_LIMIT = 50;
const MAX_WORKOUTS_LIMIT = 500;

export function sanitizeLimit(limit: unknown): number {
  if (typeof limit !== "number" || !Number.isFinite(limit)) {
    return DEFAULT_WORKOUTS_LIMIT;
  }
  const floored = Math.floor(limit);
  if (floored <= 0) return DEFAULT_WORKOUTS_LIMIT;
  return Math.min(floored, MAX_WORKOUTS_LIMIT);
}

export type TodayWorkoutRow = WorkoutRow & {
  start_time: string | null;
};

export type TodayStrainAggregate = {
  total_kilojoule: number | null;
  workout_count: number;
  avg_hr: number | null;
  max_hr: number | null;
};

/**
 * Workouts whose user-local date == `today` (YYYY-MM-DD).
 *
 * Includes `start_time` lifted from the `raw` JSON column so the UI can show
 * "started at HH:mm" without a follow-up read. DESC order so the most recent
 * workout sits at the top of the list.
 */
export function getTodayWorkouts(
  userId: number,
  today: string,
): TodayWorkoutRow[] {
  return forUser(userId).all<TodayWorkoutRow>(
    `SELECT ${WORKOUT_COLUMNS}, json_extract(raw, '$.start') AS start_time
     FROM workouts WHERE date = ? AND user_id = ? ORDER BY start_time DESC`,
    today,
  );
}

/**
 * Aggregate of today's workouts: total kJ, count, and HR averages.
 * `avg_hr` is the average of per-workout averages (good enough for a tile),
 * `max_hr` is the actual max across all of today's workouts.
 */
export function getTodayStrainAggregate(
  userId: number,
  today: string,
): TodayStrainAggregate {
  const row = forUser(userId).get<{
    total_kj: number | null;
    n: number;
    avg_hr: number | null;
    max_hr: number | null;
  }>(
    `SELECT
       SUM(kilojoule) AS total_kj,
       COUNT(*) AS n,
       AVG(avg_hr) AS avg_hr,
       MAX(max_hr) AS max_hr
     FROM workouts WHERE date = ? AND user_id = ?`,
    today,
  );
  return {
    total_kilojoule: row?.total_kj ?? null,
    workout_count: row?.n ?? 0,
    avg_hr: row?.avg_hr ?? null,
    max_hr: row?.max_hr ?? null,
  };
}

/**
 * Single workout by its primary key, scoped to the owner. Returns `undefined`
 * when the id is unknown OR belongs to another user — callers map that to a
 * 404 (`notFound()`), so cross-tenant ids are indistinguishable from missing.
 */
export function getWorkoutById(
  userId: number,
  id: string,
): WorkoutRow | undefined {
  return forUser(userId).get<WorkoutRow>(
    `SELECT ${WORKOUT_COLUMNS} FROM workouts WHERE id = ? AND user_id = ?`,
    id,
  );
}

// Per-second HR stream downsampled by the HealthKit ingest (see
// docs/design/healthkit-workouts/CONTRACT.md). `bpm[i]` is the HR at
// `start_offset_sec + i*interval_sec` seconds in; nulls mark gaps.
export type WorkoutHrSeries = {
  interval_sec: number;
  start_offset_sec: number;
  bpm: (number | null)[];
};

/**
 * Parsed HR stream for a workout, or `null` when absent.
 *
 * The `hr_series` column is added by the HealthKit ingest migration (T1) and
 * may not exist in older schemas — this tolerates a missing column gracefully
 * (PRAGMA gate) so the route builds/runs before that migration lands. Goes
 * through `forUser().read()` so the manual prepared statement stays tenant-
 * scoped (we bind `user_id` ourselves).
 */
export function getWorkoutHrSeries(
  userId: number,
  id: string,
): WorkoutHrSeries | null {
  return (
    forUser(userId).read((db, uid) => {
      const hasColumn = (
        db.prepare("PRAGMA table_info(workouts)").all() as { name: string }[]
      ).some((c) => c.name === "hr_series");
      if (!hasColumn) return null;
      const row = db
        .prepare("SELECT hr_series FROM workouts WHERE id = ? AND user_id = ?")
        .get(id, uid) as { hr_series: string | null } | undefined;
      if (!row?.hr_series) return null;
      try {
        const parsed = JSON.parse(row.hr_series) as WorkoutHrSeries;
        if (!parsed || !Array.isArray(parsed.bpm)) return null;
        return parsed;
      } catch {
        return null;
      }
    }) ?? null
  );
}

/**
 * Provenance of a workout row: `'whoop'`, `'healthkit'`, or `null` when the
 * `source` column doesn't exist yet (pre-migration). PRAGMA-gated like
 * `getWorkoutHrSeries` so reads tolerate the older schema; tenant-scoped via
 * `forUser().read()`.
 */
export function getWorkoutSource(userId: number, id: string): string | null {
  return (
    forUser(userId).read((db, uid) => {
      const hasColumn = (
        db.prepare("PRAGMA table_info(workouts)").all() as { name: string }[]
      ).some((c) => c.name === "source");
      if (!hasColumn) return null;
      const row = db
        .prepare("SELECT source FROM workouts WHERE id = ? AND user_id = ?")
        .get(id, uid) as { source: string | null } | undefined;
      return row?.source ?? null;
    }) ?? null
  );
}

export type WorkoutDetail = {
  workout: WorkoutRow;
  hrSeries: WorkoutHrSeries | null;
  /** `'whoop'`, `'healthkit'`, or `null` before the `source` column exists. */
  source: string | null;
};

/**
 * Everything the workout detail page needs for one row, in one scoped read:
 * the row, its parsed HR stream and its provenance. Replaces three separate
 * calls (`getWorkoutById` + `getWorkoutHrSeries` + `getWorkoutSource`) that each
 * re-read the same row. Same semantics as those: `undefined` when the id is
 * unknown or owned by another user; `hr_series` / `source` degrade to `null`
 * when their column is missing (pre-migration schema) or unusable.
 */
export function getWorkoutDetail(
  userId: number,
  id: string,
): WorkoutDetail | undefined {
  return (
    forUser(userId).read((db, uid) => {
      const cols = new Set(
        (db.prepare("PRAGMA table_info(workouts)").all() as { name: string }[]).map(
          (c) => c.name,
        ),
      );
      const extra = [
        cols.has("hr_series") ? "hr_series" : "NULL AS hr_series",
        cols.has("source") ? "source" : "NULL AS source",
      ].join(", ");
      const row = db
        .prepare(
          `SELECT ${WORKOUT_COLUMNS}, ${extra} FROM workouts WHERE id = ? AND user_id = ?`,
        )
        .get(id, uid) as
        | (WorkoutRow & { hr_series: string | null; source: string | null })
        | undefined;
      if (!row) return undefined;
      const { hr_series, source, ...workout } = row;
      let hrSeries: WorkoutHrSeries | null = null;
      if (hr_series) {
        try {
          const parsed = JSON.parse(hr_series) as WorkoutHrSeries;
          if (parsed && Array.isArray(parsed.bpm)) hrSeries = parsed;
        } catch {
          hrSeries = null;
        }
      }
      return { workout, hrSeries, source: source ?? null };
    }) ?? undefined
  );
}

export type WorkoutsRangeResult = {
  rows: WorkoutRow[];
  truncated: boolean;
  total_count: number;
};

/**
 * Optional per-sport filter shared by the Stats aggregations (issue #430).
 * Matches the same `COALESCE(sport, 'Unknown')` label `getSportBreakdown`
 * groups by, so every row the Stats page lists — including "Unknown" for
 * NULL-sport workouts — drills down to exactly the sessions it counted.
 * Returns an empty clause when no sport is given.
 */
function sportFilter(sport: string | undefined): { clause: string; params: string[] } {
  if (sport === undefined) return { clause: "", params: [] };
  return { clause: " AND COALESCE(sport, 'Unknown') = ?", params: [sport] };
}

/**
 * Uncapped rows for user-facing range visualizations, newest first. Pass
 * `sport` to restrict to one sport (the `/stats/[sport]` session list).
 */
export function getWorkoutRowsRange(
  userId: number,
  startDate: string,
  endDate: string,
  sport?: string,
): WorkoutRow[] {
  const range = dateRangeClause(startDate, endDate);
  const bySport = sportFilter(sport);
  return forUser(userId).all<WorkoutRow>(
    `SELECT ${WORKOUT_COLUMNS} FROM workouts WHERE ${range.clause}${bySport.clause} AND user_id = ? ORDER BY date DESC, start_utc DESC`,
    ...range.params,
    ...bySport.params,
  );
}

/**
 * Provenance (`source`, HealthKit link) for every workout in a date range, in
 * ONE scoped read — feeds the per-row source badges on /workouts. Kept apart
 * from `WORKOUT_COLUMNS` so Coach tool payloads are unchanged. Columns added by
 * later migrations degrade to "unknown" on a pre-migration schema.
 */
export function getWorkoutSourceMarkers(
  userId: number,
  startDate: string,
  endDate: string,
): Map<string, WorkoutSourceMarker> {
  const out = new Map<string, WorkoutSourceMarker>();
  const range = dateRangeClause(startDate, endDate);
  forUser(userId).read((db, uid) => {
    const cols = new Set(
      (db.prepare("PRAGMA table_info(workouts)").all() as { name: string }[]).map((c) => c.name),
    );
    const source = cols.has("source") ? "source" : "NULL AS source";
    const external = cols.has("external_id") ? "external_id" : "NULL AS external_id";
    const rows = db
      .prepare(
        `SELECT id, ${source}, ${external} FROM workouts WHERE ${range.clause} AND user_id = ?`,
      )
      .all(...range.params, uid) as {
      id: string;
      source: string | null;
      external_id: string | null;
    }[];
    for (const r of rows) {
      out.set(r.id, {
        source: r.source,
        hasHealthKitLink: r.source !== "healthkit" && r.external_id != null && r.external_id !== "",
      });
    }
  });
  return out;
}

/**
 * Cap an already-fetched, uncapped range (`getWorkoutRowsRange`) the way
 * `getWorkoutsRange` does, without a second query. The input is complete, so
 * `total_count` is exact.
 */
export function capWorkoutRows(rows: WorkoutRow[]): WorkoutsRangeResult {
  return {
    rows: rows.length <= MAX_WORKOUTS_LIMIT ? rows : rows.slice(0, MAX_WORKOUTS_LIMIT),
    truncated: rows.length > MAX_WORKOUTS_LIMIT,
    total_count: rows.length,
  };
}

// Caps Coach `query_workouts` payloads. Without this, a 5-year range from the
// LLM dumps every workout into the tool result and balloons token cost.
// Fetches LIMIT+1 so a count > LIMIT trips truncated without a separate
// COUNT(*) round-trip; total_count then resolves via COUNT only when needed.
export function getWorkoutsRange(
  userId: number,
  startDate: string,
  endDate: string,
  sport: string | null = null,
): WorkoutsRangeResult {
  const range = dateRangeClause(startDate, endDate);
  const filter = sportClause(sport);
  const params = [...range.params, ...filter.params];
  const fetched = forUser(userId).all<WorkoutRow>(
    `SELECT ${WORKOUT_COLUMNS} FROM workouts WHERE ${range.clause}${filter.clause} AND user_id = ? ORDER BY date DESC LIMIT ${MAX_WORKOUTS_LIMIT + 1}`,
    ...params,
  );

  if (fetched.length <= MAX_WORKOUTS_LIMIT) {
    return {
      rows: fetched,
      truncated: false,
      total_count: fetched.length,
    };
  }

  const rows = fetched.slice(0, MAX_WORKOUTS_LIMIT);
  const countRow = forUser(userId).get<{ c: number }>(
    `SELECT COUNT(*) AS c FROM workouts WHERE ${range.clause}${filter.clause} AND user_id = ?`,
    ...params,
  );
  return {
    rows,
    truncated: true,
    total_count: countRow?.c ?? rows.length,
  };
}

/**
 * Coach `sport` filter: case-insensitive and partial, so "run" matches
 * "running" and "lifting" matches "weightlifting" and "powerlifting". Stored
 * sports are lowercase slugs ("snow-shoveling"), so spaces become hyphens.
 * LIKE wildcards in the request are escaped and match literally.
 */
function sportClause(sport: string | null | undefined): { clause: string; params: string[] } {
  const needle = sport?.trim().toLowerCase().replace(/\s+/g, "-");
  if (!needle) return { clause: "", params: [] };
  const escaped = needle.replace(/[\\%_]/g, (c) => `\\${c}`);
  return { clause: " AND LOWER(sport) LIKE ? ESCAPE '\\'", params: [`%${escaped}%`] };
}

/** Distinct sports in a range, most frequent first (used when a filter matches nothing). */
export function getWorkoutSportsInRange(userId: number, startDate: string, endDate: string): string[] {
  const range = dateRangeClause(startDate, endDate);
  return forUser(userId)
    .all<{ sport: string }>(
      `SELECT sport FROM workouts WHERE ${range.clause} AND sport IS NOT NULL AND user_id = ? GROUP BY sport ORDER BY COUNT(*) DESC`,
      ...range.params,
    )
    .map((r) => r.sport);
}

export type WorkoutPeriod = "week" | "month";

/** One period x sport bucket of the Coach's trend view of `query_workouts`. */
export type WorkoutPeriodSummary = {
  /** "YYYY-MM" for months; the Monday that starts the week for weeks. */
  period: string;
  sport: string | null;
  workouts: number;
  duration_sec: number | null;
  distance_m: number | null;
  /** Elapsed time and distance of the workouts that recorded a distance, for pace. */
  paced_duration_sec: number | null;
  paced_distance_m: number | null;
  /** Fastest single-workout average pace (elapsed) among workouts of 1 km or more. */
  best_pace_s_per_km: number | null;
  avg_hr: number | null;
  max_hr: number | null;
  avg_strain: number | null;
  kilojoule: number | null;
  zone_2_ms: number | null;
  zone_4_5_ms: number | null;
};

export type WorkoutPeriodSummaryResult = {
  periods: WorkoutPeriodSummary[];
  /** Workouts in the range that match the filter, including any in dropped periods. */
  total_workouts: number;
  truncated: boolean;
};

// A trend over 5 years of weeks for one sport, or ~2 years of months across
// ten sports. Past this the oldest buckets are dropped.
export const MAX_WORKOUT_PERIODS = 260;

const PERIOD_EXPR: Record<WorkoutPeriod, string> = {
  month: "substr(date, 1, 7)",
  // Monday-start weeks: step back (weekday + 6) % 7 days, where %w is 0 = Sunday.
  week: "date(date, '-' || ((CAST(strftime('%w', date) AS INTEGER) + 6) % 7) || ' days')",
};

/**
 * Per-period, per-sport aggregates over a whole range with no workout cap, so
 * a multi-year progress question costs one small read instead of paging
 * through capped raw rows. Oldest period first.
 */
export function getWorkoutPeriodSummaries(
  userId: number,
  startDate: string,
  endDate: string,
  period: WorkoutPeriod,
  sport: string | null = null,
): WorkoutPeriodSummaryResult {
  const range = dateRangeClause(startDate, endDate);
  const filter = sportClause(sport);
  const params = [...range.params, ...filter.params];
  const fetched = forUser(userId).all<WorkoutPeriodSummary>(
    `SELECT ${PERIOD_EXPR[period]} AS period, sport,
       COUNT(*) AS workouts,
       SUM(duration_sec) AS duration_sec,
       SUM(distance_m) AS distance_m,
       SUM(CASE WHEN distance_m > 0 AND duration_sec > 0 THEN duration_sec END) AS paced_duration_sec,
       SUM(CASE WHEN distance_m > 0 AND duration_sec > 0 THEN distance_m END) AS paced_distance_m,
       MIN(CASE WHEN distance_m >= 1000 AND duration_sec > 0 THEN duration_sec * 1000.0 / distance_m END) AS best_pace_s_per_km,
       AVG(avg_hr) AS avg_hr,
       MAX(max_hr) AS max_hr,
       AVG(strain) AS avg_strain,
       SUM(kilojoule) AS kilojoule,
       SUM(zone_2_ms) AS zone_2_ms,
       -- NULL (not 0) when neither zone was recorded, e.g. Garmin-only rows.
       SUM(CASE WHEN zone_4_ms IS NULL AND zone_5_ms IS NULL THEN NULL
                ELSE COALESCE(zone_4_ms, 0) + COALESCE(zone_5_ms, 0) END) AS zone_4_5_ms
     FROM workouts WHERE ${range.clause}${filter.clause} AND user_id = ?
     GROUP BY 1, sport
     ORDER BY 1 DESC, workouts DESC, sport
     LIMIT ${MAX_WORKOUT_PERIODS + 1}`,
    ...params,
  );
  const truncated = fetched.length > MAX_WORKOUT_PERIODS;
  // Oldest period first; within a period, the most frequent sport first.
  const periods = (truncated ? fetched.slice(0, MAX_WORKOUT_PERIODS) : fetched).sort(
    (a, b) =>
      a.period.localeCompare(b.period) ||
      b.workouts - a.workouts ||
      (a.sport ?? "").localeCompare(b.sport ?? ""),
  );
  const total = truncated
    ? forUser(userId).get<{ c: number }>(
        `SELECT COUNT(*) AS c FROM workouts WHERE ${range.clause}${filter.clause} AND user_id = ?`,
        ...params,
      )?.c ?? 0
    : periods.reduce((sum, p) => sum + p.workouts, 0);
  return { periods, total_workouts: total, truncated };
}

// ===========================================================================
// Stats / History aggregations (issue #428, T5)
//
// All reads route through forUser() so the CI scoped.test stays green. SUM()
// over an all-NULL column returns NULL in SQLite, which we deliberately let
// flow through as `null` — the Stats page renders "—" for absent metrics
// (e.g. distance, which Whoop straps don't capture) rather than a fake 0.
// ===========================================================================

export type AllTimeStats = {
  workouts: number;
  activeSeconds: number | null;
  distanceMeters: number | null;
  kilojoules: number | null;
};

/** Lifetime totals across every workout the user owns. */
export function getAllTimeStats(userId: number): AllTimeStats {
  const row = forUser(userId).get<{
    n: number;
    active_sec: number | null;
    dist_m: number | null;
    kj: number | null;
  }>(
    `SELECT COUNT(*) AS n,
            SUM(duration_sec) AS active_sec,
            SUM(distance_m) AS dist_m,
            SUM(kilojoule) AS kj
       FROM workouts WHERE user_id = ?`,
  );
  return {
    workouts: row?.n ?? 0,
    activeSeconds: row?.active_sec ?? null,
    distanceMeters: row?.dist_m ?? null,
    kilojoules: row?.kj ?? null,
  };
}

export type YoyMetric = {
  current: number | null;
  prior: number | null;
  /** current − prior; null when either side has no data. */
  delta: number | null;
  /** per-month values of the current period, for a sparkline. */
  spark: number[];
};

export type YearComparison = {
  year: number;
  priorYear: number;
  /** human label for the same-period window, e.g. "Jan 1 – Jun 28". */
  periodLabel: string;
  workouts: YoyMetric;
  distanceMeters: YoyMetric;
  activeHours: YoyMetric;
  calories: YoyMetric;
};

type PeriodAgg = {
  n: number;
  dist: number | null;
  dur: number | null;
  kj: number | null;
};

const KJ_PER_KCAL = 4.184;

function pad2(n: number): string {
  return String(n).padStart(2, "0");
}

/**
 * Same-period year-over-year: Jan 1 → today's month/day of `year` vs the
 * identical window in `year - 1`. The MM-DD cutoff is derived from the server's
 * local "now" so the comparison is apples-to-apples mid-year.
 *
 * Each metric carries a per-month `spark` array (current period) for the
 * inline sparkline. Distance falls back to `null`/empty when no rows carry
 * `distance_m` — the page shows "—" rather than a fabricated 0.
 */
export function getYearComparison(userId: number, year: number): YearComparison {
  const now = new Date();
  const mmdd = `${pad2(now.getMonth() + 1)}-${pad2(now.getDate())}`;

  const period = (y: number): PeriodAgg => {
    const row = forUser(userId).get<PeriodAgg>(
      `SELECT COUNT(*) AS n,
              SUM(distance_m) AS dist,
              SUM(duration_sec) AS dur,
              SUM(kilojoule) AS kj
         FROM workouts
        WHERE date >= ? AND date <= ? AND user_id = ?`,
      `${y}-01-01`,
      `${y}-${mmdd}`,
    );
    return {
      n: row?.n ?? 0,
      dist: row?.dist ?? null,
      dur: row?.dur ?? null,
      kj: row?.kj ?? null,
    };
  };

  const months = forUser(userId).all<{
    ym: string;
    n: number;
    dist: number | null;
    dur: number | null;
    kj: number | null;
  }>(
    `SELECT substr(date, 1, 7) AS ym,
            COUNT(*) AS n,
            SUM(distance_m) AS dist,
            SUM(duration_sec) AS dur,
            SUM(kilojoule) AS kj
       FROM workouts
      WHERE date >= ? AND date <= ? AND user_id = ?
      GROUP BY ym ORDER BY ym`,
    `${year}-01-01`,
    `${year}-${mmdd}`,
  );

  const cur = period(year);
  const prior = period(year - 1);

  const metric = (
    curVal: number | null,
    priorVal: number | null,
    spark: number[],
  ): YoyMetric => ({
    current: curVal,
    prior: priorVal,
    delta:
      curVal != null && priorVal != null ? curVal - priorVal : null,
    spark,
  });

  const distSpark = months.some((m) => m.dist != null)
    ? months.map((m) => m.dist ?? 0)
    : [];

  return {
    year,
    priorYear: year - 1,
    periodLabel: `Jan 1 – ${now.toLocaleDateString("en-US", { month: "short", day: "numeric" })}`,
    workouts: metric(cur.n, prior.n, months.map((m) => m.n)),
    distanceMeters: metric(cur.dist, prior.dist, distSpark),
    activeHours: metric(
      cur.dur != null ? cur.dur / 3600 : null,
      prior.dur != null ? prior.dur / 3600 : null,
      months.map((m) => (m.dur ?? 0) / 3600),
    ),
    calories: metric(
      cur.kj != null ? cur.kj / KJ_PER_KCAL : null,
      prior.kj != null ? prior.kj / KJ_PER_KCAL : null,
      months.map((m) => (m.kj ?? 0) / KJ_PER_KCAL),
    ),
  };
}

export type SportBreakdownRow = { sport: string; count: number };

/**
 * Workout counts per sport within `[startDate, endDate]`, busiest first.
 * Powers the "By sport" bar list; the range pills choose the window.
 */
export function getSportBreakdown(
  userId: number,
  startDate: string,
  endDate: string,
): SportBreakdownRow[] {
  return forUser(userId).all<SportBreakdownRow>(
    `SELECT COALESCE(sport, 'Unknown') AS sport, COUNT(*) AS count
       FROM workouts
      WHERE date >= ? AND date <= ? AND user_id = ?
      GROUP BY sport ORDER BY count DESC, sport ASC`,
    startDate,
    endDate,
  );
}

export type PersonalRecord = { value: number | null; meta: string | null };

export type PersonalRecords = {
  /** longest single session, in seconds */
  longestSessionSec: PersonalRecord;
  /** most kilojoules burned in one session */
  mostKilojoules: PersonalRecord;
  highestStrain: PersonalRecord;
  /** biggest training week, total seconds */
  biggestWeekSec: PersonalRecord;
  /** top max-HR across all sessions, bpm */
  topHr: PersonalRecord;
  /** most sessions logged in a single calendar month */
  mostSessionsMonth: PersonalRecord;
};

function fmtRecordDate(date: string): string {
  return new Date(date + "T00:00:00").toLocaleDateString("en-US", {
    month: "short",
    day: "numeric",
    year: "numeric",
  });
}

function fmtMonthLabel(ym: string): string {
  return new Date(ym + "-01T00:00:00").toLocaleDateString("en-US", {
    month: "long",
    year: "numeric",
  });
}

/** All-time personal bests. Each record is `null` when no qualifying row exists. */
export function getPersonalRecords(userId: number): PersonalRecords {
  const single = (col: string): PersonalRecord => {
    const row = forUser(userId).get<{
      v: number;
      sport: string | null;
      date: string;
    }>(
      `SELECT ${col} AS v, sport, date
         FROM workouts
        WHERE ${col} IS NOT NULL AND user_id = ?
        ORDER BY ${col} DESC, date DESC LIMIT 1`,
    );
    if (!row) return { value: null, meta: null };
    return {
      value: row.v,
      meta: `${row.sport ?? "Unknown"} · ${fmtRecordDate(row.date)}`,
    };
  };

  const week = forUser(userId).get<{ total: number; first_day: string }>(
    `SELECT SUM(duration_sec) AS total, MIN(date) AS first_day
       FROM workouts
      WHERE duration_sec IS NOT NULL AND user_id = ?
      GROUP BY strftime('%Y-%W', date)
      ORDER BY total DESC LIMIT 1`,
  );

  const month = forUser(userId).get<{ ym: string; n: number }>(
    `SELECT substr(date, 1, 7) AS ym, COUNT(*) AS n
       FROM workouts
      WHERE user_id = ?
      GROUP BY ym ORDER BY n DESC, ym DESC LIMIT 1`,
  );

  return {
    longestSessionSec: single("duration_sec"),
    mostKilojoules: single("kilojoule"),
    highestStrain: single("strain"),
    biggestWeekSec: week
      ? { value: week.total, meta: `Week of ${fmtRecordDate(week.first_day)}` }
      : { value: null, meta: null },
    topHr: single("max_hr"),
    mostSessionsMonth: month
      ? { value: month.n, meta: fmtMonthLabel(month.ym) }
      : { value: null, meta: null },
  };
}

/**
 * Earliest workout date (YYYY-MM-DD) the user owns, or `null` when they have no
 * workouts. Lets the iOS Stats screen show an honest "history starts on …" note
 * so partial-backfill ranges aren't mistaken for complete records. Tenant-scoped
 * via forUser().
 */
export function getWorkoutHistoryFloor(userId: number): string | null {
  const row = forUser(userId).get<{ floor: string | null }>(
    `SELECT MIN(date) AS floor FROM workouts WHERE user_id = ?`,
  );
  return row?.floor ?? null;
}

export type MonthlyRollupRow = {
  /** "YYYY-MM" */
  month: string;
  count: number;
  avgStrain: number | null;
  /** mean of per-session avg HR (bpm); null when no session carries HR. */
  avgHr: number | null;
  /** true for the current (in-progress) month or a partial first month. */
  partial: boolean;
};

/**
 * Per-month workout count + average strain / avg HR for every month in
 * `[fromDate, toDate]`, oldest first; pass `sport` to restrict to one sport.
 * Powers the Stats activity trend and the per-sport trend charts. A month is
 * `partial` when it's the current calendar month, or the earliest month in the series
 * whose data doesn't start on the 1st (the Dec-2025 backfill boundary).
 */
export function getMonthlyRollup(
  userId: number,
  fromDate: string,
  toDate = "9999-12-31",
  sport?: string,
): MonthlyRollupRow[] {
  const bySport = sportFilter(sport);
  const rows = forUser(userId).all<{
    ym: string;
    cnt: number;
    avg_strain: number | null;
    avg_hr: number | null;
    first_day: string;
  }>(
    `SELECT substr(date, 1, 7) AS ym,
            COUNT(*) AS cnt,
            AVG(strain) AS avg_strain,
            AVG(avg_hr) AS avg_hr,
            MIN(date) AS first_day
       FROM workouts
      WHERE date >= ? AND date <= ?${bySport.clause} AND user_id = ?
      GROUP BY ym ORDER BY ym ASC`,
    fromDate,
    toDate,
    ...bySport.params,
  );

  const now = new Date();
  const currentYm = `${now.getFullYear()}-${pad2(now.getMonth() + 1)}`;

  return rows.map((r, i) => ({
    month: r.ym,
    count: r.cnt,
    avgStrain: r.avg_strain,
    avgHr: r.avg_hr,
    partial:
      r.ym === currentYm || (i === 0 && !r.first_day.endsWith("-01")),
  }));
}

/** Row cap for `getSimilarWorkoutCandidates` — keeps the detail page's one extra read bounded. */
export const SIMILAR_CANDIDATES_LIMIT = 250;

/**
 * Same-sport sessions for the detail page's "Compare with similar workouts"
 * card (`SIMILAR_WORKOUTS=1`): one bounded, user-scoped read over
 * `[startDate, endDate]`, newest first, excluding the session itself. Sport is
 * matched trimmed + case-insensitively, and a `null` sport matches `null`/blank.
 * Duration filtering and "earlier than" ordering happen in the pure
 * `lib/analytics/similarWorkouts` module.
 */
export function getSimilarWorkoutCandidates(
  userId: number,
  sport: string | null,
  excludeId: string,
  startDate: string,
  endDate: string,
): WorkoutRow[] {
  const range = dateRangeClause(startDate, endDate);
  return forUser(userId).all<WorkoutRow>(
    `SELECT ${WORKOUT_COLUMNS} FROM workouts
      WHERE COALESCE(LOWER(TRIM(sport)), '') = ? AND id != ? AND ${range.clause} AND user_id = ?
      ORDER BY date DESC LIMIT ${SIMILAR_CANDIDATES_LIMIT}`,
    (sport ?? "").trim().toLowerCase(),
    excludeId,
    ...range.params,
  );
}
