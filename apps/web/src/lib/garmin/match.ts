// Pure Garmin helpers: activity normalization, sport naming and time-overlap
// matching. No imports, so the DB layer, the sync and the tests share one
// definition.

/** A Garmin activity must cover at least this share of the SHORTER of the two
 *  sessions to count as the same workout. Whoop and Garmin start/stop on
 *  different clocks (the motivating run: starts 160 s apart, 137 vs 128 min),
 *  so the ±60 s start test used for HealthKit is too tight. */
export const MIN_OVERLAP_RATIO = 0.5;

export type Interval = { startMs: number; endMs: number };

/** Intersection length / shorter interval length, in [0, 1]. 0 for disjoint or
 *  zero-length intervals. */
export function overlapRatio(a: Interval, b: Interval): number {
  const lenA = a.endMs - a.startMs;
  const lenB = b.endMs - b.startMs;
  const shorter = Math.min(lenA, lenB);
  if (!(shorter > 0)) return 0;
  const overlap = Math.min(a.endMs, b.endMs) - Math.max(a.startMs, b.startMs);
  return overlap > 0 ? Math.min(1, overlap / shorter) : 0;
}

/** Garmin's `startTimeGMT` ("YYYY-MM-DD HH:MM:SS", UTC, no zone suffix) to an
 *  ISO-8601 UTC string, or null when unparseable. */
export function garminStartToIso(startTimeGMT: string): string | null {
  const m = /^(\d{4}-\d{2}-\d{2})[ T](\d{2}:\d{2}:\d{2})(?:\.\d+)?Z?$/.exec(startTimeGMT.trim());
  if (!m) return null;
  const ms = Date.parse(`${m[1]}T${m[2]}Z`);
  return Number.isNaN(ms) ? null : new Date(ms).toISOString();
}

/** Garmin type keys that name no sport. They never overwrite a Whoop sport. */
const GENERIC_TYPE_KEYS = new Set(["other", "uncategorized", "unknown", ""]);

// Garmin type key -> the sport label the rest of the app already uses. Whoop and
// HealthKit rows are lowercase, hyphenated for multi-word sports ("running",
// "weightlifting", "snow-shoveling"), and every sport breakdown / filter /
// colour keys on that exact string, so Garmin must speak the same vocabulary or
// a Garmin run would show up as a separate sport from Whoop's own runs. Run and
// bike variants fold into their base sport (the Garmin type key itself stays in
// `garmin_activities.type_key`).
const SPORT_NAMES: Record<string, string> = {
  running: "running",
  trail_running: "running",
  treadmill_running: "running",
  track_running: "running",
  virtual_run: "running",
  ultra_run: "running",
  walking: "walking",
  casual_walking: "walking",
  speed_walking: "walking",
  hiking: "hiking",
  cycling: "cycling",
  road_biking: "cycling",
  gravel_cycling: "cycling",
  mountain_biking: "cycling",
  indoor_cycling: "cycling",
  virtual_ride: "cycling",
  lap_swimming: "swimming",
  open_water_swimming: "swimming",
  swimming: "swimming",
  strength_training: "weightlifting",
  stair_climbing: "stairs",
  indoor_rowing: "rowing",
  hiit: "hiit",
};

export function isGenericTypeKey(typeKey: string | null | undefined): boolean {
  return GENERIC_TYPE_KEYS.has((typeKey ?? "").toLowerCase());
}

/** App sport label for a Garmin `activityType.typeKey`. Known keys map onto the
 *  existing vocabulary (see SPORT_NAMES); others are kebab-cased
 *  ("stand_up_paddleboarding" -> "stand-up-paddleboarding"). Generic keys
 *  return null (no sport claim). */
export function garminSportName(typeKey: string | null | undefined): string | null {
  const key = (typeKey ?? "").toLowerCase();
  if (isGenericTypeKey(key)) return null;
  return (
    SPORT_NAMES[key] ??
    key
      .split("_")
      .filter(Boolean)
      .join("-")
  );
}

export type NormalizedGarminActivity = {
  activity_id: string;
  start_utc: string;
  end_utc: string;
  duration_sec: number;
  type_key: string | null;
  sport: string | null;
  name: string | null;
  distance_m: number | null;
  avg_hr: number | null;
  max_hr: number | null;
  avg_speed_mps: number | null;
  avg_cadence_spm: number | null;
  elevation_gain_m: number | null;
  calories: number | null;
  /** Seconds in HR zones 1..5, or null when Garmin sent none. */
  hr_zones: number[] | null;
};

function num(v: unknown): number | null {
  return typeof v === "number" && Number.isFinite(v) ? v : null;
}

/** Normalize one activity-search item. Returns null for a row we cannot place
 *  in time (no id, unparseable start, non-positive duration). */
export function normalizeGarminActivity(
  a: Record<string, unknown>,
): NormalizedGarminActivity | null {
  const id = a.activityId;
  if (typeof id !== "number" && typeof id !== "string") return null;
  const activity_id = String(id).trim();
  if (!activity_id) return null;
  const start_utc = typeof a.startTimeGMT === "string" ? garminStartToIso(a.startTimeGMT) : null;
  const duration_sec = num(a.duration);
  if (!start_utc || duration_sec == null || duration_sec <= 0) return null;

  const type = a.activityType as { typeKey?: unknown } | null | undefined;
  const type_key = typeof type?.typeKey === "string" ? type.typeKey : null;
  const zones = [1, 2, 3, 4, 5].map((z) => num(a[`hrTimeInZone_${z}`]));
  const distance = num(a.distance);

  return {
    activity_id,
    start_utc,
    end_utc: new Date(Date.parse(start_utc) + duration_sec * 1000).toISOString(),
    duration_sec,
    type_key,
    sport: garminSportName(type_key),
    name: typeof a.activityName === "string" ? a.activityName : null,
    distance_m: distance != null && distance > 0 ? distance : null,
    avg_hr: num(a.averageHR),
    max_hr: num(a.maxHR),
    avg_speed_mps: num(a.averageSpeed),
    avg_cadence_spm: num(a.averageRunningCadenceInStepsPerMinute),
    elevation_gain_m: num(a.elevationGain),
    calories: num(a.calories),
    hr_zones: zones.every((z) => z == null) ? null : zones.map((z) => z ?? 0),
  };
}
