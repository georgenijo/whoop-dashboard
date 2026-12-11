import "server-only";
import type { DB } from "@/lib/db/connection";
import { recomputeCoachScores } from "@/lib/scores/coach-scores";
import type { GarminDayRow } from "./daily";

// Writes of Garmin's daily wellness into the `garmin_*` daily tables (same
// column shapes as the Whoop ones, see migrateSchema). Every statement binds
// `user_id`. Every function takes the caller's write handle: the schema
// migration imports this module, so it must not import the connection itself. On the scoped.test.ts allowlist as a domain write helper; reads of
// these tables go through `forDaily()`.
//
// Idempotent on replay: the same rows twice leave identical tables. A value a
// later pull omits keeps the stored one (a rolling window never blanks
// history); a value it sends wins.
//
// The score columns (recovery_score, strain, sleep need, performance,
// consistency) are never written from Garmin's payloads: Coach calculates them
// after every write (lib/scores/coach-scores.ts), the same way as for an Apple
// Watch. Garmin's own Body Battery at wake, Sleep Score and sleep need go in
// `raw`.

const UPSERT_RECOVERY = `
  INSERT INTO garmin_recovery (user_id, date, hrv, rhr, raw)
  VALUES (@user_id, @date, @hrv, @rhr, @raw)
  ON CONFLICT(user_id, date) DO UPDATE SET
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

// The calculated columns are left out: the scores are recalculated for this
// night, in the same transaction, right after it is written.
const UPSERT_SLEEP = `
  INSERT OR REPLACE INTO garmin_sleep
    (user_id, sleep_id, date, in_bed_ms, light_ms, deep_ms, rem_ms, awake_ms,
     efficiency, respiratory_rate, disturbances, nap, start_local, end_local, raw)
  VALUES
    (@user_id, @sleep_id, @date, @in_bed_ms, @light_ms, @deep_ms, @rem_ms, @awake_ms,
     @efficiency, @respiratory_rate, @disturbances, 0, @start_local, @end_local, @raw)
`;

// Mirrors the Whoop rollup: sleep_hours is light + deep + REM, workouts_count
// counts every source's workouts for the date. Recovery, strain and sleep
// performance are Coach's calculated scores, NULL until they can be calculated.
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
    c.strain AS day_strain,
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
    @sleep_performance, @day_strain, @max_hr, @avg_hr, @kilojoules, @workouts_count
  )
`;

function recomputeInDb(db: DB, date: string, userId: number): void {
  const row = db.prepare(SELECT_SUMMARY).get({ date, user_id: userId }) as Record<string, unknown>;
  db.prepare(UPSERT_SUMMARY).run({ ...row, date, user_id: userId });
}

/**
 * Upsert Garmin day rows for `userId`, recalculate Coach's scores from the
 * earliest of them forward and refresh the daily summaries, in one
 * transaction. Returns the number of days written.
 */
export function writeGarminDays(db: DB, userId: number, days: GarminDayRow[]): number {
  if (days.length === 0) return 0;
  const recovery = db.prepare(UPSERT_RECOVERY);
  const cycle = db.prepare(UPSERT_CYCLE);
  const sleep = db.prepare(UPSERT_SLEEP);
  db.transaction(() => {
    for (const d of days) {
      const base = { user_id: userId, date: d.date };
      // A day with neither vital has nothing to score, so it gets no row.
      if (d.hrv !== null || d.resting_hr !== null) {
        recovery.run({
          ...base,
          hrv: d.hrv,
          rhr: d.resting_hr,
          raw: JSON.stringify({
            source: "garmin",
            hrv_metric: "rmssd",
            body_battery_at_wake: d.body_battery_at_wake,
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
          efficiency: n.efficiency,
          respiratory_rate: n.respiratory_rate,
          disturbances: n.disturbances,
          start_local: n.start_local,
          end_local: n.end_local,
          raw: JSON.stringify({
            source: "garmin",
            start: new Date(n.start_ms).toISOString(),
            end: new Date(n.end_ms).toISOString(),
            garmin_sleep_score: n.score,
            garmin_sleep_need_ms: n.sleep_need_ms,
          }),
        });
      }
    }
    // Scores depend on earlier days (baselines, last night's sleep, yesterday's
    // strain), so recalculate from the earliest written day forward, then roll
    // every touched day into the summary.
    const written = days.map((d) => d.date).sort();
    const touched = new Set([...written, ...recomputeCoachScores(db, userId, written[0], "garmin")]);
    for (const date of touched) recomputeInDb(db, date, userId);
  })();
  return days.length;
}

/**
 * A workout landed on these dates: recalculate Coach's Garmin scores from the
 * earliest (the workout changes that day's strain, and so the next night's
 * sleep need and the recovery after it), then refresh the Garmin daily summary
 * rows that already exist. Never creates a summary row.
 */
export function refreshGarminDailySummaries(db: DB, dates: Iterable<string>, userId: number): void {
  const list = [...new Set(dates)].sort();
  if (list.length === 0) return;
  const exists = db.prepare("SELECT 1 FROM garmin_daily_summary WHERE date = ? AND user_id = ?");
  db.transaction(() => {
    const touched = new Set([...list, ...recomputeCoachScores(db, userId, list[0], "garmin")]);
    for (const date of touched) {
      if (exists.get(date, userId)) recomputeInDb(db, date, userId);
    }
  })();
}

/**
 * For Garmin days stored before Coach calculated Garmin's scores: those rows
 * hold Body Battery at wake in `recovery_score` and Garmin's Sleep Score and
 * sleep need in `performance` and `sleep_need_ms`, marked by `score_source`
 * and `performance_source` in `raw`. Move Garmin's figures into `raw` under
 * their own names (dropping the marker, so a second run finds nothing to
 * move), then calculate every stored day for every user. Run once by the
 * schema migration, on its handle.
 */
export function recalculateStoredGarminScores(db: DB): void {
  db.transaction(() => {
    db.exec(`
      UPDATE garmin_recovery
         SET raw = json_set(json_remove(raw, '$.score_source'), '$.body_battery_at_wake', recovery_score)
       WHERE CASE WHEN json_valid(raw) THEN json_type(raw, '$.score_source') END IS NOT NULL;
      UPDATE garmin_sleep
         SET raw = json_set(json_remove(raw, '$.performance_source'),
                            '$.garmin_sleep_score', performance,
                            '$.garmin_sleep_need_ms', sleep_need_ms)
       WHERE CASE WHEN json_valid(raw) THEN json_type(raw, '$.performance_source') END IS NOT NULL;
    `);
    const users = db
      .prepare(
        `SELECT user_id, MIN(d) AS first FROM (
           SELECT user_id, date AS d FROM garmin_recovery
           UNION ALL SELECT user_id, date FROM garmin_sleep
           UNION ALL SELECT user_id, date FROM garmin_cycles
         ) GROUP BY user_id`,
      )
      .all() as { user_id: number; first: string }[];
    for (const { user_id, first } of users) {
      for (const date of recomputeCoachScores(db, user_id, first, "garmin")) recomputeInDb(db, date, user_id);
    }
  })();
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
