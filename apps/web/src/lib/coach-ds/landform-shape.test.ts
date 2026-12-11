import { describe, expect, it } from "vitest";
import {
  Sigma,
  areaPath,
  averageLabelPlacement,
  catmullRomSegments,
  knots,
  makeLandformShape,
  nowPoint,
  overlap,
  rangeBands,
  ridgeNamePlacement,
  ridgePath,
  ridgePoint,
  ridgeY,
  smoothed,
  unitAtX,
  xOfUnit,
  type Layout,
  type Sample,
} from "./landform-shape";

// The EXPECTED numbers below come from fixtures/landform_reference.py, a
// line-by-line transcription of LandformShape.swift. Regenerate them there if
// a fixture changes; never from this module.

const LAYOUT: Layout = { width: 1000, height: 300, startX: -24, nowX: 900, band: 218, floor: 70 };

const toSamples = (rows: [number, number][]): Sample[] => rows.map(([day, value]) => ({ day, value }));

const MONTH = toSamples([
  [0, 62], [1, 48], [2, 71], [3, 55], [5, 83], [6, 39], [7, 66], [8, 90], [9, 44],
  [10, 58], [13, 77], [14, 31], [15, 69], [16, 52], [17, 88], [18, 47], [19, 63],
  [21, 74], [22, 36], [23, 59], [24, 81], [25, 45], [26, 67], [27, 92], [28, 54], [29, 41],
]);
const WEEKS = toSamples([
  [0, 12.4], [1, 18.1], [2, 9.6], [3, 22.3], [4, 25.0], [5, 14.2],
  [6, 19.8], [7, 27.5], [8, 31.2], [9, 24.4], [10, 29.9], [11, 6.3],
]);
const WEEK = toSamples([[0, 40], [1, 55], [2, 38], [3, 61], [4, 72], [5, 49], [6, 66]]);

const MONTH_TREND = [
  58.926555, 59.240697, 60.170405, 61.555565, 62.864426, 63.580833, 63.870095, 63.941261, 63.509044, 62.397001,
  61.040142, 60.062528, 59.390199, 58.773271, 58.784698, 59.80737, 61.346929, 62.459465, 62.597069, 61.867003,
  60.647363, 59.531661, 59.290844, 60.216033, 61.859584, 63.304881, 61.374325, 56.254212, 48.688268, 41.0,
];

function expectPoints(actual: { x: number; y: number }[], expected: [number, number][]) {
  expect(actual).toHaveLength(expected.length);
  expected.forEach(([x, y], i) => {
    expect(actual[i].x).toBeCloseTo(x, 4);
    expect(actual[i].y).toBeCloseTo(y, 4);
  });
}

