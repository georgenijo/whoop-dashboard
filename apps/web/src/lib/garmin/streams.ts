// Shapes of the chart-ready data derived from a Garmin activity file. Types and
// constants only (plus tiny pure helpers) so server code, the DB read module and
// client components can all import it without pulling in the FIT decoder.

/** Bump when the derivation changes; rows with an older version are re-derived
 *  from the stored original file on a later sync (no new download needed). */
export const GARMIN_STREAMS_PARSER_VERSION = 2;

/** Time-aligned series on one uniform grid: point `i` is `i * step_sec` seconds
 *  after the first record. A `null` entry is a gap (sensor dropout, timer
 *  paused); a whole channel is `null` when the file carried none of it. */
export type GarminSeries = {
  step_sec: number;
  /** bpm */
  hr: (number | null)[] | null;
  /** m/s — pace is derived at render time (1000 / speed) */
  speed: (number | null)[] | null;
  /** metres above sea level */
  alt: (number | null)[] | null;
  /** steps/min for running and walking (FIT stores strides/min per leg, ×2 here), rpm otherwise */
  cad: (number | null)[] | null;
  /** watts */
  pwr: (number | null)[] | null;
  /** cumulative metres */
  dist: (number | null)[] | null;
  /** millimetres per step (FIT `step_length`); null/absent when the watch recorded none
   *  (absent on streams derived before parser version 2) */
  stride?: (number | null)[] | null;
};

/** Route in degrees, simplified (Douglas-Peucker). `bbox` is computed from the
 *  full-resolution track: [minLat, minLon, maxLat, maxLon]. */
export type GarminRoute = {
  points: [number, number][];
  bbox: [number, number, number, number];
};

export type GarminLap = {
  index: number;
  /** Seconds after the first record. */
  start_sec: number;
  duration_sec: number | null;
  distance_m: number | null;
  avg_hr: number | null;
  max_hr: number | null;
  avg_speed_mps: number | null;
  elev_gain_m: number | null;
  elev_loss_m: number | null;
  avg_cadence_spm: number | null;
  avg_power_w: number | null;
};

/** How the athlete rated the session on the watch (FIT session message). Both
 *  are optional: the prompt appears only when the user answers it. */
export type GarminSessionEffort = {
  /** Garmin's 0-100 "how did it feel" scale: 0 very weak ... 100 very strong. */
  feel: number | null;
  /** Rating of perceived exertion, 1-10 (FIT stores it x10, 10-100). */
  rpe: number | null;
};

export type ParsedGarminActivity = {
  start_utc: string;
  duration_sec: number;
  sport: string | null;
  record_count: number;
  series: GarminSeries | null;
  route: GarminRoute | null;
  laps: GarminLap[];
  session: GarminSessionEffort | null;
};

/** What the workout page and Coach read back. */
export type GarminStreams = {
  activity_id: string;
  record_count: number | null;
  series: GarminSeries | null;
  route: GarminRoute | null;
  laps: GarminLap[];
  session: GarminSessionEffort | null;
};

/** Pace (seconds per km) from speed (m/s); null when standing still. */
export function paceFromSpeed(mps: number | null | undefined): number | null {
  return mps != null && Number.isFinite(mps) && mps > 0.3 ? 1000 / mps : null;
}

const FEEL_LABELS = ["Very weak", "Weak", "Normal", "Strong", "Very strong"] as const;

/** Garmin's feel value (0-100 in steps of 25) as its label. */
export function feelLabel(feel: number | null | undefined): string | null {
  if (feel == null || !Number.isFinite(feel) || feel < 0 || feel > 100) return null;
  return FEEL_LABELS[Math.min(4, Math.round(feel / 25))];
}
