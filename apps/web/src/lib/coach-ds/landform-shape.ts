/**
 * The data shaping behind `Landform`: smoothing a series into a trend and
 * scaling it onto a pane. A port of `LandformShape.swift`
 * (apps/ios/Sources/Shared/LandformShape.swift), kept identical in its math so
 * the web and iOS draw the same ridge from the same readings. Pure, so it is
 * tested without a view (see landform-shape.test.ts, which pins it against
 * values computed from the Swift algorithm).
 *
 * The series is one value per *unit* (a day, or a week), indexed from the
 * oldest unit of the window (0) to the newest (`days - 1`), so a missing
 * reading leaves a gap in x that the trend bridges instead of squeezing the
 * days together.
 *
 * A landform is a trend, never a chart of the raw readings: the readings go
 * through a Gaussian (reflected at both ends), the last few knots are pulled
 * toward the latest reading so the "now" dot sits on the true value, and a
 * Catmull-Rom curve runs through the knots.
 */

export type Point = { x: number; y: number };

/** One reading on one unit of the window. 0 is the oldest, `days - 1` the newest. */
export type Sample = { day: number; value: number };

/** Where the shape sits inside its frame. */
export type Layout = {
  /** Frame the shape is drawn in. The ridge bleeds off its leading, trailing and bottom edges. */
  width: number;
  height: number;
  /** X of the oldest unit. Negative, so the ridge bleeds off the leading edge. */
  startX: number;
  /** X of the newest unit: the "now" dot, a hair inside the trailing text edge. */
  nowX: number;
  /** Thickness of ground at the top of the scale (the highest point of the trend). */
  band: number;
  /** Thickness of ground at the bottom of the scale, so a low day is still a landform, never a line. */
  floor: number;
};

/** A smoothed segment between two knots, as a cubic Bézier. */
export type Segment = { control1: Point; control2: Point; end: Point };

export type LandformShape = {
  layout: Layout;
  /** The knots of the trend in drawing space, oldest first. */
  points: Point[];
  /** Cubic segments from `points[i]` to `points[i + 1]`. */
  segments: Segment[];
  /** Y of the dotted average, when there is one. */
  averageY: number | null;
};

/** Fewer readings than this don't make a landform worth drawing. */
export const MINIMUM_SAMPLES = 3;
/** Knots are never closer than this (px), so a long window doesn't plot a comb. */
export const MINIMUM_KNOT_SPACING = 9;

/** Gaussian sigma, in units of the series, per kind of window. */
export const Sigma = {
  /** 30 days of recovery on Today. */
  month: 1.9,
  /** 30 days of a metric on its history page. */
  metricMonth: 0.8,
  /** 90 days. */
  quarter: 2.0,
  /** A year of days on the web's metric history: about a week, so the trend reads as seasons, not days. */
  year: 5.0,
  /** A weekly series (Year). */
  weekly: 1.3,
  /** Through every reading, as a short window should read (too narrow for a neighbour to count). */
  exact: 0.05,
} as const;

/** How far the latest reading pulls the knots nearest to it, newest first. */
export const LATEST_PULL: readonly number[] = [1, 0.62, 0.32, 0.12];
/** The scale reaches this fraction of the range below the lowest and above the highest value. */
export const SCALE_PADDING_BELOW = 0.12;
export const SCALE_PADDING_ABOVE = 0.06;

export type MakeOptions = {
  /** Gaussian width in units of the series (`Sigma`). Defaults to `Sigma.month`. */
  sigma?: number;
  /**
   * The newest unit is still in progress (this week so far). It is held out of
   * the trend and added as the last knot, so the ridge ramps to it over one
   * unit's width instead of being smoothed with the finished ones.
   */
  partialLast?: boolean;
};

/**
 * @param samples readings by unit; unsorted and duplicated units are tolerated
 *   (the last duplicate wins).
 * @param days length of the window (30 for a month).
 * @param average the value of the dotted line, drawn at its height on the same scale.
 * @returns null when there are too few readings to draw.
 */
