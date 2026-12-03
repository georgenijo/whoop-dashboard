/**
 * Where a workout row's data came from, for the source badges on /workouts.
 * Pure and client-safe (no DB access): the page reads the markers + the Garmin
 * linked set once, then calls `classifyWorkoutSources` per row.
 */

export type WorkoutSource = "whoop" | "healthkit" | "garmin";

/** Per-row provenance read from the `workouts` table. */
export type WorkoutSourceMarker = {
  /** `workouts.source`; null/absent on pre-migration rows (= Whoop). */
  source: string | null;
  /** True when a HealthKit session was merged into a non-HealthKit row
   *  (`workouts.external_id` is set on a Whoop row only by that enrichment). */
  hasHealthKitLink: boolean;
};

export const WORKOUT_SOURCE_LABEL: Record<WorkoutSource, string> = {
  whoop: "Whoop",
  healthkit: "Apple Health",
  garmin: "Garmin",
};

const HEALTHKIT_PREFIX = "hk:";
const GARMIN_PREFIX = "garmin:";

/**
 * Badges for one row, in a stable order: the row's own origin first, then
 * anything merged into it (Apple Health, then Garmin).
 *
 *  - Whoop row (source 'whoop' / null, id not `hk:` / `garmin:`) -> Whoop
 *  - HealthKit-only row (source 'healthkit') -> Apple Health
 *  - Garmin-only row (source 'garmin' or `garmin:<id>`) -> Garmin
 *  - Whoop row enriched with a HealthKit session -> Whoop + Apple Health
 *  - any row linked to a Garmin activity -> + Garmin
 */
export function classifyWorkoutSources(
  id: string,
  marker: WorkoutSourceMarker | undefined,
  garminLinked: boolean,
): WorkoutSource[] {
  const source = marker?.source ?? null;
  const out: WorkoutSource[] = [];

  const isGarminOnly = source === "garmin" || id.startsWith(GARMIN_PREFIX);
  const isHealthKitOnly = !isGarminOnly && (source === "healthkit" || id.startsWith(HEALTHKIT_PREFIX));

  if (isGarminOnly) {
    out.push("garmin");
    return out;
  }
  if (isHealthKitOnly) {
    out.push("healthkit");
  } else {
    out.push("whoop");
    if (marker?.hasHealthKitLink) out.push("healthkit");
  }
  if (garminLinked) out.push("garmin");
  return out;
}

/** Badges for every row id, keyed by workout id (serializable for client props). */
export function buildWorkoutSourceMap(
  ids: string[],
  markers: Map<string, WorkoutSourceMarker>,
  garminLinkedIds: Set<string>,
): Record<string, WorkoutSource[]> {
  const out: Record<string, WorkoutSource[]> = {};
  for (const id of ids) {
    out[id] = classifyWorkoutSources(id, markers.get(id), garminLinkedIds.has(id));
  }
  return out;
}
