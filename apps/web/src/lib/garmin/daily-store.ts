import "server-only";
import { openWrite, type DB } from "@/lib/db/connection";
import type { GarminDayRow } from "./daily";

// Writes of Garmin's daily wellness into the `garmin_*` daily tables (same
// column shapes as the Whoop ones, see migrateSchema). Every statement binds
// `user_id`. On the scoped.test.ts allowlist as a domain write helper; reads of
// these tables go through `forDaily()`.
//
// Idempotent on replay: the same rows twice leave identical tables. A value a
// later pull omits keeps the stored one (a rolling window never blanks
// history); a value it sends wins.

const UPSERT_RECOVERY = `
  INSERT INTO garmin_recovery (user_id, date, recovery_score, hrv, rhr, raw)
  VALUES (@user_id, @date, @recovery_score, @hrv, @rhr, @raw)
  ON CONFLICT(user_id, date) DO UPDATE SET
    recovery_score = COALESCE(excluded.recovery_score, recovery_score),
    hrv = COALESCE(excluded.hrv, hrv),
    rhr = COALESCE(excluded.rhr, rhr),
    raw = excluded.raw
`;

const UPSERT_CYCLE = `
  INSERT INTO garmin_cycles (user_id, date, kilojoule, max_hr, raw)
  VALUES (@user_id, @date, @kilojoule, @max_hr, @raw)
  ON CONFLICT(user_id, date) DO UPDATE SET
    kilojoule = COALESCE(excluded.kilojoule, kilojoule),
    max_hr = COALESCE(excluded.max_hr, max_hr),
    raw = excluded.raw
`;

const UPSERT_SLEEP = `
  INSERT OR REPLACE INTO garmin_sleep
    (user_id, sleep_id, date, in_bed_ms, light_ms, deep_ms, rem_ms, awake_ms,
     sleep_need_ms, performance, efficiency, respiratory_rate, disturbances, nap,
     start_local, end_local, raw)
  VALUES
    (@user_id, @sleep_id, @date, @in_bed_ms, @light_ms, @deep_ms, @rem_ms, @awake_ms,
     @sleep_need_ms, @performance, @efficiency, @respiratory_rate, @disturbances, 0,
     @start_local, @end_local, @raw)
`;

// Mirrors the Whoop rollup: sleep_hours is light + deep + REM, workouts_count
// counts every source's workouts for the date. recovery_score is Garmin's
// Body Battery at wake (or NULL), sleep_performance its Sleep Score, day_strain
// stays NULL.
const SELECT_SUMMARY = `
  SELECT
    r.recovery_score AS recovery_score,
    r.hrv AS hrv_ms,
    CAST(r.rhr AS INTEGER) AS resting_hr,
    CASE WHEN s.date IS NULL THEN NULL
         ELSE (COALESCE(s.light_ms, 0) + COALESCE(s.deep_ms, 0) + COALESCE(s.rem_ms, 0)) / 3600000.0
    END AS sleep_hours,
    s.efficiency AS sleep_efficiency,
    CAST(ROUND(s.performance) AS INTEGER) AS sleep_performance,
    c.max_hr AS max_hr,
    c.avg_hr AS avg_hr,
    c.kilojoule AS kilojoules,
    (SELECT COUNT(*) FROM workouts w WHERE w.date = @date AND w.user_id = @user_id) AS workouts_count
  FROM (SELECT @date AS date) d
  LEFT JOIN garmin_recovery r ON r.date = d.date AND r.user_id = @user_id
  LEFT JOIN garmin_cycles c ON c.date = d.date AND c.user_id = @user_id
  LEFT JOIN garmin_sleep s ON s.date = d.date AND s.user_id = @user_id
    AND COALESCE(s.nap, 0) = 0
`;

const UPSERT_SUMMARY = `
  INSERT OR REPLACE INTO garmin_daily_summary (
    user_id, date, recovery_score, hrv_ms, resting_hr, sleep_hours, sleep_efficiency,
    sleep_performance, day_strain, max_hr, avg_hr, kilojoules, workouts_count
  ) VALUES (
    @user_id, @date, @recovery_score, @hrv_ms, @resting_hr, @sleep_hours, @sleep_efficiency,
    @sleep_performance, NULL, @max_hr, @avg_hr, @kilojoules, @workouts_count
  )
`;

