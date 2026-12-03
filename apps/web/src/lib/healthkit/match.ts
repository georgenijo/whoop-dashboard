// Pure workout-matching helpers shared by the HealthKit ingest path
// (lib/healthkit/ingest.ts) and the Whoop upsert path (lib/whoop/upsert.ts).
// No imports — keeps both sides free of a circular dependency.

/** Match window: a workout within ±60s of an existing row's start is the same
 *  session (clock skew between Whoop's and Apple's record boundaries). */
export const MATCH_WINDOW_MS = 60_000;

/** SQL pre-filter window — wider than the exact JS check to absorb any ISO
 *  formatting differences between a stored `raw.start` and our bounds. */
export const SQL_WINDOW_MS = 5 * 60_000;

/** Whoop ("Soccer") and HealthKit ("soccer"/"football") differ in casing and a
 *  few synonyms — canonicalize known aliases so the same sport compares equal. */
const SPORT_ALIASES: Record<string, string> = {
  football: "soccer",
  soccer: "soccer",
  run: "running",
  running: "running",
  jog: "running",
  jogging: "running",
  ride: "cycling",
  bike: "cycling",
  biking: "cycling",
  cycling: "cycling",
  walk: "walking",
  walking: "walking",
  weightlifting: "weightlifting",
  weighttraining: "weightlifting",
  strengthtraining: "weightlifting",
  functionalstrengthtraining: "weightlifting",
};

export function canonSport(sport: string | null | undefined): string {
  const norm = (sport ?? "").toLowerCase().replace(/[^a-z0-9]/g, "");
  return SPORT_ALIASES[norm] ?? norm;
}

/** Labels that say "some workout" without naming a sport: Whoop files an
 *  unclassified session as `activity` (sport_id -1), HealthKit as `workout`
 *  (HKWorkoutActivityType.other). A generic label carries no sport claim, so it
 *  cannot contradict a specific one. */
const GENERIC_SPORTS = new Set(["activity", "workout", "other", "unknown"]);

export function isGenericSport(sport: string | null | undefined): boolean {
  return GENERIC_SPORTS.has(canonSport(sport));
}

export function sportsCompatible(
  a: string | null | undefined,
  b: string | null | undefined,
): boolean {
  const ca = canonSport(a);
  const cb = canonSport(b);
  if (!ca || !cb) return false;
  if (ca === cb) return true;
  // Whoop `activity` vs HealthKit `workout` (or either vs a named sport) is the
  // same session when the times line up — the caller's start-time window is the
  // real match test. Without this the generic pair never merged and a
  // dual-recorded run was double-counted.
  return GENERIC_SPORTS.has(ca) || GENERIC_SPORTS.has(cb);
}
