import type { GarminLap, GarminSeries } from "@/lib/garmin/streams";
import type { HrSeriesPayload } from "@/lib/ios/workout-detail";

/**
 * Pure shaping behind the run page: heart-rate zones, splits, the route's
 * geometry and the series drawn under it. A port of `RunGeometry.swift`
 * (apps/ios/Sources/Activity/RunGeometry.swift), so a run reads the same on
 * the web and the phone. No views: each rule is tested.
 */

// ---------- Heart-rate zones ----------

/**
 * Fractions of max heart rate where zones 2 to 5 begin. The same scheme the app
 * has always used for Whoop zones: 50 to 60 percent is zone 1, and 90 and up is
 * zone 5. Garmin's payload carries minutes in each zone but no thresholds, so
 * there are no per-activity bounds to prefer.
 */
export const ZONE_FLOORS: readonly number[] = [0.6, 0.7, 0.8, 0.9];

/** The zone, 1 to 5, for a heart rate. Readings below 50 percent of max belong to zone 1 as well. */
export function zoneOf(bpm: number, maxHr: number): number {
  if (!(maxHr > 0) || !Number.isFinite(bpm)) return 1;
  const fraction = bpm / maxHr;
  return 1 + ZONE_FLOORS.filter((floor) => fraction >= floor).length;
}

// ---------- Splits ----------

export type Split = {
  /** 1-based: the first mile (or kilometre). */
  index: number;
  /** Seconds to cover one full unit. */
  seconds: number;
};

/**
 * Splits for one distance unit: from the laps when they are that long,
 * otherwise from the cumulative-distance series. Full units only.
 */
export function makeSplits(
  laps: readonly GarminLap[] | undefined,
  series: GarminSeries | undefined,
  unitMeters: number,
): Split[] {
  if (laps && laps.length > 0) {
    const fromLap = splitsFromLaps(laps, unitMeters);
    if (fromLap) return fromLap;
  }
  if (series?.dist) return splitsFromSeries(series.dist, series.step_sec, unitMeters);
  return [];
}

/** Laps are usable when every lap but the last is one unit long (within 3 percent) and the last is no longer than one. */
export function splitsFromLaps(laps: readonly GarminLap[], unitMeters: number): Split[] | null {
  if (laps.length === 0) return null;
  const isUnit = (lap: GarminLap) =>
    lap.distance_m != null &&
    lap.duration_sec != null &&
    lap.duration_sec > 0 &&
    Math.abs(lap.distance_m - unitMeters) <= unitMeters * 0.03;
  if (!laps.slice(0, -1).every(isUnit)) return null;
  const last = laps[laps.length - 1];
  if (!isUnit(last) && (last.distance_m ?? Infinity) > unitMeters * 1.03) return null;
  const full = laps.filter(isUnit);
  if (full.length === 0) return null;
  return full.map((lap, offset) => ({
    index: offset + 1,
    seconds: ((lap.duration_sec ?? 0) * unitMeters) / (lap.distance_m ?? unitMeters),
  }));
}

/** Time at each whole-unit mark by linear interpolation of the cumulative distance; the time between marks is the split. */
export function splitsFromSeries(dist: readonly (number | null)[], stepSec: number, unitMeters: number): Split[] {
  if (!(stepSec > 0)) return [];
  const marks: number[] = [0];
  let previous: { t: number; d: number } | null = null;
  let next = unitMeters;
  dist.forEach((value, i) => {
    if (value == null || !Number.isFinite(value)) return;
    const t = i * stepSec;
    if (previous) {
      while (value >= next && value > previous.d) {
        marks.push(previous.t + ((t - previous.t) * (next - previous.d)) / (value - previous.d));
        next += unitMeters;
      }
    }
    previous = { t, d: value };
  });
  const out: Split[] = [];
  for (let i = 1; i < marks.length; i++) out.push({ index: i, seconds: marks[i] - marks[i - 1] });
  return out;
}

export function fastestSplit(splits: readonly Split[]): Split | null {
  return splits.reduce<Split | null>((best, s) => (best === null || s.seconds < best.seconds ? s : best), null);
}

/** Share of the run at the end of each full split; the finish gets no tick of its own. */
export function splitEdges(count: number, meters: number | null, unitMeters: number): number[] {
  if (meters == null || !(meters > 0) || count <= 0) return [];
  return Array.from({ length: count }, (_, i) => Math.min(1, ((i + 1) * unitMeters) / meters));
}

// ---------- Route ----------

export type RoutePoint = { lat: number; lon: number };
export type RouteBead = { index: number; point: RoutePoint };
/** A stretch of the route in one heart-rate zone. */
export type RouteSegment = { zone: number; points: RoutePoint[] };