describe("makeLandformShape against the Swift algorithm", () => {
  it("a 30-day recovery month with gaps, sigma 1.9: knots, ridge and average line", () => {
    const shape = makeLandformShape(MONTH, 30, 58.2, LAYOUT, { sigma: Sigma.month });
    expect(shape).not.toBeNull();
    if (!shape) return;
    // 924 px over 29 steps is 31.86 px a day: every day is a knot.
    expect(shape.points).toHaveLength(30);
    expectPoints(shape.points.slice(0, 4), [
      [-24, 116.941668],
      [7.862069, 115.224197],
      [39.724138, 110.141327],
      [71.586207, 102.568428],
    ]);
    // The latest reading pulls the newest knots (weights 1, 0.62, 0.32, 0.12) onto 41.
    expectPoints(shape.points.slice(-4), [
      [804.413793, 103.559298],
      [836.275862, 131.551814],
      [868.137931, 172.916101],
      [900, 214.949153],
    ]);
    expect(nowPoint(shape).x).toBeCloseTo(900, 6);
    expect(nowPoint(shape).y).toBeCloseTo(214.949153, 4);
    expect(shape.averageY).toBeCloseTo(120.913864, 4);
    for (const [x, y] of [
      [-100, 116.941668],
      [0, 115.876169],
      [137.5, 91.315048],
      [450, 112.986766],
      [612.3, 107.343484],
      [899, 214.24847],
      [950, 214.949153],
    ]) {
      expect(ridgeY(shape, x)).toBeCloseTo(y, 3);
    }
  });

  it("the smoothed trend of the month matches the reference before it is scaled", () => {
    const fitted = MONTH;
    const trend = Array.from({ length: 30 }, (_, d) => smoothed(fitted, d, 0, 29, 1.9));
    // Before the latest-pull: day 22 sits exactly on the reference trend.
    expect(trend[22]).toBeCloseTo(59.290844, 4);
    expect(trend[6]).toBeCloseTo(63.870095, 4);
  });

  it("pulls the last four knots onto the latest reading with weights 1, 0.62, 0.32, 0.12", () => {
    const shape = makeLandformShape(MONTH, 30, 58.2, LAYOUT, { sigma: Sigma.month });
    if (!shape) throw new Error("no shape");
    // Trend values recovered from y: y = height - (floor + (v - low)/(high - low) * (band - floor)).
    const values = MONTH_TREND;
    const lo = Math.min(...values, 58.2);
    const hi = Math.max(...values, 58.2);
    const low = lo - (hi - lo) * 0.12;
    const high = hi + (hi - lo) * 0.06;
    const valueAt = (y: number) => low + ((LAYOUT.height - y - LAYOUT.floor) / (LAYOUT.band - LAYOUT.floor)) * (high - low);
    shape.points.forEach((p, i) => expect(valueAt(p.y)).toBeCloseTo(values[i], 4));
    // The dot is the true reading.
    expect(valueAt(nowPoint(shape).y)).toBeCloseTo(41, 4);
  });

  it("a 30-day metric history at sigma 0.8 keeps the day-to-day comb the wider kernel removes", () => {
    const shape = makeLandformShape(MONTH, 30, null, LAYOUT, { sigma: Sigma.metricMonth });
    if (!shape) throw new Error("no shape");
    expect(shape.averageY).toBeNull();
    expectPoints([shape.points[0], shape.points[4], shape.points[8], shape.points[27], shape.points[29]], [
      [-24, 148.258919],
      [103.448276, 109.949557],
      [230.896552, 92.550079],
      [836.275862, 89.525424],
      [900, 214.949153],
    ]);
    expect(ridgeY(shape, 100)).toBeCloseTo(112.190518, 3);
    expect(ridgeY(shape, 500)).toBeCloseTo(112.796231, 3);
    expect(ridgeY(shape, 880)).toBeCloseTo(189.489861, 3);
  });

  it("a weekly series with the newest week in progress ramps to it (partialLast)", () => {
    const layout = { ...LAYOUT, width: 800, nowX: 700 };
    const shape = makeLandformShape(WEEKS, 12, 20.5, layout, { sigma: Sigma.weekly, partialLast: true });
    if (!shape) throw new Error("no shape");
    expect(shape.points).toHaveLength(12);
    expectPoints([shape.points[0], shape.points[5], shape.points[10], shape.points[11]], [
      [-24, 168.418041],
      [305.090909, 134.404071],
      [634.181818, 89.525424],
      [700, 214.949153],
    ]);
    expect(shape.averageY).toBeCloseTo(133.027923, 4);
    expect(ridgeY(shape, 0)).toBeCloseTo(168.055468, 3);
    expect(ridgeY(shape, 200)).toBeCloseTo(140.86362, 3);
    expect(ridgeY(shape, 640)).toBeCloseTo(96.437029, 3);
  });

  it("exact sigma draws the ridge through every reading of a short window", () => {
    const layout = { ...LAYOUT, width: 400, nowX: 380 };
    const shape = makeLandformShape(WEEK, 7, 54.4, layout, { sigma: Sigma.exact });
    if (!shape) throw new Error("no shape");
    expectPoints(shape.points, [
      [-24, 207.571286],
      [43.333333, 152.237288],
      [110.666667, 214.949153],
      [178, 130.103689],
      [245.333333, 89.525424],
      [312.666667, 174.370887],
      [380, 111.659023],
    ]);
    expect(shape.averageY).toBeCloseTo(154.450648, 4);
    expect(ridgeY(shape, -24)).toBeCloseTo(207.571286, 4);
    expect(ridgeY(shape, 40)).toBeCloseTo(152.390166, 3);
    expect(ridgeY(shape, 150)).toBeCloseTo(169.697919, 3);
  });
});