export function makeLandformShape(
  samples: readonly Sample[],
  days: number,
  average: number | null,
  layout: Layout,
  options: MakeOptions = {},
): LandformShape | null {
  const sigma = options.sigma ?? Sigma.month;
  const byDay = new Map<number, Sample>();
  for (const s of samples) {
    if (Number.isFinite(s.value) && Number.isInteger(s.day) && s.day >= 0 && s.day < Math.max(days, 1)) {
      byDay.set(s.day, s);
    }
  }
  const clean = [...byDay.values()].sort((a, b) => a.day - b.day);
  if (clean.length < MINIMUM_SAMPLES || days <= 1) return null;
  const first = clean[0];
  const last = clean[clean.length - 1];

  const step = (layout.nowX - layout.startX) / (days - 1);
  const stride = Math.max(1, Math.ceil(MINIMUM_KNOT_SPACING / Math.max(step, 0.001)));
  // A unit still in progress is held out of the trend and added back as the last knot.
  const ramps = Boolean(options.partialLast) && clean.length > MINIMUM_SAMPLES;
  const fitted = ramps ? clean.slice(0, -1) : clean;
  const fitLast = fitted[fitted.length - 1];
  const knotDays = knots(first.day, fitLast.day, stride);
  const trend = knotDays.map((d) => smoothed(fitted, d, first.day, fitLast.day, sigma));

  // Land on the latest reading: the newest knots move by the same gap, fading
  // out over the next few units. (Not when the newest unit is held out: the
  // finished ones are trend like the rest, and the ridge ramps to the unfinished one.)
  if (!ramps) {
    const gap = fitLast.value - smoothed(fitted, fitLast.day, first.day, fitLast.day, sigma);
    knotDays.forEach((day, i) => {
      const back = fitLast.day - day;
      if (back < LATEST_PULL.length) trend[i] += gap * LATEST_PULL[back];
    });
  } else {
    knotDays.push(last.day);
    trend.push(last.value);
  }

  const scale = makeScale(average === null ? trend : [...trend, average], layout);
  const points = knotDays.map((d, i) => ({ x: layout.startX + d * step, y: scale(trend[i]) }));
  return {
    layout,
    points,
    segments: catmullRomSegments(points),
    averageY: average === null ? null : scale(average),
  };
}

/** The newest reading: where the dot goes. */
export function nowPoint(shape: LandformShape): Point {
  return shape.points[shape.points.length - 1];
}

/** Knot days from the oldest to the newest, at least `stride` apart; the oldest knot is the first day itself. */
export function knots(first: number, last: number, stride: number): number[] {
  const days = [last];
  let day = last - stride;
  while (day > first) {
    days.push(day);
    day -= stride;
  }
  if (last > first) {
    // Don't leave a sliver between the last stride knot and the oldest.
    if (days.length > 1 && days[days.length - 1] - first < stride) days.pop();
    days.push(first);
  }
  return days.reverse();
}

/**
 * Gaussian-weighted mean of the readings around `x`, reflected at both ends of
 * the data so the trend doesn't droop or flare there.
 */
export function smoothed(
  samples: readonly Sample[],
  x: number,
  first: number,
  last: number,
  sigma: number,
): number {
  const reach = sigma * 4.5;
  let weights = 0;
  let total = 0;
  const add = (position: number, value: number) => {
    const d = position - x;
    if (Math.abs(d) > reach) return;
    const w = Math.exp(-(d * d) / (2 * sigma * sigma));
    weights += w;
    total += w * value;
  };
  for (const s of samples) {
    add(s.day, s.value);
    add(2 * first - s.day, s.value);
    add(2 * last - s.day, s.value);
  }
  if (weights > 1e-12) return total / weights;
  // A gap wider than the kernel: fall back to the nearest reading.
  let nearest: Sample | null = null;
  for (const s of samples) {
    if (nearest === null || Math.abs(s.day - x) < Math.abs(nearest.day - x)) nearest = s;
  }
  return nearest?.value ?? 0;
}

/**
 * Maps values to y. The scale runs from 12% of the range below the lowest
 * value to 6% above the highest, onto the layout's floor and band: relative to
 * the window, not zero-based, because a landform shows the shape of a month.
 */
function makeScale(values: readonly number[], layout: Layout): (value: number) => number {
  const lo = Math.min(...values);
  const hi = Math.max(...values);
  const range = hi - lo;
  const low = lo - range * SCALE_PADDING_BELOW;
  const high = hi + range * SCALE_PADDING_ABOVE;
  return (value) => {
    const thickness =
      high - low < 1e-9
        ? (layout.floor + layout.band) / 2
        : layout.floor + ((value - low) / (high - low)) * (layout.band - layout.floor);
    return layout.height - thickness;
  };
}

