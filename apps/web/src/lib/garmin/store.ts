import "server-only";
import { hasTable, type DB } from "@/lib/db/connection";
import type { GarminVo2MaxPoint } from "./client";
import {
  MIN_OVERLAP_RATIO,
  overlapRatio,
  type NormalizedGarminActivity,
} from "./match";

// Garmin write path (scoped.test.ts allowlists this file as a domain write
// helper: every statement binds `user_id` itself on the caller's open write
// connection). Pure DB logic — no network, no flag checks; callers gate on
// `isGarminEnabled()`.
//
// Model: `garmin_activities` holds Garmin's own record and the LINK to a
// `workouts` row (`workout_id`). The Whoop sync re-upserts workouts with
// INSERT OR REPLACE every run, which would wipe anything stored on the row, so
// the link lives here and `applyGarminOverlay` re-stamps Garmin's sport and
// distance onto the workout after every Whoop write. Whoop keeps strain / kJ /
// zones and every other column; Garmin only owns sport, distance and the run
// metrics (read from this table).

/** `workouts.id` prefix for a Garmin-only activity (no Whoop/HealthKit match). */
export const GARMIN_ROW_PREFIX = "garmin:";

/** How far before a Garmin start a candidate workout may begin and still
 *  overlap. Bounds the SQL pre-filter; the exact test is `overlapRatio`. */
const CANDIDATE_LOOKBACK_MS = 8 * 3_600_000;

type WorkoutCandidate = {
  id: string;
  source: string | null;
  start_utc: string | null;
  end_utc: string | null;
  duration_sec: number | null;
  date: string;
};

function workoutInterval(c: {
  start_utc: string | null;
  end_utc: string | null;
  duration_sec: number | null;
}): { startMs: number; endMs: number } | null {
  if (!c.start_utc) return null;
  const startMs = Date.parse(c.start_utc);
  if (Number.isNaN(startMs)) return null;
  let endMs = c.end_utc ? Date.parse(c.end_utc) : NaN;
  if (Number.isNaN(endMs) && c.duration_sec != null) endMs = startMs + c.duration_sec * 1000;
  if (Number.isNaN(endMs) || endMs <= startMs) return null;
  return { startMs, endMs };
}

/** Overlap ratios within this of each other are treated as a tie, and the
 *  non-HealthKit row wins (Whoop owns the session; the HK row is the duplicate). */
const TIE_EPSILON = 0.02;

export type PlaceResult = {
  /** `workouts.id` the activity now belongs to. */
  workoutId: string;
  /** How it was placed. `linked` = merged into a Whoop/HealthKit row. */
  action: "linked" | "created" | "refreshed";
  /** Local calendar days whose `daily_summary` must be recomputed. */
  dates: string[];
};

/** Upsert Garmin's record, preserving an existing `workout_id` link. */
export function upsertGarminActivityRow(
  db: DB,
  userId: number,
  act: NormalizedGarminActivity,
  raw: unknown,
): void {
  db.prepare(
    `INSERT INTO garmin_activities
       (user_id, activity_id, start_utc, duration_sec, type_key, sport, name,
        distance_m, avg_hr, max_hr, avg_speed_mps, avg_cadence_spm,
        elevation_gain_m, calories, hr_zones, raw, synced_at)
     VALUES
       (@user_id, @activity_id, @start_utc, @duration_sec, @type_key, @sport, @name,
        @distance_m, @avg_hr, @max_hr, @avg_speed_mps, @avg_cadence_spm,
        @elevation_gain_m, @calories, @hr_zones, @raw, @synced_at)
     ON CONFLICT(user_id, activity_id) DO UPDATE SET
       start_utc = excluded.start_utc,
       duration_sec = excluded.duration_sec,
       type_key = excluded.type_key,
       sport = excluded.sport,
       name = excluded.name,
       distance_m = excluded.distance_m,
       avg_hr = excluded.avg_hr,
       max_hr = excluded.max_hr,
       avg_speed_mps = excluded.avg_speed_mps,
       avg_cadence_spm = excluded.avg_cadence_spm,
       elevation_gain_m = excluded.elevation_gain_m,
       calories = excluded.calories,
       hr_zones = excluded.hr_zones,
       raw = excluded.raw,
       synced_at = excluded.synced_at`,
  ).run({
    user_id: userId,
    activity_id: act.activity_id,
    start_utc: act.start_utc,
    duration_sec: act.duration_sec,
    type_key: act.type_key,
    sport: act.sport,
    name: act.name,
    distance_m: act.distance_m,
    avg_hr: act.avg_hr,
    max_hr: act.max_hr,
    avg_speed_mps: act.avg_speed_mps,
    avg_cadence_spm: act.avg_cadence_spm,
    elevation_gain_m: act.elevation_gain_m,
    calories: act.calories,
    hr_zones: act.hr_zones ? JSON.stringify(act.hr_zones) : null,
    raw: JSON.stringify(raw ?? null),
    synced_at: new Date().toISOString(),
  });
}

