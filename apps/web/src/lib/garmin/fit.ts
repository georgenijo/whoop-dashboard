import { Decoder, Stream } from "@garmin/fitsdk";
import {
  downsampleSeries,
  MAX_ROUTE_POINTS,
  routeBbox,
  simplifyRoute,
  type RawSample,
} from "./downsample";
import type { GarminLap, GarminRoute, GarminSessionEffort, ParsedGarminActivity } from "./streams";

// FIT activity file -> chart-ready streams. Parsing uses Garmin's official
// decoder; everything here is derivation (units, cadence convention, route and
// series downsampling). Pure: no DB, no network, no logging of coordinates.

/** FIT stores position as semicircles: degrees = semicircles * 180 / 2^31. */
const SEMICIRCLE_TO_DEG = 180 / 2 ** 31;
/** FIT epoch (1989-12-31T00:00:00Z) in Unix seconds, for raw numeric timestamps. */
const FIT_EPOCH_UNIX_SEC = 631_065_600;
const MAX_LAPS = 200;
/** Running/walking cadence is recorded as strides per minute (one foot). */
const DOUBLED_CADENCE_SPORTS = new Set(["running", "walking", "hiking"]);

export class FitParseError extends Error {
  constructor(message: string) {
    super(message);
    this.name = "FitParseError";
  }
}

function timeMs(value: unknown): number | null {
  if (value instanceof Date) {
    const ms = value.getTime();
    return Number.isFinite(ms) ? ms : null;
  }
  if (typeof value === "number" && Number.isFinite(value)) {
    return (value + FIT_EPOCH_UNIX_SEC) * 1000;
  }
  return null;
}

function num(value: unknown): number | null {
  return typeof value === "number" && Number.isFinite(value) ? value : null;
}

function positive(value: unknown): number | null {
  const v = num(value);
  return v != null && v > 0 ? v : null;
}

function validPoint(latSemi: unknown, lonSemi: unknown): [number, number] | null {
  const a = num(latSemi);
  const b = num(lonSemi);
  if (a == null || b == null) return null;
  const lat = a * SEMICIRCLE_TO_DEG;
  const lon = b * SEMICIRCLE_TO_DEG;
  if (Math.abs(lat) > 90 || Math.abs(lon) > 180) return null;
  if (lat === 0 && lon === 0) return null; // "null island": a missing fix
  return [lat, lon];
}

function round(v: number | null, decimals: number): number | null {
  if (v == null) return null;
  const f = 10 ** decimals;
  return Math.round(v * f) / f;
}

/** Feel / RPE from the FIT session message. Both are user-entered and absent
 *  unless the watch asked and the athlete answered. Out-of-range values (a
 *  FIT "invalid" sentinel decodes to null, but be defensive) are dropped. */
function sessionEffort(session: Record<string, unknown> | undefined): GarminSessionEffort | null {
  if (!session) return null;
  const feel = num(session.workoutFeel);
  const rpeRaw = num(session.workoutRpe);
  const feelOk = feel != null && feel >= 0 && feel <= 100 ? Math.round(feel) : null;
  const rpe = rpeRaw != null && rpeRaw >= 10 && rpeRaw <= 100 ? round(rpeRaw / 10, 1) : null;
  return feelOk == null && rpe == null ? null : { feel: feelOk, rpe };
}

export function parseFitActivity(fit: Uint8Array): ParsedGarminActivity {
  let decoded: ReturnType<Decoder["read"]>;
  try {
    const decoder = new Decoder(Stream.fromByteArray(fit));
    if (!decoder.isFIT()) throw new FitParseError("not a FIT file");
    decoded = decoder.read();
  } catch (err) {
    if (err instanceof FitParseError) throw err;
    throw new FitParseError("FIT file could not be decoded");
  }
  const records = decoded.messages.recordMesgs ?? [];
  const lapMesgs = decoded.messages.lapMesgs ?? [];
  const sessionSport = decoded.messages.sessionMesgs?.[0]?.sport;
  const sport = typeof sessionSport === "string" ? sessionSport : null;
  const cadenceFactor = sport && DOUBLED_CADENCE_SPORTS.has(sport) ? 2 : 1;

  // A truncated file decodes partially with errors; keep what we got, but a
  // file with no usable records is a failure rather than an empty success.
  const timed = records
    .map((r) => ({ r, ms: timeMs(r.timestamp) }))
    .filter((x): x is { r: (typeof records)[number]; ms: number } => x.ms != null);
  if (timed.length === 0) {
    throw new FitParseError(
      decoded.errors.length > 0 ? "FIT file has no readable records" : "FIT file has no records",
    );
  }
  const startMs = timed[0].ms;

  const samples: RawSample[] = [];
  const track: [number, number][] = [];
  for (const { r, ms } of timed) {
    const cad = num(r.cadence);
    samples.push({
      t: (ms - startMs) / 1000,
      hr: positive(r.heartRate),
      speed: num(r.enhancedSpeed ?? r.speed),
      alt: num(r.enhancedAltitude ?? r.altitude),
      cad: cad == null ? null : (cad + (num(r.fractionalCadence) ?? 0)) * cadenceFactor,
      pwr: num(r.power),
      dist: num(r.distance),
      stride: positive(r.stepLength),
    });
    const p = validPoint(r.positionLat, r.positionLong);
    if (p) track.push(p);
  }

  let route: GarminRoute | null = null;
  if (track.length >= 2) {
    route = {
      points: simplifyRoute(track, MAX_ROUTE_POINTS),
      bbox: routeBbox(track),
    };
  }

  const laps: GarminLap[] = [];
  for (const lap of lapMesgs) {
    if (laps.length >= MAX_LAPS) break;
    const lapStart = timeMs(lap.startTime);
    const duration = positive(lap.totalTimerTime) ?? positive(lap.totalElapsedTime);
    if (lapStart == null || duration == null) continue;
    const distance = num(lap.totalDistance);
    const avgCad = num(lap.avgCadence);
    laps.push({
      index: laps.length + 1,
      start_sec: Math.max(0, Math.round((lapStart - startMs) / 1000)),
      duration_sec: round(duration, 1),
      distance_m: round(distance, 1),
      avg_hr: round(positive(lap.avgHeartRate), 0),
      max_hr: round(positive(lap.maxHeartRate), 0),
      avg_speed_mps: round(
        positive(lap.enhancedAvgSpeed ?? lap.avgSpeed) ??
          (distance != null && distance > 0 ? distance / duration : null),
        3,
      ),
      elev_gain_m: round(num(lap.totalAscent), 0),
      elev_loss_m: round(num(lap.totalDescent), 0),
      avg_cadence_spm:
        avgCad == null ? null : round((avgCad + (num(lap.avgFractionalCadence) ?? 0)) * cadenceFactor, 0),
      avg_power_w: round(positive(lap.avgPower), 0),
    });
  }

  const lastMs = timed[timed.length - 1].ms;
  return {
    start_utc: new Date(startMs).toISOString(),
    duration_sec: Math.round((lastMs - startMs) / 1000),
    sport,
    record_count: timed.length,
    series: downsampleSeries(samples),
    route,
    laps,
    session: sessionEffort(decoded.messages.sessionMesgs?.[0] as Record<string, unknown> | undefined),
  };
}