/**
 * Catmull-Rom through the knots as cubic Béziers. The curve is smooth through
 * every knot; beyond the newest knot it is flat (the ridge runs level to the
 * edge), so the dot rests on a shoulder, not a corner.
 */
export function catmullRomSegments(points: readonly Point[]): Segment[] {
  const n = points.length;
  if (n < 2) return [];
  const segments: Segment[] = [];
  for (let i = 0; i < n - 1; i++) {
    const p1 = points[i];
    const p2 = points[i + 1];
    const p0 = i > 0 ? points[i - 1] : p1;
    const p3 = i + 2 < n ? points[i + 2] : { x: p2.x + (p2.x - p1.x), y: p2.y };
    segments.push({
      control1: { x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6 },
      control2: { x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6 },
      end: p2,
    });
  }
  return segments;
}

const fmt = (n: number) => String(Math.round(n * 100) / 100);

function curves(shape: LandformShape): string {
  return shape.segments
    .map(
      (s) =>
        `C${fmt(s.control1.x)} ${fmt(s.control1.y)} ${fmt(s.control2.x)} ${fmt(s.control2.y)} ${fmt(s.end.x)} ${fmt(s.end.y)}`,
    )
    .join("");
}

/** The ridge alone as an open SVG path: the area's top edge, flat to the trailing edge of the frame. */
export function ridgePath(shape: LandformShape): string {
  const first = shape.points[0];
  const now = nowPoint(shape);
  const tail = Math.max(shape.layout.width, now.x);
  return `M${fmt(Math.min(first.x, 0))} ${fmt(first.y)}L${fmt(first.x)} ${fmt(first.y)}${curves(shape)}L${fmt(tail)} ${fmt(now.y)}`;
}

/**
 * The filled area as an SVG path: the ridge, flat to the trailing edge of the
 * frame at the newest reading, then down and back along the bottom.
 */
export function areaPath(shape: LandformShape): string {
  const first = shape.points[0];
  const now = nowPoint(shape);
  const bottom = shape.layout.height;
  const tail = Math.max(shape.layout.width, now.x);
  const left = Math.min(first.x, 0);
  return (
    `M${fmt(left)} ${fmt(bottom)}L${fmt(left)} ${fmt(first.y)}L${fmt(first.x)} ${fmt(first.y)}${curves(shape)}` +
    `L${fmt(tail)} ${fmt(now.y)}L${fmt(tail)} ${fmt(bottom)}Z`
  );
}

// MARK: Reading the ridge

/** Y of the ridge at `x`: the curve between the knots, level beyond them. */
export function ridgeY(shape: LandformShape, x: number): number {
  const { points, segments } = shape;
  const first = points[0];
  if (!first) return shape.layout.height;
  const now = nowPoint(shape);
  if (x <= first.x) return first.y;
  if (x >= now.x) return now.y;
  const i = segments.findIndex((s) => x <= s.end.x);
  if (i < 0) return now.y;
  const start = points[i];
  const s = segments[i];
  let lo = 0;
  let hi = 1;
  for (let k = 0; k < 24; k++) {
    const mid = (lo + hi) / 2;
    if (bezier(start.x, s.control1.x, s.control2.x, s.end.x, mid) < x) lo = mid;
    else hi = mid;
  }
  const t = (lo + hi) / 2;
  return bezier(start.y, s.control1.y, s.control2.y, s.end.y, t);
}

function bezier(a: number, b: number, c: number, d: number, t: number): number {
  const u = 1 - t;
  return u * u * u * a + 3 * u * u * t * b + 3 * u * t * t * c + t * t * t * d;
}

/** X of unit `unit` of a window of `days` units: the oldest at `startX`, the newest at `nowX`. */
export function xOfUnit(unit: number, days: number, layout: Layout): number {
  const step = (layout.nowX - layout.startX) / Math.max(days - 1, 1);
  return layout.startX + unit * step;
}

/** A point on the ridge `unit` units from the oldest, where a dot goes when it marks something other than now. */
export function ridgePoint(shape: LandformShape, unit: number, days: number): Point {
  const x = xOfUnit(unit, days, shape.layout);
  return { x, y: ridgeY(shape, x) };
}

/** The unit whose point is nearest `x`. */
export function unitAtX(x: number, days: number, layout: Layout): number {
  if (days <= 1) return 0;
  const step = (layout.nowX - layout.startX) / (days - 1);
  if (!(step > 0) || !Number.isFinite(x)) return 0;
  const raw = Math.round((x - layout.startX) / step);
  return Math.min(Math.max(raw, 0), days - 1);
}