/** Stamp the linked Garmin activity's sport + distance onto `workouts`. A
 *  generic Garmin type (`other`) leaves the sport alone; a missing distance
 *  leaves the distance alone. No-op when nothing is linked. */
export function applyGarminOverlay(db: DB, userId: number, workoutId: string): boolean {
  const g = db
    .prepare(
      `SELECT sport, distance_m FROM garmin_activities
       WHERE workout_id = ? AND user_id = ? LIMIT 1`,
    )
    .get(workoutId, userId) as { sport: string | null; distance_m: number | null } | undefined;
  if (!g) return false;
  db.prepare(
    `UPDATE workouts SET
       sport      = COALESCE(@sport, sport),
       distance_m = COALESCE(@distance_m, distance_m)
     WHERE id = @id AND user_id = @user_id`,
  ).run({ id: workoutId, user_id: userId, sport: g.sport, distance_m: g.distance_m });
  return true;
}

/** Re-point Garmin links from a workout row that is being deleted (a merged
 *  HealthKit duplicate) onto the row that absorbed it. Safe when the table
 *  does not exist yet. */
export function repointGarminLink(db: DB, userId: number, fromId: string, toId: string): void {
  if (!hasTable(db, "garmin_activities")) return;
  db.prepare(
    "UPDATE garmin_activities SET workout_id = ? WHERE workout_id = ? AND user_id = ?",
  ).run(toId, fromId, userId);
}

function workoutExists(db: DB, userId: number, id: string): boolean {
  return !!db.prepare("SELECT 1 FROM workouts WHERE id = ? AND user_id = ?").get(id, userId);
}

function readWorkoutDate(db: DB, userId: number, id: string): string | null {
  const row = db.prepare("SELECT date FROM workouts WHERE id = ? AND user_id = ?").get(id, userId) as
    | { date: string }
    | undefined;
  return row?.date ?? null;
}

/** Delete a Garmin-only workout row, returning its date for recompute. */
function deleteGarminOnlyRow(db: DB, userId: number, id: string): string | null {
  if (!id.startsWith(GARMIN_ROW_PREFIX)) return null;
  const date = readWorkoutDate(db, userId, id);
  db.prepare("DELETE FROM workouts WHERE id = ? AND user_id = ?").run(id, userId);
  return date;
}

/**
 * Place one Garmin activity (already upserted into `garmin_activities`):
 *   1. already linked to a live Whoop/HealthKit row  -> keep, re-apply overlay;
 *   2. else best time-overlap (>= 50% of the shorter session) against any
 *      Whoop/HealthKit workout not already claimed by another Garmin activity
 *      -> link, apply overlay;
 *   3. else a Garmin-only `garmin:<id>` workout row (created or refreshed).
 */
