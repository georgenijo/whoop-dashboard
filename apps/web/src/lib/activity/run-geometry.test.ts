import { describe, expect, it } from "vitest";
import {
  beadsFor,
  cumulative,
  decimate,
  fastestSplit,
  fitRoute,
  heartRateAt,
  makeProfile,
  makeSplits,
  pointAtFraction,
  projectPoint,
  routePoints,
  segmentsFor,
  splitEdges,
  splitsFromLaps,
  splitsFromSeries,
  xPositions,
  zoneOf,
  type RoutePoint,
} from "./run-geometry";

const MILE = 1609.344;
const lap = (index: number, distance_m: number | null, duration_sec: number | null) =>
  ({ index, start_sec: 0, duration_sec, distance_m, avg_hr: null, max_hr: null, avg_speed_mps: null }) as never;

describe("zoneOf", () => {
  it("uses percent-of-max floors at 60, 70, 80 and 90", () => {
    const max = 200;
    expect(zoneOf(100, max)).toBe(1);
    expect(zoneOf(119, max)).toBe(1);
    expect(zoneOf(120, max)).toBe(2);
    expect(zoneOf(140, max)).toBe(3);
    expect(zoneOf(160, max)).toBe(4);
    expect(zoneOf(180, max)).toBe(5);
    expect(zoneOf(199, max)).toBe(5);
  });

  it("is zone 1 without a usable max or reading", () => {
    expect(zoneOf(150, 0)).toBe(1);
    expect(zoneOf(Number.NaN, 190)).toBe(1);
  });
});

describe("splits", () => {
  it("takes full-unit laps and drops a short tail", () => {
    const splits = splitsFromLaps([lap(1, MILE, 600), lap(2, MILE * 1.01, 610), lap(3, 400, 150)], MILE);
    expect(splits?.map((s) => s.index)).toEqual([1, 2]);
    expect(splits?.[0].seconds).toBeCloseTo(600, 5);
    // A lap 1% long is scaled back to a whole unit.
    expect(splits?.[1].seconds).toBeCloseTo(610 / 1.01, 3);
  });

  it("rejects laps that are not unit-long", () => {
    expect(splitsFromLaps([lap(1, 1000, 300), lap(2, 1000, 300)], MILE)).toBeNull();
    expect(splitsFromLaps([lap(1, MILE, 600), lap(2, MILE * 2, 1200)], MILE)).toBeNull();
    expect(splitsFromLaps([], MILE)).toBeNull();
  });

  it("falls back to the distance series by interpolating the mile marks", () => {
    // 10 m/s, sampled every 10 s: one mile takes 160.9 s.
    const dist = Array.from({ length: 50 }, (_, i) => i * 100);
    const splits = splitsFromSeries(dist, 10, MILE);
    expect(splits).toHaveLength(3);
    for (const s of splits) expect(s.seconds).toBeCloseTo(MILE / 10, 3);
    expect(splitsFromSeries(dist, 0, MILE)).toEqual([]);
  });

  it("prefers laps, then the series, then nothing", () => {
    const laps = [lap(1, MILE, 600)];
    expect(makeSplits(laps, undefined, MILE)).toHaveLength(1);
    const series = { step_sec: 10, dist: Array.from({ length: 30 }, (_, i) => i * 100) } as never;
    expect(makeSplits([lap(1, 500, 100)], series, MILE).length).toBeGreaterThan(0);
    expect(makeSplits(undefined, undefined, MILE)).toEqual([]);
  });

  it("finds the fastest split and the ruler edges", () => {
    expect(fastestSplit([])).toBeNull();
    expect(fastestSplit([{ index: 1, seconds: 700 }, { index: 2, seconds: 650 }, { index: 3, seconds: 680 }])?.index).toBe(2);
    expect(splitEdges(2, 3 * MILE, MILE)).toEqual([1 / 3, 2 / 3]);
    expect(splitEdges(2, null, MILE)).toEqual([]);
    expect(splitEdges(0, 5000, MILE)).toEqual([]);
  });
});

// A straight line due north, about 111 m per 0.001 degrees.
const line = (n: number): RoutePoint[] => Array.from({ length: n }, (_, i) => ({ lat: 40 + i * 0.001, lon: -75 }));