// MARK: Labels

/** How a label sits against the ridge. */
export type Overlap = "clear" | "onFill" | "straddling";

/**
 * How a label of `width` x `height`, with its top at `top` and its leading
 * edge at `x`, sits against the ridge: over the canvas (the ridge is below it),
 * over the fill, or both.
 */
export function overlap(shape: LandformShape, x: number, top: number, width: number, height: number): Overlap {
  let above = false;
  let below = false;
  const steps = Math.max(2, Math.ceil(width / 3));
  for (let i = 0; i <= steps; i++) {
    const ridge = ridgeY(shape, x + (width * i) / steps);
    if (ridge > top + height) above = true; // canvas under the label's foot
    else if (ridge <= top) below = true; // fill up to the label's head
    else return "straddling";
    if (above && below) return "straddling";
  }
  return above ? "clear" : "onFill";
}

export type LabelPlacement = { x: number; overlap: Overlap };

/**
 * The label starts on the leading text edge. When the ridge runs through it,
 * it moves to the nearest span between the text edges that is entirely clear
 * of the fill (or entirely on it); when there is none it stays put and is
 * drawn in two colors, split along the ridge.
 */
export function averageLabelPlacement(
  shape: LandformShape,
  width: number,
  top: number,
  height: number,
  leading: number,
  trailing: number,
): LabelPlacement {
  const home = overlap(shape, leading, top, width, height);
  if (home !== "straddling") return { x: leading, overlap: home };
  let offset = 4;
  const room = Math.max(0, trailing - width - leading);
  while (offset <= room) {
    const o = overlap(shape, leading + offset, top, width, height);
    if (o !== "straddling") return { x: leading + offset, overlap: o };
    offset += 4;
  }
  return { x: leading, overlap: "straddling" };
}

// MARK: A range

/**
 * Where one ridge of a range stands in a frame of `height`. Depth 0 is the
 * ridge in front, 1 the one behind it, 2 the farthest. Each stands higher than
 * the one before it, so the ridges read as one behind another; they overlap
 * because each is on its own scale. The front keeps at least 58px of ground so
 * the start and end labels always sit on its fill.
 */
export function rangeBands(height: number, depth: number): { band: number; floor: number } {
  if (depth <= 0) return { band: Math.round(height * 0.58), floor: Math.max(58, Math.round(height * 0.21)) };
  if (depth === 1) return { band: Math.round(height * 0.76), floor: Math.round(height * 0.4) };
  return { band: Math.round(height * 0.88), floor: Math.round(height * 0.56) };
}

export type Box = { x: number; top: number; width: number; height: number };

const boxesMeet = (a: Box, b: Box, pad: number) =>
  a.x < b.x + b.width + pad && b.x < a.x + a.width + pad && a.top < b.top + b.height + pad && b.top < a.top + a.height + pad;

/** How far a ridge must stand above the ridges in front of it for its name to be set there. */
const NAME_CLEARANCE = 12;
/** The gap between a name's foot and the ridge it names. */
const NAME_GAP = 6;

/**
 * Where a back ridge's name goes: just above the ridge, between the text edges,
 * at the span where the ridge stands clearest of the ridges in front of it (so
 * the name sits on the ridge it names). Null when the ridge is hidden, has no
 * room above it, or every span runs into a label already placed.
 */
export function ridgeNamePlacement(
  shape: LandformShape,
  nearer: readonly LandformShape[],
  width: number,
  height: number,
  leading: number,
  trailing: number,
  taken: readonly Box[] = [],
): Box | null {
  let best: { box: Box; clear: number } | null = null;
  const steps = Math.max(2, Math.ceil(width / 6));
  for (let x = leading; x <= trailing - width; x += 6) {
    let crest = Infinity;
    let clear = Infinity;
    for (let i = 0; i <= steps; i++) {
      const px = x + (width * i) / steps;
      const y = ridgeY(shape, px);
      crest = Math.min(crest, y);
      for (const n of nearer) clear = Math.min(clear, ridgeY(n, px) - y);
    }
    const box: Box = { x, top: crest - NAME_GAP - height, width, height };
    if (box.top < 2 || clear < NAME_CLEARANCE) continue;
    if (taken.some((t) => boxesMeet(box, t, 8))) continue;
    if (best === null || clear > best.clear) best = { box, clear };
  }
  return best?.box ?? null;
}
