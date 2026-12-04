import type { GarminSeries } from "./streams";

// Pure downsampling helpers for the Garmin streams (no FIT, no DB).

export const MAX_SERIES_POINTS = 1500;
export const MIN_STEP_SEC = 5;
export const MAX_ROUTE_POINTS = 2000;

export type RawSample = {
  /** Seconds since the first record. */
  t: number;
  hr: number | null;
  speed: number | null;
  alt: number | null;
  cad: number | null;
  pwr: number | null;
  dist: number | null;
  stride?: number | null;
};

function round(v: number, decimals: number): number {
  const f = 10 ** decimals;
  return Math.round(v * f) / f;
}

/**
 * Bucket-average 1 Hz samples onto a uniform grid of at least 5 s, widened so
 * the result never exceeds `maxPoints` (a 24 h activity still fits). Channels
 * are averaged within a bucket; distance takes the bucket's last value (it is
 * cumulative). An empty bucket is `null`; a channel with no data at all is
 * `null` for the whole series.
 */
export function downsampleSeries(
  samples: RawSample[],
  maxPoints = MAX_SERIES_POINTS,
): GarminSeries | null {
  if (samples.length === 0) return null;
  const span = Math.max(0, samples[samples.length - 1].t);
  const step = Math.max(MIN_STEP_SEC, Math.ceil(span / Math.max(1, maxPoints - 1)));
  const n = Math.floor(span / step) + 1;

  const keys = ["hr", "speed", "alt", "cad", "pwr", "stride"] as const;
  const sums = Object.fromEntries(keys.map((k) => [k, new Float64Array(n)])) as Record<
    (typeof keys)[number],
    Float64Array
  >;
  const counts = Object.fromEntries(keys.map((k) => [k, new Uint32Array(n)])) as Record<
    (typeof keys)[number],
    Uint32Array
  >;
  const dist: (number | null)[] = new Array(n).fill(null);

  for (const s of samples) {
    if (!Number.isFinite(s.t) || s.t < 0) continue;
    const i = Math.min(n - 1, Math.floor(s.t / step));
    for (const k of keys) {
      const v = s[k];
      if (v != null && Number.isFinite(v)) {
        sums[k][i] += v;
        counts[k][i] += 1;
      }
    }
    if (s.dist != null && Number.isFinite(s.dist)) dist[i] = s.dist;
  }

  const channel = (k: (typeof keys)[number], decimals: number): (number | null)[] | null => {
    const out: (number | null)[] = new Array(n).fill(null);
    let any = false;
    for (let i = 0; i < n; i += 1) {
      if (counts[k][i] > 0) {
        out[i] = round(sums[k][i] / counts[k][i], decimals);
        any = true;
      }
    }
    return any ? out : null;
  };

  const distOut = dist.some((d) => d != null) ? dist.map((d) => (d == null ? null : round(d, 1))) : null;
  const series: GarminSeries = {
    step_sec: step,
    hr: channel("hr", 0),
    speed: channel("speed", 3),
    alt: channel("alt", 1),
    cad: channel("cad", 0),
    pwr: channel("pwr", 0),
    dist: distOut,
    stride: channel("stride", 0),
  };
  const hasAny = Object.values(series).some((v) => Array.isArray(v));
  return hasAny ? series : null;
}

// ---- Route simplification ---------------------------------------------------

const M_PER_DEG_LAT = 110_540;
const M_PER_DEG_LON_EQ = 111_320;

/** Perpendicular distance (metres) of `p` from segment a-b, in a local
 *  equirectangular projection (accurate enough at activity scale). */
function segmentDistanceM(
  p: [number, number],
  a: [number, number],
  b: [number, number],
  cosLat: number,
): number {
  const px = (p[1] - a[1]) * M_PER_DEG_LON_EQ * cosLat;
  const py = (p[0] - a[0]) * M_PER_DEG_LAT;
  const bx = (b[1] - a[1]) * M_PER_DEG_LON_EQ * cosLat;
  const by = (b[0] - a[0]) * M_PER_DEG_LAT;
  const len2 = bx * bx + by * by;
  if (len2 === 0) return Math.hypot(px, py);
  const u = Math.max(0, Math.min(1, (px * bx + py * by) / len2));
  return Math.hypot(px - u * bx, py - u * by);
}

/** Iterative Douglas-Peucker: indices of the points kept at tolerance `epsilonM`. */
function douglasPeucker(points: [number, number][], epsilonM: number, cosLat: number): boolean[] {
  const keep = new Array<boolean>(points.length).fill(false);
  keep[0] = true;
  keep[points.length - 1] = true;
  const stack: [number, number][] = [[0, points.length - 1]];
  while (stack.length > 0) {
    const [lo, hi] = stack.pop() as [number, number];
    let maxD = -1;
    let idx = -1;
    for (let i = lo + 1; i < hi; i += 1) {
      const d = segmentDistanceM(points[i], points[lo], points[hi], cosLat);
      if (d > maxD) {
        maxD = d;
        idx = i;
      }
    }
    if (idx >= 0 && maxD > epsilonM) {
      keep[idx] = true;
      stack.push([lo, idx], [idx, hi]);
    }
  }
  return keep;
}

/**
 * Shrink a track to at most `maxPoints` while keeping its shape: Douglas-Peucker
 * at 2 m, with the tolerance widened until the result fits. Endpoints are always
 * kept and order is preserved. Coordinates are rounded to 6 decimals (~0.1 m).
 */
export function simplifyRoute(
  points: [number, number][],
  maxPoints = MAX_ROUTE_POINTS,
): [number, number][] {
  const r6 = (v: number) => Math.round(v * 1e6) / 1e6;
  if (points.length <= 2) return points.map(([a, b]) => [r6(a), r6(b)]);
  const meanLat = points.reduce((s, p) => s + p[0], 0) / points.length;
  const cosLat = Math.cos((meanLat * Math.PI) / 180);

  let epsilon = 2;
  let kept = points;
  for (let attempt = 0; attempt < 24; attempt += 1) {
    const keep = douglasPeucker(points, epsilon, cosLat);
    kept = points.filter((_, i) => keep[i]);
    if (kept.length <= maxPoints) break;
    epsilon *= 1.6;
  }
  if (kept.length > maxPoints) {
    // Pathological input (e.g. pure noise): fall back to even decimation.
    const stride = Math.ceil(kept.length / maxPoints);
    kept = kept.filter((_, i) => i % stride === 0 || i === kept.length - 1);
  }
  return kept.map(([a, b]) => [r6(a), r6(b)]);
}

export function routeBbox(points: [number, number][]): [number, number, number, number] {
  let minLat = Infinity;
  let minLon = Infinity;
  let maxLat = -Infinity;
  let maxLon = -Infinity;
  for (const [lat, lon] of points) {
    if (lat < minLat) minLat = lat;
    if (lat > maxLat) maxLat = lat;
    if (lon < minLon) minLon = lon;
    if (lon > maxLon) maxLon = lon;
  }
  const r6 = (v: number) => Math.round(v * 1e6) / 1e6;
  return [r6(minLat), r6(minLon), r6(maxLat), r6(maxLon)];
}
