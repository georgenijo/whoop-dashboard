import "server-only";
import { forUser } from "./scoped";

// Read side of the Garmin activity source (scoped.test.ts allowlists this file;
// every statement goes through forUser). A workout's Garmin-corrected sport and
// distance are already stamped onto its `workouts` row, so ordinary workout
// reads need nothing from here — this module only serves the extra run metrics
// that have no `workouts` column.

export type GarminRunMetrics = {
  activity_id: string;
  type_key: string | null;
  name: string | null;
  distance_m: number | null;
  avg_hr: number | null;
  max_hr: number | null;
  avg_speed_mps: number | null;
  /** Seconds per kilometre, derived from average speed. */
  avg_pace_sec_per_km: number | null;
  avg_cadence_spm: number | null;
  elevation_gain_m: number | null;
  calories: number | null;
  /** Seconds in Garmin HR zones 1..5. */
  hr_zone_seconds: number[] | null;
};

type Row = Omit<GarminRunMetrics, "avg_pace_sec_per_km" | "hr_zone_seconds"> & {
  workout_id: string;
  hr_zones: string | null;
};

const COLUMNS =
  "activity_id, workout_id, type_key, name, distance_m, avg_hr, max_hr, avg_speed_mps, avg_cadence_spm, elevation_gain_m, calories, hr_zones";

function shape(r: Row): GarminRunMetrics {
  let zones: number[] | null = null;
  if (r.hr_zones) {
    try {
      const parsed = JSON.parse(r.hr_zones) as unknown;
      if (Array.isArray(parsed) && parsed.every((n) => typeof n === "number")) zones = parsed;
    } catch {
      zones = null;
    }
  }
  const { workout_id: _workoutId, hr_zones: _hrZones, ...rest } = r;
  void _workoutId;
  void _hrZones;
  return {
    ...rest,
    avg_pace_sec_per_km:
      r.avg_speed_mps != null && r.avg_speed_mps > 0 ? 1000 / r.avg_speed_mps : null,
    hr_zone_seconds: zones,
  };
}

/** Garmin metrics for the given workout ids, keyed by `workouts.id`. Empty when
 *  the Garmin table does not exist yet (never migrated / feature never used). */
export function getGarminMetricsForWorkouts(
  userId: number,
  workoutIds: string[],
): Map<string, GarminRunMetrics> {
  const out = new Map<string, GarminRunMetrics>();
  if (workoutIds.length === 0) return out;
  try {
    const placeholders = workoutIds.map(() => "?").join(", ");
    const rows = forUser(userId).all<Row>(
      `SELECT ${COLUMNS} FROM garmin_activities WHERE workout_id IN (${placeholders}) AND user_id = ?`,
      ...workoutIds,
    );
    for (const r of rows) out.set(r.workout_id, shape(r));
  } catch {
    // "no such table": a DB that never ran the Garmin migration.
  }
  return out;
}

/** Ids of every workout row linked to a Garmin activity (merged Whoop/HealthKit
 *  rows and Garmin-only `garmin:<id>` rows), in ONE scoped read. Feeds the
 *  per-row Garmin badge on /workouts. Empty when the table does not exist. */
export function getGarminLinkedWorkoutIds(userId: number): Set<string> {
  const out = new Set<string>();
  try {
    const rows = forUser(userId).all<{ workout_id: string }>(
      "SELECT workout_id FROM garmin_activities WHERE workout_id IS NOT NULL AND user_id = ?",
    );
    for (const r of rows) out.add(r.workout_id);
  } catch {
    // "no such table": a DB that never ran the Garmin migration.
  }
  return out;
}

export function getGarminMetricsForWorkout(
  userId: number,
  workoutId: string,
): GarminRunMetrics | null {
  return getGarminMetricsForWorkouts(userId, [workoutId]).get(workoutId) ?? null;
}