describe("makeLandformShape rules", () => {
  it("draws nothing under three readings, or a one-unit window", () => {
    expect(makeLandformShape(WEEK.slice(0, 2), 7, null, LAYOUT)).toBeNull();
    expect(makeLandformShape(WEEK, 1, null, LAYOUT)).toBeNull();
  });

  it("drops non-finite readings and readings outside the window, and lets the last duplicate win", () => {
    const messy: Sample[] = [
      { day: -1, value: 90 },
      { day: 30, value: 90 },
      { day: 2, value: Number.NaN },
      ...WEEK,
      { day: 3, value: 99 },
    ];
    const clean = makeLandformShape(messy, 7, null, LAYOUT, { sigma: Sigma.exact });
    const expected = makeLandformShape(
      WEEK.map((s) => (s.day === 3 ? { day: 3, value: 99 } : s)),
      7,
      null,
      LAYOUT,
      { sigma: Sigma.exact },
    );
    expect(clean?.points).toEqual(expected?.points);
  });

  it("keeps knots at least 9 px apart on a long window", () => {
    // 90 days across 270 px is 3 px a day: knots every 3 days.
    const rows: Sample[] = Array.from({ length: 90 }, (_, d) => ({ day: d, value: 50 + 10 * Math.sin(d / 5) }));
    const shape = makeLandformShape(rows, 90, null, { ...LAYOUT, width: 300, startX: -24, nowX: 246 }, { sigma: Sigma.quarter });
    if (!shape) throw new Error("no shape");
    for (let i = 1; i < shape.points.length - 1; i++) {
      expect(shape.points[i].x - shape.points[i - 1].x).toBeGreaterThanOrEqual(9 - 1e-9);
    }
    expect(shape.points[0].x).toBe(-24);
    expect(nowPoint(shape).x).toBeCloseTo(246, 6);
  });

  it("scales from 12% below the lowest knot to 6% above the highest", () => {
    const shape = makeLandformShape(WEEK, 7, null, LAYOUT, { sigma: Sigma.exact });
    if (!shape) throw new Error("no shape");
    const ys = shape.points.map((p) => p.y);
    const range = 72 - 38;
    const low = 38 - range * 0.12;
    const high = 72 + range * 0.06;
    const thickness = (v: number) => 70 + ((v - low) / (high - low)) * (218 - 70);
    expect(Math.max(...ys)).toBeCloseTo(300 - thickness(38), 6);
    expect(Math.min(...ys)).toBeCloseTo(300 - thickness(72), 6);
  });

  it("draws a flat series halfway between floor and band", () => {
    const flat = WEEK.map((s) => ({ day: s.day, value: 50 }));
    const shape = makeLandformShape(flat, 7, null, LAYOUT, { sigma: Sigma.exact });
    for (const p of shape?.points ?? []) expect(p.y).toBeCloseTo(300 - (70 + 218) / 2, 6);
  });
});

describe("knots", () => {
  it("spaces knots by the stride back from the newest and ends on the first day", () => {
    expect(knots(0, 29, 1)).toHaveLength(30);
    expect(knots(0, 29, 4)).toEqual([0, 5, 9, 13, 17, 21, 25, 29]);
  });

  it("does not leave a sliver before the oldest knot", () => {
    expect(knots(0, 10, 4)).toEqual([0, 6, 10]);
  });
});

describe("catmullRomSegments", () => {
  it("is empty for fewer than two knots and runs level past the newest knot", () => {
    expect(catmullRomSegments([{ x: 0, y: 1 }])).toEqual([]);
    const [seg] = catmullRomSegments([
      { x: 0, y: 10 },
      { x: 10, y: 20 },
    ]);
    // Reflected end: the last tangent runs to a phantom knot level with the newest one.
    expect(seg.control2.y).toBeCloseTo(20 - (20 - 10) / 6, 9);
    expect(seg.end).toEqual({ x: 10, y: 20 });
  });
});

describe("paths", () => {
  const shape = makeLandformShape(WEEK, 7, null, { ...LAYOUT, width: 400, nowX: 380 }, { sigma: Sigma.exact });
  it("closes the area down and along the bottom, flat to the trailing edge", () => {
    if (!shape) throw new Error("no shape");
    const d = areaPath(shape);
    expect(d.startsWith("M-24 300L-24 207.57L-24 207.57C")).toBe(true);
    expect(d.endsWith("L400 111.66L400 300Z")).toBe(true);
    expect(ridgePath(shape).endsWith("L400 111.66")).toBe(true);
  });
});