function recomputeInDb(db: DB, date: string, userId: number): void {
  const row = db.prepare(SELECT_SUMMARY).get({ date, user_id: userId }) as Record<string, unknown>;
  db.prepare(UPSERT_SUMMARY).run({ ...row, date, user_id: userId });
}

/**
 * Upsert Garmin day rows for `userId` and recompute their daily summaries, in
 * one transaction. Returns the number of days written.
 */
export function writeGarminDays(db: DB, userId: number, days: GarminDayRow[]): number {
  if (days.length === 0) return 0;
  const recovery = db.prepare(UPSERT_RECOVERY);
  const cycle = db.prepare(UPSERT_CYCLE);
  const sleep = db.prepare(UPSERT_SLEEP);
  db.transaction(() => {
    for (const d of days) {
      const base = { user_id: userId, date: d.date };
      if (d.hrv !== null || d.resting_hr !== null || d.recovery_score !== null) {
        recovery.run({
          ...base,
          recovery_score: d.recovery_score,
          hrv: d.hrv,
          rhr: d.resting_hr,
          raw: JSON.stringify({
            source: "garmin",
            hrv_metric: "rmssd",
            score_source: d.recovery_score === null ? null : "body_battery_at_wake",
            stress_avg: d.stress_avg,
            body_battery_min: d.body_battery_min,
            body_battery_max: d.body_battery_max,
            steps: d.steps,
          }),
        });
      }
      if (d.active_kj !== null || d.max_hr !== null) {
        cycle.run({
          ...base,
          kilojoule: d.active_kj,
          max_hr: d.max_hr === null ? null : Math.round(d.max_hr),
          raw: JSON.stringify({ source: "garmin" }),
        });
      }
      if (d.sleep) {
        const n = d.sleep;
        sleep.run({
          ...base,
          sleep_id: `garmin:${d.date}`,
          in_bed_ms: n.in_bed_ms,
          light_ms: n.light_ms,
          deep_ms: n.deep_ms,
          rem_ms: n.rem_ms,
          awake_ms: n.awake_ms,
          sleep_need_ms: n.sleep_need_ms,
          performance: n.score,
          efficiency: n.efficiency,
          respiratory_rate: n.respiratory_rate,
          disturbances: n.disturbances,
          start_local: n.start_local,
          end_local: n.end_local,
          raw: JSON.stringify({
            source: "garmin",
            start: new Date(n.start_ms).toISOString(),
            end: new Date(n.end_ms).toISOString(),
            performance_source: n.score === null ? null : "garmin_sleep_score",
          }),
        });
      }
      recomputeInDb(db, d.date, userId);
    }
  })();
  return days.length;
}

/**
 * Refresh the Garmin daily summary rows that already exist for these dates (a
 * workout landing changes that day's workouts_count). Never creates a row.
 */
export function refreshGarminDailySummaries(dates: Iterable<string>, userId: number): void {
  const list = [...new Set(dates)];
  if (list.length === 0) return;
  const db = openWrite();
  if (!db) return;
  try {
    const exists = db.prepare("SELECT 1 FROM garmin_daily_summary WHERE date = ? AND user_id = ?");
    for (const date of list) {
      if (exists.get(date, userId)) recomputeInDb(db, date, userId);
    }
  } finally {
    db.close();
  }
}

/** Oldest and newest stored Garmin daily dates (any daily table) for the user. */
export function garminDailyRange(db: DB, userId: number): { first: string | null; last: string | null } {
  const row = db
    .prepare(
      `SELECT MIN(d) AS first, MAX(d) AS last FROM (
         SELECT date AS d FROM garmin_recovery WHERE user_id = @u
         UNION ALL SELECT date FROM garmin_sleep WHERE user_id = @u
         UNION ALL SELECT date FROM garmin_cycles WHERE user_id = @u
       )`,
    )
    .get({ u: userId }) as { first: string | null; last: string | null };
  return { first: row.first, last: row.last };
}
