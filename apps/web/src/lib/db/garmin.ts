import "server-only";
import { parseRunExtras, type GarminRunExtras } from "@/lib/garmin/run-metrics";
import type {
  GarminLap,
  GarminRoute,
  GarminSeries,
  GarminSessionEffort,
  GarminStreams,
} from "@/lib/garmin/streams";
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
  /** Training effect / load / stride / fastest splits / ... read from the
   *  stored activity-list item. Every field is nullable. */
  extras: GarminRunExtras;
};

type Row = Omit<GarminRunMetrics, "avg_pace_sec_per_km" | "hr_zone_seconds" | "extras"> & {
  workout_id: string;
  hr_zones: string | null;
  raw: string | null;
};

const COLUMNS =
  "activity_id, workout_id, type_key, name, distance_m, avg_hr, max_hr, avg_speed_mps, avg_cadence_spm, elevation_gain_m, calories, hr_zones, raw";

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
  const { workout_id: _workoutId, hr_zones: _hrZones, raw, ...rest } = r;
  void _workoutId;
  void _hrZones;
  return {
    ...rest,
    extras: parseRunExtras(raw),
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

/** Which of the given workouts have a linked Garmin activity with usable route
 *  points (>= 2, the same bar `toRoute` applies), in ONE scoped read that never
 *  loads the points themselves. Empty when the Garmin tables do not exist. */
export function getGarminRouteWorkoutIds(
  userId: number,
  workoutIds: string[],
): Set<string> {
  const out = new Set<string>();
  if (workoutIds.length === 0) return out;
  try {
    const placeholders = workoutIds.map(() => "?").join(", ");
    const rows = forUser(userId).all<{ workout_id: string }>(
      `SELECT g.workout_id
       FROM garmin_activities g
       JOIN garmin_activity_streams s
         ON s.user_id = g.user_id AND s.activity_id = g.activity_id
       WHERE g.workout_id IN (${placeholders}) AND s.status = 'ok' AND s.route IS NOT NULL
         AND CASE WHEN json_valid(s.route) THEN json_array_length(s.route, '$.points') ELSE 0 END >= 2
         AND g.user_id = ?`,
      ...workoutIds,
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

// ---- Streams (HR / pace / elevation series, route, laps) ----------------------
// Derived from the Garmin original file (lib/garmin/fit.ts) and stored in
// `garmin_activity_streams`, keyed by Garmin activity and joined to the workout
// through `garmin_activities.workout_id`. Only status 'ok' rows are returned.

function parseJson(text: string | null): unknown {
  if (!text) return null;
  try {
    return JSON.parse(text) as unknown;
  } catch {
    return null;
  }
}

function isNumOrNull(v: unknown): v is number | null {
  return v === null || (typeof v === "number" && Number.isFinite(v));
}

function channel(v: unknown, n: number): (number | null)[] | null {
  if (!Array.isArray(v) || v.length !== n || !v.every(isNumOrNull)) return null;
  return v as (number | null)[];
}

function toSeries(raw: unknown): GarminSeries | null {
  if (!raw || typeof raw !== "object") return null;
  const o = raw as Record<string, unknown>;
  const step = o.step_sec;
  if (typeof step !== "number" || !Number.isFinite(step) || step <= 0) return null;
  // The first non-null channel fixes the grid length; the rest must match it.
  const first = ["hr", "speed", "alt", "cad", "pwr", "dist", "stride"]
    .map((k) => o[k])
    .find((v) => Array.isArray(v)) as unknown[] | undefined;
  if (!first || first.length === 0) return null;
  const n = first.length;
  const series: GarminSeries = {
    step_sec: step,
    hr: channel(o.hr, n),
    speed: channel(o.speed, n),
    alt: channel(o.alt, n),
    cad: channel(o.cad, n),
    pwr: channel(o.pwr, n),
    dist: channel(o.dist, n),
    stride: channel(o.stride, n),
  };
  return Object.values(series).some((v) => Array.isArray(v)) ? series : null;
}

function toRoute(raw: unknown): GarminRoute | null {
  if (!raw || typeof raw !== "object") return null;
  const o = raw as { points?: unknown; bbox?: unknown };
  if (!Array.isArray(o.points) || o.points.length < 2) return null;
  const pts = o.points as unknown[];
  const ok = pts.every(
    (p) =>
      Array.isArray(p) &&
      p.length === 2 &&
      typeof p[0] === "number" &&
      typeof p[1] === "number" &&
      Number.isFinite(p[0]) &&
      Number.isFinite(p[1]),
  );
  if (!ok) return null;
  const b = o.bbox;
  if (!Array.isArray(b) || b.length !== 4 || !b.every((v) => typeof v === "number" && Number.isFinite(v))) {
    return null;
  }
  return { points: pts as [number, number][], bbox: b as [number, number, number, number] };
}

function toLaps(raw: unknown): GarminLap[] {
  if (!Array.isArray(raw)) return [];
  const out: GarminLap[] = [];
  for (const l of raw) {
    if (!l || typeof l !== "object") continue;
    const o = l as Record<string, unknown>;
    const keys = [
      "start_sec",
      "duration_sec",
      "distance_m",
      "avg_hr",
      "max_hr",
      "avg_speed_mps",
      "elev_gain_m",
      "elev_loss_m",
      "avg_cadence_spm",
      "avg_power_w",
    ] as const;
    if (typeof o.index !== "number" || !keys.every((k) => isNumOrNull(o[k] ?? null))) continue;
    out.push({
      index: o.index,
      start_sec: (o.start_sec as number | null) ?? 0,
      duration_sec: (o.duration_sec as number | null) ?? null,
      distance_m: (o.distance_m as number | null) ?? null,
      avg_hr: (o.avg_hr as number | null) ?? null,
      max_hr: (o.max_hr as number | null) ?? null,
      avg_speed_mps: (o.avg_speed_mps as number | null) ?? null,
      elev_gain_m: (o.elev_gain_m as number | null) ?? null,
      elev_loss_m: (o.elev_loss_m as number | null) ?? null,
      avg_cadence_spm: (o.avg_cadence_spm as number | null) ?? null,
      avg_power_w: (o.avg_power_w as number | null) ?? null,
    });
  }
  return out;
}

type StreamsRow = {
  workout_id: string;
  activity_id: string;
  record_count: number | null;
  series: string | null;
  route: string | null;
  laps: string | null;
  session: string | null;
};

function toSession(raw: unknown): GarminSessionEffort | null {
  if (!raw || typeof raw !== "object") return null;
  const o = raw as Record<string, unknown>;
  const feel = typeof o.feel === "number" && Number.isFinite(o.feel) ? o.feel : null;
  const rpe = typeof o.rpe === "number" && Number.isFinite(o.rpe) ? o.rpe : null;
  return feel == null && rpe == null ? null : { feel, rpe };
}

/** The Garmin streams of one workout, or null (no linked activity, no file yet,
 *  an unusable file, or a DB that never ran the Garmin migration). */
export function getGarminStreamsForWorkout(
  userId: number,
  workoutId: string,
): GarminStreams | null {
  try {
    const r = forUser(userId).get<StreamsRow>(
      `SELECT g.workout_id, g.activity_id, s.record_count, s.series, s.route, s.laps, s.session
       FROM garmin_activities g
       JOIN garmin_activity_streams s
         ON s.user_id = g.user_id AND s.activity_id = g.activity_id
       WHERE g.workout_id = ? AND s.status = 'ok' AND g.user_id = ?`,
      workoutId,
    );
    if (!r) return null;
    return {
      activity_id: r.activity_id,
      record_count: r.record_count,
      series: toSeries(parseJson(r.series)),
      route: toRoute(parseJson(r.route)),
      laps: toLaps(parseJson(r.laps)),
      session: toSession(parseJson(r.session)),
    };
  } catch {
    return null; // "no such table"
  }
}

/** Feel / RPE the athlete entered on the watch, for several workouts (keyed by
 *  `workouts.id`; only those that have one). Kept apart from the metrics read
 *  so a database without the `session` column degrades just this field. */
export function getGarminSessionsForWorkouts(
  userId: number,
  workoutIds: string[],
): Map<string, GarminSessionEffort> {
  const out = new Map<string, GarminSessionEffort>();
  if (workoutIds.length === 0) return out;
  try {
    const placeholders = workoutIds.map(() => "?").join(", ");
    const rows = forUser(userId).all<{ workout_id: string; session: string | null }>(
      `SELECT g.workout_id, s.session
       FROM garmin_activities g
       JOIN garmin_activity_streams s
         ON s.user_id = g.user_id AND s.activity_id = g.activity_id
       WHERE g.workout_id IN (${placeholders}) AND s.status = 'ok' AND s.session IS NOT NULL
         AND g.user_id = ?`,
      ...workoutIds,
    );
    for (const r of rows) {
      const session = toSession(parseJson(r.session));
      if (session) out.set(r.workout_id, session);
    }
  } catch {
    // "no such table / column"
  }
  return out;
}

// ---- VO2 max -------------------------------------------------------------------

export type GarminVo2MaxRow = {
  /** YYYY-MM-DD */
  date: string;
  /** "running" | "cycling" */
  sport: string;
  /** ml/kg/min: the precise estimate when Garmin gave one, else the rounded. */
  vo2max: number;
};

/** Daily VO2 max estimates in `[startDate, endDate]` (inclusive YYYY-MM-DD),
 *  oldest first. Empty when nothing is stored or the table does not exist. */
export function getGarminVo2Max(
  userId: number,
  startDate: string,
  endDate: string,
): GarminVo2MaxRow[] {
  try {
    const rows = forUser(userId).all<{
      calendar_date: string;
      sport: string;
      value_precise: number | null;
      value: number | null;
    }>(
      `SELECT calendar_date, sport, value_precise, value
       FROM garmin_vo2max
       WHERE calendar_date >= ? AND calendar_date <= ? AND user_id = ?
       ORDER BY calendar_date ASC, sport ASC`,
      startDate,
      endDate,
    );
    const out: GarminVo2MaxRow[] = [];
    for (const r of rows) {
      const v = r.value_precise ?? r.value;
      if (v != null && Number.isFinite(v)) out.push({ date: r.calendar_date, sport: r.sport, vo2max: v });
    }
    return out;
  } catch {
    return []; // "no such table"
  }
}

/** Laps only (no series, no route, no coordinates) for several workouts — what
 *  the Coach gets. Keyed by `workouts.id`. */
export function getGarminLapsForWorkouts(
  userId: number,
  workoutIds: string[],
): Map<string, GarminLap[]> {
  const out = new Map<string, GarminLap[]>();
  if (workoutIds.length === 0) return out;
  try {
    const placeholders = workoutIds.map(() => "?").join(", ");
    const rows = forUser(userId).all<{ workout_id: string; laps: string | null }>(
      `SELECT g.workout_id, s.laps
       FROM garmin_activities g
       JOIN garmin_activity_streams s
         ON s.user_id = g.user_id AND s.activity_id = g.activity_id
       WHERE g.workout_id IN (${placeholders}) AND s.status = 'ok' AND g.user_id = ?`,
      ...workoutIds,
    );
    for (const r of rows) {
      const laps = toLaps(parseJson(r.laps));
      if (laps.length > 0) out.set(r.workout_id, laps);
    }
  } catch {
    // "no such table"
  }
  return out;
}