/** Garmin's `[lat, lon]` pairs; pairs that are not finite or in range are dropped. */
export function routePoints(raw: readonly (readonly number[])[]): RoutePoint[] {
  const out: RoutePoint[] = [];
  for (const pair of raw) {
    if (pair.length < 2 || !Number.isFinite(pair[0]) || !Number.isFinite(pair[1])) continue;
    if (Math.abs(pair[0]) > 90 || Math.abs(pair[1]) > 180) continue;
    out.push({ lat: pair[0], lon: pair[1] });
  }
  return out;
}

/** At most `maxCount` points, evenly spaced, always keeping the first and last. */
export function decimate<T>(points: readonly T[], maxCount: number): T[] {
  if (points.length <= maxCount || maxCount < 2) return [...points];
  const step = (points.length - 1) / (maxCount - 1);
  return Array.from({ length: maxCount }, (_, i) => points[Math.min(points.length - 1, Math.round(i * step))]);
}

/** Great-circle metres between two points. */
export function distanceBetween(a: RoutePoint, b: RoutePoint): number {
  const r = 6_371_000;
  const p1 = (a.lat * Math.PI) / 180;
  const p2 = (b.lat * Math.PI) / 180;
  const dp = p2 - p1;
  const dl = ((b.lon - a.lon) * Math.PI) / 180;
  const h = Math.sin(dp / 2) ** 2 + Math.cos(p1) * Math.cos(p2) * Math.sin(dl / 2) ** 2;
  return 2 * r * Math.asin(Math.min(1, Math.sqrt(h)));
}

/** Metres from the start to each point. */
export function cumulative(points: readonly RoutePoint[]): number[] {
  let total = 0;
  return points.map((p, i) => {
    if (i > 0) total += distanceBetween(points[i - 1], p);
    return total;
  });
}

/** The point `fraction` (0 to 1) of the way along the route. */
export function pointAtFraction(fraction: number, points: readonly RoutePoint[], along: readonly number[]): RoutePoint | null {
  if (points.length === 0 || points.length !== along.length) return null;
  const total = along[along.length - 1];
  if (!(total > 0)) return points[0];
  const target = Math.min(Math.max(fraction, 0), 1) * total;
  let lo = 0;
  let hi = along.length - 1;
  while (hi - lo > 1) {
    const mid = (lo + hi) >> 1;
    if (along[mid] <= target) lo = mid;
    else hi = mid;
  }
  const span = along[hi] - along[lo];
  const t = span > 0 ? (target - along[lo]) / span : 0;
  return {
    lat: points[lo].lat + (points[hi].lat - points[lo].lat) * t,
    lon: points[lo].lon + (points[hi].lon - points[lo].lon) * t,
  };
}

/** Where the mile (or kilometre) beads go: each whole unit of the run's distance, placed by its share of the route's length. */
export function beadsFor(points: readonly RoutePoint[], totalMeters: number, unitMeters: number): RouteBead[] {
  if (!(totalMeters > 0) || !(unitMeters > 0) || points.length === 0) return [];
  const along = cumulative(points);
  const n = Math.floor(totalMeters / unitMeters);
  const beads: RouteBead[] = [];
  for (let k = 1; k <= n; k++) {
    const p = pointAtFraction((k * unitMeters) / totalMeters, points, along);
    if (p) beads.push({ index: k, point: p });
  }
  return beads;
}

/**
 * The route cut into stretches of one zone. `zoneAtFraction` gives the zone at
 * a share (0 to 1) of the way along the run; neighbouring segments share their
 * boundary point so the line is unbroken.
 */
export function segmentsFor(points: readonly RoutePoint[], zoneAtFraction: (fraction: number) => number): RouteSegment[] {
  if (points.length < 2) return [];
  const along = cumulative(points);
  const total = Math.max(along[along.length - 1], 1e-9);
  const segments: RouteSegment[] = [];
  let current: RouteSegment = { zone: zoneAtFraction(0), points: [points[0]] };
  for (let i = 1; i < points.length; i++) {
    const zone = zoneAtFraction(along[i] / total);
    current.points.push(points[i]);
    if (zone !== current.zone) {
      segments.push(current);
      current = { zone, points: [points[i]] };
    }
  }
  if (current.points.length >= 2) segments.push(current);
  return segments;
}

// ---------- The series under the route ----------

export type ProfileSample = {
  /** Share of the run's distance, 0 to 1. */
  x: number;
  value: number;
};

/** Heart rate and elevation laid out along the run's distance (0 to 1), the one x axis the chart and the pace ruler share. */
export type RunProfile = {
  /** Heart rate in bpm, smoothed. */
  heartRate: ProfileSample[];
  /** Altitude in metres, smoothed. */
  altitude: ProfileSample[];
};

/** Samples averaged on each side: ~95 s of heart rate and ~85 s of altitude on the 5-second grid. */
export const HEART_RATE_WINDOW = 9;
export const ALTITUDE_WINDOW = 8;
export const MAX_PROFILE_SAMPLES = 240;