export function placeGarminActivity(
  db: DB,
  userId: number,
  act: NormalizedGarminActivity,
  tz: string,
  parseDate: (iso: string, tz: string) => string,
): PlaceResult {
  const dates: string[] = [];
  const own = db
    .prepare("SELECT workout_id FROM garmin_activities WHERE activity_id = ? AND user_id = ?")
    .get(act.activity_id, userId) as { workout_id: string | null } | undefined;
  const currentId = own?.workout_id ?? null;
  const garminRowId = `${GARMIN_ROW_PREFIX}${act.activity_id}`;

  // (1) Live link to a real (non-Garmin-only) row.
  if (currentId && !currentId.startsWith(GARMIN_ROW_PREFIX) && workoutExists(db, userId, currentId)) {
    applyGarminOverlay(db, userId, currentId);
    return { workoutId: currentId, action: "refreshed", dates };
  }

  // (2) Best overlapping Whoop/HealthKit row.
  const startMs = Date.parse(act.start_utc);
  const endMs = Date.parse(act.end_utc);
  const candidates = db
    .prepare(
      `SELECT w.id, w.source, w.date, w.duration_sec,
              json_extract(w.raw, '$.start') AS start_utc,
              json_extract(w.raw, '$.end')   AS end_utc
       FROM workouts w
       WHERE w.user_id = @user_id
         AND w.id NOT LIKE 'garmin:%'
         AND json_extract(w.raw, '$.start') >= @lo
         AND json_extract(w.raw, '$.start') <= @hi
         AND NOT EXISTS (
           SELECT 1 FROM garmin_activities g
           WHERE g.user_id = w.user_id AND g.workout_id = w.id AND g.activity_id != @activity_id
         )`,
    )
    .all({
      user_id: userId,
      lo: new Date(startMs - CANDIDATE_LOOKBACK_MS).toISOString(),
      hi: act.end_utc,
      activity_id: act.activity_id,
    }) as WorkoutCandidate[];

  let best: { id: string; ratio: number; isHk: boolean } | null = null;
  for (const c of candidates) {
    const iv = workoutInterval(c);
    if (!iv) continue;
    const ratio = overlapRatio({ startMs, endMs }, iv);
    if (ratio < MIN_OVERLAP_RATIO) continue;
    const isHk = c.source === "healthkit";
    if (
      !best ||
      ratio > best.ratio + TIE_EPSILON ||
      (Math.abs(ratio - best.ratio) <= TIE_EPSILON && best.isHk && !isHk)
    ) {
      best = { id: c.id, ratio, isHk };
    }
  }

  if (best) {
    db.prepare(
      "UPDATE garmin_activities SET workout_id = ? WHERE activity_id = ? AND user_id = ?",
    ).run(best.id, act.activity_id, userId);
    // It used to be a Garmin-only row; the real session now owns it.
    if (currentId) {
      const d = deleteGarminOnlyRow(db, userId, currentId);
      if (d) dates.push(d);
    }
    applyGarminOverlay(db, userId, best.id);
    return { workoutId: best.id, action: "linked", dates };
  }

  // (3) Garmin-only workout row.
  const date = parseDate(act.start_utc, tz);
  const existed = workoutExists(db, userId, garminRowId);
  db.prepare(
    `INSERT INTO workouts
       (user_id, id, source, date, sport, duration_sec, avg_hr, max_hr, distance_m, raw)
     VALUES
       (@user_id, @id, 'garmin', @date, @sport, @duration_sec, @avg_hr, @max_hr, @distance_m, @raw)
     ON CONFLICT(id) DO UPDATE SET
       date = excluded.date,
       sport = excluded.sport,
       duration_sec = excluded.duration_sec,
       avg_hr = excluded.avg_hr,
       max_hr = excluded.max_hr,
       distance_m = excluded.distance_m,
       raw = excluded.raw
     WHERE workouts.user_id = excluded.user_id AND workouts.source = 'garmin'`,
  ).run({
    user_id: userId,
    id: garminRowId,
    date,
    sport: act.sport ?? "activity",
    duration_sec: act.duration_sec,
    avg_hr: act.avg_hr != null ? Math.round(act.avg_hr) : null,
    max_hr: act.max_hr != null ? Math.round(act.max_hr) : null,
    distance_m: act.distance_m,
    raw: JSON.stringify({
      source: "garmin",
      external_id: act.activity_id,
      sport: act.sport,
      name: act.name,
      start: act.start_utc,
      end: act.end_utc,
    }),
  });
  db.prepare(
    "UPDATE garmin_activities SET workout_id = ? WHERE activity_id = ? AND user_id = ?",
  ).run(garminRowId, act.activity_id, userId);
  dates.push(date);
  return { workoutId: garminRowId, action: existed ? "refreshed" : "created", dates };
}

/**
 * Whoop/HealthKit write hook (forward order was Garmin-first; this is the
 * reverse). Called right after a workout row is (re)written:
 *   - a Garmin activity already linked to it -> re-apply the overlay (the
 *     INSERT OR REPLACE just reset sport/distance to Whoop's values);
 *   - none linked -> adopt the best-overlapping Garmin activity that is
 *     unlinked, dangling, a Garmin-only row, or linked to a HealthKit row,
 *     deleting the Garmin-only row so nothing double-counts.
 * Returns the dates to recompute (the deleted Garmin-only row's day).
 */