describe("route", () => {
  it("drops pairs that are not finite or in range", () => {
    expect(routePoints([[40, -75], [Number.NaN, 1], [91, 0], [10, 181], [1]])).toEqual([{ lat: 40, lon: -75 }]);
  });

  it("decimates evenly and keeps the ends", () => {
    const points = Array.from({ length: 101 }, (_, i) => i);
    const out = decimate(points, 11);
    expect(out).toHaveLength(11);
    expect(out[0]).toBe(0);
    expect(out[10]).toBe(100);
    expect(decimate([1, 2, 3], 10)).toEqual([1, 2, 3]);
  });

  it("measures the way along and finds a point at a fraction", () => {
    const points = line(11);
    const along = cumulative(points);
    expect(along[0]).toBe(0);
    expect(along[10]).toBeCloseTo(1112, -1);
    const mid = pointAtFraction(0.5, points, along)!;
    expect(mid.lat).toBeCloseTo(40.005, 5);
    expect(pointAtFraction(2, points, along)).toEqual(points[10]);
    expect(pointAtFraction(0.5, [], [])).toBeNull();
  });

  it("places one bead per whole unit", () => {
    const points = line(51); // about 5.56 km
    const total = cumulative(points)[50];
    const beads = beadsFor(points, total, 1000);
    expect(beads.map((b) => b.index)).toEqual([1, 2, 3, 4, 5]);
    expect(beads[0].point.lat).toBeCloseTo(40 + 1000 / 111_195, 3);
    expect(beadsFor(points, 0, 1000)).toEqual([]);
  });

  it("cuts the route where the zone changes, sharing the boundary point", () => {
    const points = line(11);
    const segments = segmentsFor(points, (f) => (f < 0.5 ? 2 : 4));
    expect(segments.map((s) => s.zone)).toEqual([2, 4]);
    expect(segments[0].points[segments[0].points.length - 1]).toEqual(segments[1].points[0]);
    expect(segments.reduce((n, s) => n + s.points.length, 0)).toBe(points.length + 1);
    expect(segmentsFor([points[0]], () => 1)).toEqual([]);
  });
});

describe("profile", () => {
  it("lays samples along the distance and by index without one", () => {
    expect(xPositions(3, [0, 50, 100])).toEqual([0, 0.5, 1]);
    expect(xPositions(3, null)).toEqual([0, 0.5, 1]);
    // A distance that never advances falls back to the index.
    expect(xPositions(3, [0, 0, 0])).toEqual([0, 0.5, 1]);
    expect(xPositions(1, null)).toEqual([0]);
  });

  it("builds from Garmin streams, else from the Whoop series, else empty", () => {
    const hr = Array.from({ length: 60 }, (_, i) => 120 + (i % 10));
    const garmin = makeProfile({ step_sec: 5, hr, alt: hr.map((v) => v / 2), dist: hr.map((_, i) => i * 10) } as never, null);
    expect(garmin.heartRate.length).toBeGreaterThan(10);
    expect(garmin.altitude.length).toBeGreaterThan(10);
    expect(garmin.heartRate[0].x).toBe(0);
    expect(garmin.heartRate[garmin.heartRate.length - 1].x).toBe(1);

    const whoop = makeProfile(undefined, { bpm: hr } as never);
    expect(whoop.heartRate.length).toBeGreaterThan(10);
    expect(whoop.altitude).toEqual([]);

    expect(makeProfile(undefined, null)).toEqual({ heartRate: [], altitude: [] });
  });

  it("reads the nearest smoothed heart rate", () => {
    const profile = {
      heartRate: [{ x: 0, value: 100 }, { x: 0.5, value: 150 }, { x: 1, value: 170 }],
      altitude: [],
    };
    expect(heartRateAt(profile, 0.6)).toBe(150);
    expect(heartRateAt(profile, 0.9)).toBe(170);
    expect(heartRateAt({ heartRate: [], altitude: [] }, 0.5)).toBeNull();
  });
});

describe("fit and project", () => {
  const insets = { top: 100, leading: 20, bottom: 20, trailing: 20 };

  it("keeps every point inside the insets", () => {
    const points: RoutePoint[] = [
      { lat: 40.0, lon: -75.0 },
      { lat: 40.01, lon: -75.0 },
      { lat: 40.01, lon: -74.99 },
      { lat: 40.0, lon: -74.99 },
    ];
    const fit = fitRoute(points, 400, 500, insets)!;
    for (const p of points) {
      const { x, y } = projectPoint(fit, p);
      expect(x).toBeGreaterThanOrEqual(insets.leading - 0.5);
      expect(x).toBeLessThanOrEqual(400 - insets.trailing + 0.5);
      expect(y).toBeGreaterThanOrEqual(insets.top - 0.5);
      expect(y).toBeLessThanOrEqual(500 - insets.bottom + 0.5);
    }
  });

  it("keeps the route's shape: north is up and longitude is scaled by cos(lat)", () => {
    const south = { lat: 60, lon: 10 };
    const north = { lat: 60.01, lon: 10 };
    const east = { lat: 60, lon: 10.01 };
    const fit = fitRoute([south, north, east], 400, 400, { top: 0, leading: 0, bottom: 0, trailing: 0 })!;
    const s = projectPoint(fit, south);
    expect(projectPoint(fit, north).y).toBeLessThan(s.y);
    expect(projectPoint(fit, east).x - s.x).toBeCloseTo((s.y - projectPoint(fit, north).y) * Math.cos((60 * Math.PI) / 180), 0);
  });

  it("has no fit without points or room", () => {
    expect(fitRoute([], 400, 400, insets)).toBeNull();
    expect(fitRoute(line(3), 0, 400, insets)).toBeNull();
  });
});