export function makeProfile(series: GarminSeries | undefined, whoop: HrSeriesPayload | null | undefined): RunProfile {
  if (series) {
    const count = Math.max(series.hr?.length ?? 0, series.alt?.length ?? 0);
    const xs = xPositions(count, series.dist ?? null);
    return {
      heartRate: profileSamples(series.hr, xs, HEART_RATE_WINDOW),
      altitude: profileSamples(series.alt, xs, ALTITUDE_WINDOW),
    };
  }
  if (whoop && whoop.bpm.length > 1) {
    const xs = xPositions(whoop.bpm.length, null);
    return { heartRate: profileSamples(whoop.bpm, xs, HEART_RATE_WINDOW), altitude: [] };
  }
  return { heartRate: [], altitude: [] };
}

/** Each index's share of the distance; by index when the series has no (or a non-increasing) distance. */
export function xPositions(count: number, dist: readonly (number | null)[] | null): number[] {
  if (count <= 1) return new Array<number>(count).fill(0);
  if (dist && dist.length >= count) {
    const filled: number[] = [];
    let last = 0;
    for (const value of dist.slice(0, count)) {
      if (value != null && Number.isFinite(value) && value >= last) last = value;
      filled.push(last);
    }
    const total = filled[filled.length - 1];
    if (total > 0) return filled.map((d) => d / total);
  }
  return Array.from({ length: count }, (_, i) => i / (count - 1));
}

/** A moving average over the valid samples, decimated to `MAX_PROFILE_SAMPLES`. */
export function profileSamples(
  values: readonly (number | null)[] | null | undefined,
  xs: readonly number[],
  window: number,
): ProfileSample[] {
  if (!values || values.length !== xs.length || values.length < 2) return [];
  const out: ProfileSample[] = [];
  for (let i = 0; i < values.length; i++) {
    if (values[i] == null) continue;
    const lo = Math.max(0, i - window);
    const hi = Math.min(values.length - 1, i + window);
    let sum = 0;
    let n = 0;
    for (let j = lo; j <= hi; j++) {
      const v = values[j];
      if (v != null && Number.isFinite(v)) {
        sum += v;
        n++;
      }
    }
    if (n > 0) out.push({ x: xs[i], value: sum / n });
  }
  return decimate(out, MAX_PROFILE_SAMPLES);
}

/** The smoothed heart rate at a share of the distance (nearest sample). */
export function heartRateAt(profile: RunProfile, x: number): number | null {
  const hr = profile.heartRate;
  if (hr.length === 0) return null;
  let lo = 0;
  let hi = hr.length - 1;
  while (hi - lo > 1) {
    const mid = (lo + hi) >> 1;
    if (hr[mid].x <= x) lo = mid;
    else hi = mid;
  }
  return Math.abs(hr[lo].x - x) <= Math.abs(hr[hi].x - x) ? hr[lo].value : hr[hi].value;
}

// ---------- Fitting a route into a viewport ----------

export type Fit = {
  centerLat: number;
  centerLon: number;
  pointsPerDegree: number;
  cosLat: number;
  width: number;
  height: number;
};

export type Insets = { top: number; leading: number; bottom: number; trailing: number };

/**
 * Fits a route into a viewport, north up and true to shape (longitude is scaled
 * by the cosine of the latitude), leaving `insets` clear.
 */
export function fitRoute(points: readonly RoutePoint[], width: number, height: number, insets: Insets): Fit | null {
  if (points.length === 0 || !(width > 0) || !(height > 0)) return null;
  let minLat = points[0].lat;
  let maxLat = minLat;
  let minLon = points[0].lon;
  let maxLon = minLon;
  for (const p of points) {
    minLat = Math.min(minLat, p.lat);
    maxLat = Math.max(maxLat, p.lat);
    minLon = Math.min(minLon, p.lon);
    maxLon = Math.max(maxLon, p.lon);
  }
  const lat0 = (minLat + maxLat) / 2;
  const cosLat = Math.cos((lat0 * Math.PI) / 180);
  const spanY = Math.max(maxLat - minLat, 1e-6);
  const spanX = Math.max((maxLon - minLon) * cosLat, 1e-6);
  const availableW = Math.max(1, width - insets.leading - insets.trailing);
  const availableH = Math.max(1, height - insets.top - insets.bottom);
  const scale = Math.min(availableW / spanX, availableH / spanY);
  const shiftX = width / 2 - (insets.leading + availableW / 2);
  const shiftY = height / 2 - (insets.top + availableH / 2);
  const centerLon = (minLon + maxLon) / 2 + shiftX / scale / Math.max(cosLat, 1e-6);
  // Screen y grows downward, latitude upward.
  const centerLat = lat0 - shiftY / scale;
  return { centerLat, centerLon, pointsPerDegree: scale, cosLat, width, height };
}

/** Where a point lands in the viewport. */
export function projectPoint(fit: Fit, p: RoutePoint): { x: number; y: number } {
  return {
    x: fit.width / 2 + (p.lon - fit.centerLon) * fit.cosLat * fit.pointsPerDegree,
    y: fit.height / 2 - (p.lat - fit.centerLat) * fit.pointsPerDegree,
  };
}