describe("reading the ridge", () => {
  const shape = makeLandformShape(MONTH, 30, 58.2, LAYOUT, { sigma: Sigma.month });
  it("places units on the x axis and snaps x to the nearest unit", () => {
    expect(xOfUnit(0, 30, LAYOUT)).toBe(-24);
    expect(xOfUnit(29, 30, LAYOUT)).toBeCloseTo(900, 9);
    expect(unitAtX(-500, 30, LAYOUT)).toBe(0);
    expect(unitAtX(5000, 30, LAYOUT)).toBe(29);
    expect(unitAtX(xOfUnit(12, 30, LAYOUT) + 5, 30, LAYOUT)).toBe(12);
    expect(unitAtX(Number.NaN, 30, LAYOUT)).toBe(0);
  });

  it("puts a ridge point on the curve at that unit", () => {
    if (!shape) throw new Error("no shape");
    const p = ridgePoint(shape, 22, 30);
    expect(p.x).toBeCloseTo(676.965517, 4);
    expect(p.y).toBeCloseTo(114.950039, 3);
  });

  it("tells whether a label sits over canvas, over the fill, or across the ridge", () => {
    if (!shape) throw new Error("no shape");
    // Above the whole ridge: canvas. Under it: fill.
    expect(overlap(shape, 40, 20, 80, 16)).toBe("clear");
    expect(overlap(shape, 40, 280, 80, 16)).toBe("onFill");
    // Across the ridge at x 40..120 (y about 90 to 111).
    expect(overlap(shape, 40, 95, 80, 16)).toBe("straddling");
  });

  it("moves the average label off the ridge, or leaves it straddling when no span is clear", () => {
    if (!shape) throw new Error("no shape");
    const clear = averageLabelPlacement(shape, 80, 20, 16, 32, 960);
    expect(clear).toEqual({ x: 32, overlap: "clear" });
    const moved = averageLabelPlacement(shape, 80, 105, 16, 32, 960);
    expect(moved.overlap).not.toBe("straddling");
    expect(moved.x).toBeGreaterThan(32);
    const stuck = averageLabelPlacement(shape, 80, 105, 16, 32, 100);
    expect(stuck).toEqual({ x: 32, overlap: "straddling" });
  });
});

describe("a range", () => {
  const frame = { width: 1000, height: 300, startX: -24, nowX: 900 };
  const at = (depth: number, samples: Sample[] = MONTH) =>
    makeLandformShape(samples, 30, null, { ...frame, ...rangeBands(300, depth) }, { sigma: Sigma.month });

  it("stands each ridge higher than the one in front of it, in any frame", () => {
    for (const height of [211, 274, 330]) {
      const [front, behind, farthest] = [0, 1, 2].map((depth) => rangeBands(height, depth));
      expect(front.floor).toBeLessThan(front.band);
      expect(behind.floor).toBeGreaterThan(front.floor);
      expect(behind.band).toBeGreaterThan(front.band);
      expect(farthest.floor).toBeGreaterThan(behind.floor);
      expect(farthest.band).toBeGreaterThan(behind.band);
      // Room above the farthest ridge for its name.
      expect(height - farthest.band).toBeGreaterThanOrEqual(24);
    }
  });

  it("keeps the front ridge thick enough for the start and end labels to sit on its fill", () => {
    expect(rangeBands(211, 0).floor).toBe(58);
    expect(rangeBands(330, 0).floor).toBeGreaterThanOrEqual(58);
  });

  it("names a ridge just above it, between the text edges, where it stands clear of the ridges in front", () => {
    const front = at(0);
    const behind = at(1);
    if (!front || !behind) throw new Error("no shape");
    const box = ridgeNamePlacement(behind, [front], 40, 16, 32, 960);
    if (!box) throw new Error("no placement");
    expect(box.x).toBeGreaterThanOrEqual(32);
    expect(box.x + box.width).toBeLessThanOrEqual(960);
    // The name's foot is 6px above the ridge's highest point under it.
    let crest = Infinity;
    for (let x = box.x; x <= box.x + box.width; x += 1) crest = Math.min(crest, ridgeY(behind, x));
    expect(box.top + box.height).toBeLessThanOrEqual(crest - 5);
    // And the ridge there stands above the front one.
    expect(ridgeY(behind, box.x + 20)).toBeLessThan(ridgeY(front, box.x + 20) - 11);
  });

  it("leaves a hidden ridge unnamed, and keeps a name clear of labels already placed", () => {
    const front = at(0);
    const behind = at(1);
    if (!front || !behind) throw new Error("no shape");
    // A ridge behind itself is nowhere clear of what is in front of it.
    expect(ridgeNamePlacement(front, [front], 40, 16, 32, 960)).toBeNull();
    const first = ridgeNamePlacement(behind, [front], 40, 16, 32, 960);
    if (!first) throw new Error("no placement");
    const second = ridgeNamePlacement(behind, [front], 40, 16, 32, 960, [first]);
    if (second) {
      const apart = second.x >= first.x + first.width + 8 || second.x + second.width + 8 <= first.x;
      const stacked = second.top >= first.top + first.height + 8 || second.top + second.height + 8 <= first.top;
      expect(apart || stacked).toBe(true);
    }
  });
});