export function reconcileGarminForWorkout(
  db: DB,
  userId: number,
  workoutId: string,
  startIso: string,
  endIso: string | null,
  durationSec: number | null,
): string[] {
  if (!hasTable(db, "garmin_activities")) return [];
  if (applyGarminOverlay(db, userId, workoutId)) return [];

  const iv = workoutInterval({ start_utc: startIso, end_utc: endIso, duration_sec: durationSec });
  if (!iv) return [];

  const acts = db
    .prepare(
      `SELECT activity_id, start_utc, duration_sec, workout_id
       FROM garmin_activities
       WHERE user_id = @user_id AND start_utc >= @lo AND start_utc <= @hi`,
    )
    .all({
      user_id: userId,
      lo: new Date(iv.startMs - CANDIDATE_LOOKBACK_MS).toISOString(),
      hi: new Date(iv.endMs).toISOString(),
    }) as {
    activity_id: string;
    start_utc: string;
    duration_sec: number;
    workout_id: string | null;
  }[];

  let best: { activityId: string; workoutId: string | null; ratio: number } | null = null;
  for (const a of acts) {
    const aStart = Date.parse(a.start_utc);
    const ratio = overlapRatio(iv, { startMs: aStart, endMs: aStart + a.duration_sec * 1000 });
    if (ratio < MIN_OVERLAP_RATIO) continue;
    // Skip an activity that a different, still-live Whoop-style row owns.
    if (
      a.workout_id &&
      a.workout_id !== workoutId &&
      !a.workout_id.startsWith(GARMIN_ROW_PREFIX) &&
      workoutExists(db, userId, a.workout_id)
    ) {
      const src = db
        .prepare("SELECT source FROM workouts WHERE id = ? AND user_id = ?")
        .get(a.workout_id, userId) as { source: string | null } | undefined;
      if (src?.source !== "healthkit") continue;
    }
    if (!best || ratio > best.ratio) {
      best = { activityId: a.activity_id, workoutId: a.workout_id, ratio };
    }
  }
  if (!best) return [];

  const dates: string[] = [];
  db.prepare(
    "UPDATE garmin_activities SET workout_id = ? WHERE activity_id = ? AND user_id = ?",
  ).run(workoutId, best.activityId, userId);
  if (best.workoutId && best.workoutId !== workoutId) {
    const d = deleteGarminOnlyRow(db, userId, best.workoutId);
    if (d) dates.push(d);
  }
  applyGarminOverlay(db, userId, workoutId);
  return dates;
}

// ---- VO2 max ------------------------------------------------------------------

/** Upsert daily VO2 max estimates for `userId` (idempotent on
 *  user/date/sport; a re-sync refreshes the value). Returns rows written. */
export function upsertVo2Max(db: DB, userId: number, points: GarminVo2MaxPoint[]): number {
  if (points.length === 0) return 0;
  const stmt = db.prepare(
    `INSERT INTO garmin_vo2max
       (user_id, calendar_date, sport, value_precise, value, synced_at)
     VALUES (@user_id, @calendar_date, @sport, @value_precise, @value, @synced_at)
     ON CONFLICT(user_id, calendar_date, sport) DO UPDATE SET
       value_precise = excluded.value_precise,
       value = excluded.value,
       synced_at = excluded.synced_at`,
  );
  const syncedAt = new Date().toISOString();
  db.transaction(() => {
    for (const p of points) {
      stmt.run({
        user_id: userId,
        calendar_date: p.calendar_date,
        sport: p.sport,
        value_precise: p.value_precise,
        value: p.value,
        synced_at: syncedAt,
      });
    }
  })();
  return points.length;
}

/** Newest stored VO2 max day for `userId`, or null when nothing is stored (or
 *  the table does not exist yet). Decides backfill vs. incremental window. */
export function latestVo2MaxDate(db: DB, userId: number): string | null {
  if (!hasTable(db, "garmin_vo2max")) return null;
  const row = db
    .prepare("SELECT MAX(calendar_date) AS d FROM garmin_vo2max WHERE user_id = ?")
    .get(userId) as { d: string | null };
  return row.d;
}
