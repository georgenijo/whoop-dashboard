/**
 * Environment insights (flag `ENVIRONMENT_PAGE=1`) — joins cached Open-Meteo
 * weather, daylight and air quality for one location to the user's own
 * recovery, HRV, resting HR and sleep, by date.
 *
 * Pure computation over already-fetched rows. No I/O.
 *
 * Date pairing (all dates are local `YYYY-MM-DD`, shifted with UTC
 * arithmetic so DST never moves a day):
 *   - `recovery.date` and `sleep.date` are the WAKE day (issue #440): the
 *     night that produced recovery D ends on the morning of D.
 *   - "Overnight low" for D is Open-Meteo's daily minimum for calendar day D
 *     at the location. The daily low almost always falls in the early
 *     morning, i.e. during the night that ended on D. It is an
 *     approximation: a front arriving late on D can set the low that evening.
 *   - Daytime exposures — daylight hours, the day's high, PM2.5 — are taken
 *     from D-1, the day lived before that night's sleep and recovery D.
 *
 * Statistics are deliberately simple:
 *   - Pearson r over every day that has both values, with its sample size.
 *   - An approximate 95% interval for r (Fisher z) computed from an
 *     EFFECTIVE sample size: consecutive days are not independent (weather
 *     and HRV both carry over day to day), so n is shrunk by the lag-1
 *     autocorrelation of both series. If the interval spans zero the card
 *     says the pattern could easily be chance.
 *   - A plain comparison: the average outcome on the lowest third of days
 *     vs the highest third, by the environment value.
 *   - Fewer than MIN_PAIRED_DAYS matched days, or no spread in either
 *     series → no r.
 *   Dates are matched as calendar dates: Whoop days are in the user's zone
 *   and weather days in the location's. For a user living at the location
 *   (the intended case) they are the same calendar.
 *   Weather, daylight and fitness all move with the seasons, so a seasonal
 *   trend can show up here as a correlation without either causing the
 *   other. The page says so; correlation isn't causation.
 */
import type { EnvironmentDayRow } from "@/lib/db/environment";
import type { RecoveryRow } from "@/lib/db/recovery";
import type { SleepRow } from "@/lib/db/sleep";
import { shiftDate } from "@/lib/range";

export const ENVIRONMENT_WINDOWS = ["90", "180", "365", "all"] as const;
export type EnvironmentWindow = (typeof ENVIRONMENT_WINDOWS)[number];
export const DEFAULT_ENVIRONMENT_WINDOW: EnvironmentWindow = "365";

export const MIN_PAIRED_DAYS = 20;

export function parseEnvironmentWindow(raw: string | undefined): EnvironmentWindow {
  return (ENVIRONMENT_WINDOWS as readonly string[]).includes(raw ?? "")
    ? (raw as EnvironmentWindow)
    : DEFAULT_ENVIRONMENT_WINDOW;
}

/** First date of the window. `all` starts at the cache's backfill start. */
export function environmentWindowStart(
  window: EnvironmentWindow,
  today: string,
  backfillStart: string,
): string {
  if (window === "all") return backfillStart;
  const start = shiftDate(today, -(Number(window) - 1));
  return start < backfillStart ? backfillStart : start;
}

export const cToF = (c: number): number => (c * 9) / 5 + 32;

export type JoinedDay = {
  date: string;
  /** Same-day weather (calendar day `date` at the location). */
  low_f: number | null;
  high_f: number | null;
  precip_mm: number | null;
  daylight_h: number | null;
  pm25: number | null;
  us_aqi: number | null;
  /** Prior-day exposures paired with this morning's outcomes. */
  prev_high_f: number | null;
  prev_daylight_h: number | null;
  prev_pm25: number | null;
  /** Whoop outcomes for the night ending on `date`. */
  recovery: number | null;
  hrv: number | null;
  rhr: number | null;
  sleep_performance: number | null;
};

export type PairKey =
  | "low_vs_sleep"
  | "low_vs_rhr"
  | "daylight_vs_recovery"
  | "daylight_vs_hrv"
  | "high_vs_recovery"
  | "pm25_vs_hrv";

type PairSpec = {
  key: PairKey;
  xLabel: string;
  xUnit: string;
  xDecimals: number;
  yLabel: string;
  yUnit: string;
  yDecimals: number;
  /** Mid-sentence forms of the labels ("overnight low", "resting HR"). */
  xNoun: string;
  yNoun: string;
  /** How the two values are matched, in plain words. */
  pairing: string;
  /** Plain nouns for the tertile sentence, e.g. "coldest" / "warmest". */
  lowWord: string;
  highWord: string;
  /** "nights" or "days" for the tertile sentence. */
  unitNoun: string;
  x: (d: JoinedDay) => number | null;
  y: (d: JoinedDay) => number | null;
};

const PAIRS: PairSpec[] = [
  {
    key: "low_vs_sleep",
    xNoun: "overnight low",
    yNoun: "sleep performance",
    xLabel: "Overnight low",
    xUnit: "°F",
    xDecimals: 0,
    yLabel: "Sleep performance",
    yUnit: "%",
    yDecimals: 0,
    pairing: "Low temperature of the day you woke vs that night's sleep performance.",
    lowWord: "coldest",
    highWord: "warmest",
    unitNoun: "nights",
    x: (d) => d.low_f,
    y: (d) => d.sleep_performance,
  },
  {
    key: "low_vs_rhr",
    xNoun: "overnight low",
    yNoun: "resting HR",
    xLabel: "Overnight low",
    xUnit: "°F",
    xDecimals: 0,
    yLabel: "Resting HR",
    yUnit: " bpm",
    yDecimals: 0,
    pairing: "Low temperature of the day you woke vs that morning's resting heart rate.",
    lowWord: "coldest",
    highWord: "warmest",
    unitNoun: "nights",
    x: (d) => d.low_f,
    y: (d) => d.rhr,
  },
  {
    key: "daylight_vs_recovery",
    xNoun: "daylight",
    yNoun: "recovery",
    xLabel: "Daylight",
    xUnit: " h",
    xDecimals: 1,
    yLabel: "Recovery",
    yUnit: "%",
    yDecimals: 0,
    pairing: "Hours of daylight the day before vs the next morning's recovery.",
    lowWord: "shortest",
    highWord: "longest",
    unitNoun: "days",
    x: (d) => d.prev_daylight_h,
    y: (d) => d.recovery,
  },
  {
    key: "daylight_vs_hrv",
    xNoun: "daylight",
    yNoun: "HRV",
    xLabel: "Daylight",
    xUnit: " h",
    xDecimals: 1,
    yLabel: "HRV",
    yUnit: " ms",
    yDecimals: 0,
    pairing: "Hours of daylight the day before vs the next morning's HRV.",
    lowWord: "shortest",
    highWord: "longest",
    unitNoun: "days",
    x: (d) => d.prev_daylight_h,
    y: (d) => d.hrv,
  },
  {
    key: "high_vs_recovery",
    xNoun: "the day's high",
    yNoun: "recovery",
    xLabel: "Day's high",
    xUnit: "°F",
    xDecimals: 0,
    yLabel: "Recovery",
    yUnit: "%",
    yDecimals: 0,
    pairing: "High temperature the day before vs the next morning's recovery.",
    lowWord: "coolest",
    highWord: "hottest",
    unitNoun: "days",
    x: (d) => d.prev_high_f,
    y: (d) => d.recovery,
  },
  {
    key: "pm25_vs_hrv",
    xNoun: "PM2.5",
    yNoun: "HRV",
    xLabel: "PM2.5",
    xUnit: " µg/m³",
    xDecimals: 1,
    yLabel: "HRV",
    yUnit: " ms",
    yDecimals: 0,
    pairing: "Average fine-particle pollution (PM2.5) the day before vs the next morning's HRV.",
    lowWord: "cleanest",
    highWord: "most polluted",
    unitNoun: "days",
    x: (d) => d.prev_pm25,
    y: (d) => d.hrv,
  },
];

export type Strength = "none" | "weak" | "moderate" | "strong";

export function strengthOf(absR: number): Strength {
  if (absR < 0.1) return "none";
  if (absR < 0.3) return "weak";
  if (absR < 0.5) return "moderate";
  return "strong";
}

/** Approximate 95% interval for Pearson r (Fisher z); needs n > 3. */
export function correlationInterval(r: number, n: number): [number, number] | null {
  if (n <= 3 || !Number.isFinite(r)) return null;
  const clamped = Math.max(-0.999999, Math.min(0.999999, r));
  const z = Math.atanh(clamped);
  const se = 1 / Math.sqrt(n - 3);
  return [Math.tanh(z - 1.96 * se), Math.tanh(z + 1.96 * se)];
}

export type Point = { date: string; x: number; y: number };

export type Fit = { r: number; slope: number; intercept: number };

/** True when a series has no real spread (guards float noise, not just 0). */
function isConstant(values: number[]): boolean {
  let lo = Infinity;
  let hi = -Infinity;
  for (const v of values) {
    if (v < lo) lo = v;
    if (v > hi) hi = v;
  }
  return hi - lo <= 1e-9 * Math.max(1, Math.abs(hi), Math.abs(lo));
}

/**
 * Pearson r and least-squares line from CENTERED sums (no catastrophic
 * cancellation on near-constant series). Null when either side is constant.
 */
export function pearson(points: { x: number; y: number }[]): Fit | null {
  const n = points.length;
  if (n < 2) return null;
  if (isConstant(points.map((p) => p.x)) || isConstant(points.map((p) => p.y))) return null;
  const mx = points.reduce((a, p) => a + p.x, 0) / n;
  const my = points.reduce((a, p) => a + p.y, 0) / n;
  let sxx = 0;
  let syy = 0;
  let sxy = 0;
  for (const p of points) {
    const dx = p.x - mx;
    const dy = p.y - my;
    sxx += dx * dx;
    syy += dy * dy;
    sxy += dx * dy;
  }
  if (sxx <= 0 || syy <= 0) return null;
  const slope = sxy / sxx;
  return { r: sxy / Math.sqrt(sxx * syy), slope, intercept: my - slope * mx };
}

/** Pairs of consecutive calendar days needed to estimate carryover. */
export const MIN_LAG_PAIRS = 10;

/**
 * Lag-1 autocorrelation over consecutive calendar days, or null when there
 * are too few consecutive pairs to estimate it (carryover unknown — the
 * caller must not assume independence). A constant series counts as 1.
 */
export function lag1Autocorrelation(series: { date: string; v: number }[]): number | null {
  const pairs: { x: number; y: number }[] = [];
  for (let i = 1; i < series.length; i += 1) {
    if (shiftDate(series[i - 1].date, 1) === series[i].date) {
      pairs.push({ x: series[i - 1].v, y: series[i].v });
    }
  }
  if (pairs.length < MIN_LAG_PAIRS) return null;
  return pearson(pairs)?.r ?? 1;
}

/**
 * Effective number of independent days for a correlation between two daily
 * series. Weather and health readings carry over from one day to the next,
 * so n consecutive days hold less evidence than n independent draws. Uses
 * the standard adjustment n_eff = n·(1 − ρx·ρy)/(1 + ρx·ρy) with ρ the
 * lag-1 autocorrelations, capped at n. As both ρ approach 1 (smooth seasonal
 * series) n_eff approaches 0. Null when carryover cannot be estimated.
 */
export function effectiveSampleSize(points: Point[]): number | null {
  const sorted = [...points].sort((a, b) => (a.date < b.date ? -1 : a.date > b.date ? 1 : 0));
  const rx = lag1Autocorrelation(sorted.map((p) => ({ date: p.date, v: p.x })));
  const ry = lag1Autocorrelation(sorted.map((p) => ({ date: p.date, v: p.y })));
  if (rx == null || ry == null) return null;
  const prod = Math.min(1, rx * ry);
  if (prod >= 1) return 0;
  const nEff = (points.length * (1 - prod)) / (1 + prod);
  return Math.min(points.length, nEff);
}

export type PairResult = {
  key: PairKey;
  xLabel: string;
  xUnit: string;
  xDecimals: number;
  yLabel: string;
  yUnit: string;
  yDecimals: number;
  xNoun: string;
  yNoun: string;
  pairing: string;
  n: number;
  points: Point[];
} & (
  | { status: "insufficient"; reason: "few_days" | "no_variation" }
  | {
      status: "ok";
      r: number;
      /** Effective independent days after the carryover adjustment; null if not estimable. */
      nEff: number | null;
      /** 95% interval for r using nEff; null when nEff is unknown or too small. */
      interval: [number, number] | null;
      /** True when the interval includes zero (or cannot be computed). */
      couldBeChance: boolean;
      strength: Strength;
      slope: number;
      intercept: number;
      /** Lowest vs highest third of days by the environment value. */
      low: { n: number; xMax: number; yMean: number };
      high: { n: number; xMin: number; yMean: number };
      /** Null when the two thirds overlap (too many tied values to split). */
      sentence: string | null;
    }
);

function mean(xs: number[]): number {
  return xs.reduce((a, b) => a + b, 0) / xs.length;
}

function fmt(v: number, decimals: number): string {
  return v.toFixed(decimals);
}

function computePair(spec: PairSpec, days: JoinedDay[]): PairResult {
  const points: Point[] = [];
  for (const d of days) {
    const x = spec.x(d);
    const y = spec.y(d);
    if (x == null || y == null || !Number.isFinite(x) || !Number.isFinite(y)) continue;
    points.push({ date: d.date, x, y });
  }
  const base = {
    key: spec.key,
    xLabel: spec.xLabel,
    xUnit: spec.xUnit,
    xDecimals: spec.xDecimals,
    yLabel: spec.yLabel,
    yUnit: spec.yUnit,
    yDecimals: spec.yDecimals,
    xNoun: spec.xNoun,
    yNoun: spec.yNoun,
    pairing: spec.pairing,
    n: points.length,
    points,
  };
  if (points.length < MIN_PAIRED_DAYS) return { ...base, status: "insufficient", reason: "few_days" };
  const fit = pearson(points);
  // A constant series (no variance) has no defined correlation.
  if (!fit) return { ...base, status: "insufficient", reason: "no_variation" };
  const nEff = effectiveSampleSize(points);
  const interval = nEff == null ? null : correlationInterval(fit.r, nEff);
  const couldBeChance = interval == null || (interval[0] <= 0 && interval[1] >= 0);
  const sorted = [...points].sort((a, b) => a.x - b.x);
  const third = Math.floor(sorted.length / 3);
  const lowSet = sorted.slice(0, third);
  const highSet = sorted.slice(sorted.length - third);
  const low = {
    n: lowSet.length,
    xMax: lowSet[lowSet.length - 1].x,
    yMean: mean(lowSet.map((p) => p.y)),
  };
  const high = {
    n: highSet.length,
    xMin: highSet[0].x,
    yMean: mean(highSet.map((p) => p.y)),
  };
  // Compare at display precision: thirds that print the same cut-off would
  // read as "≤ 11.1 h" vs "≥ 11.1 h", which is no comparison at all.
  const separated = fmt(low.xMax, spec.xDecimals) !== fmt(high.xMin, spec.xDecimals) && low.xMax < high.xMin;
  const sentence = separated
    ? `On your ${spec.lowWord} third of ${spec.unitNoun} ` +
      `(${spec.xNoun} ≤ ${fmt(low.xMax, spec.xDecimals)}${spec.xUnit}), ` +
      `${spec.yNoun} averaged ${fmt(low.yMean, spec.yDecimals)}${spec.yUnit}; ` +
      `on the ${spec.highWord} third (≥ ${fmt(high.xMin, spec.xDecimals)}${spec.xUnit}) ` +
      `it averaged ${fmt(high.yMean, spec.yDecimals)}${spec.yUnit}.`
    : null;
  return {
    ...base,
    status: "ok",
    r: fit.r,
    nEff,
    interval,
    couldBeChance,
    strength: strengthOf(Math.abs(fit.r)),
    slope: fit.slope,
    intercept: fit.intercept,
    low,
    high,
    sentence,
  };
}

/** Plain-words verdict for one pair. */
export function describePair(p: PairResult): string {
  if (p.status !== "ok") {
    return p.reason === "no_variation"
      ? `No variation to compare: every matched day has the same ${p.xNoun} or ${p.yNoun}.`
      : `Not enough matched days yet (${p.n} of ${MIN_PAIRED_DAYS} needed).`;
  }
  if (p.strength === "none") return "No meaningful link in your data.";
  const sign = p.r > 0 ? "positive" : "negative";
  if (p.couldBeChance) {
    return `A ${p.strength} ${sign} pattern, but it could easily be chance with this much data.`;
  }
  const dir = p.r > 0 ? "higher" : "lower";
  return `A ${p.strength} pattern: ${p.xNoun} going up tends to come with ${dir} ${p.yNoun}.`;
}

export type EnvironmentSummary = {
  weatherDays: number;
  airQualityDays: number;
  coldestNight: { date: string; f: number } | null;
  hottestDay: { date: string; f: number } | null;
  shortestDay: { date: string; h: number } | null;
  longestDay: { date: string; h: number } | null;
  wetDays: number;
  avgPm25: number | null;
  worstAqi: { date: string; aqi: number } | null;
};

export type EnvironmentResult = {
  start: string;
  end: string;
  days: JoinedDay[];
  pairs: PairResult[];
  summary: EnvironmentSummary;
  /** Days in the window with at least one Whoop outcome and weather. */
  matchedDays: number;
  /** Any day in the window has forecast-sourced (not yet final) weather. */
  hasForecastRows: boolean;
};

/** "Wet" = at least 1 mm of precipitation (the usual rain-day threshold). */
export const WET_DAY_MM = 1;

export function computeEnvironment(input: {
  start: string;
  end: string;
  environment: EnvironmentDayRow[];
  recovery: RecoveryRow[];
  sleep: SleepRow[];
}): EnvironmentResult {
  const { start, end } = input;
  const env = new Map(input.environment.map((r) => [r.date, r]));
  const rec = new Map(input.recovery.map((r) => [r.date, r]));
  const slp = new Map(input.sleep.map((r) => [r.date, r]));

  const days: JoinedDay[] = [];
  for (let d = start; d <= end; d = shiftDate(d, 1)) {
    const e = env.get(d);
    const prev = env.get(shiftDate(d, -1));
    const r = rec.get(d);
    const s = slp.get(d);
    days.push({
      date: d,
      low_f: e?.temp_min_c != null ? cToF(e.temp_min_c) : null,
      high_f: e?.temp_max_c != null ? cToF(e.temp_max_c) : null,
      precip_mm: e?.precip_mm ?? null,
      daylight_h: e?.daylight_h ?? null,
      pm25: e?.pm25_mean ?? null,
      us_aqi: e?.us_aqi_max ?? null,
      prev_high_f: prev?.temp_max_c != null ? cToF(prev.temp_max_c) : null,
      prev_daylight_h: prev?.daylight_h ?? null,
      prev_pm25: prev?.pm25_mean ?? null,
      recovery: r?.recovery_score ?? null,
      hrv: r?.hrv ?? null,
      rhr: r?.rhr ?? null,
      sleep_performance: s?.performance ?? null,
    });
  }

  const pairs = PAIRS.map((spec) => computePair(spec, days));

  let coldestNight: EnvironmentSummary["coldestNight"] = null;
  let hottestDay: EnvironmentSummary["hottestDay"] = null;
  let shortestDay: EnvironmentSummary["shortestDay"] = null;
  let longestDay: EnvironmentSummary["longestDay"] = null;
  let worstAqi: EnvironmentSummary["worstAqi"] = null;
  let weatherDays = 0;
  let airQualityDays = 0;
  let wetDays = 0;
  const pm: number[] = [];
  let matchedDays = 0;
  for (const d of days) {
    const hasWeather = d.low_f != null || d.high_f != null;
    if (hasWeather) weatherDays += 1;
    if (d.pm25 != null) {
      airQualityDays += 1;
      pm.push(d.pm25);
    }
    if (d.low_f != null && (!coldestNight || d.low_f < coldestNight.f)) coldestNight = { date: d.date, f: d.low_f };
    if (d.high_f != null && (!hottestDay || d.high_f > hottestDay.f)) hottestDay = { date: d.date, f: d.high_f };
    if (d.daylight_h != null && (!shortestDay || d.daylight_h < shortestDay.h)) shortestDay = { date: d.date, h: d.daylight_h };
    if (d.daylight_h != null && (!longestDay || d.daylight_h > longestDay.h)) longestDay = { date: d.date, h: d.daylight_h };
    if (d.us_aqi != null && (!worstAqi || d.us_aqi > worstAqi.aqi)) worstAqi = { date: d.date, aqi: d.us_aqi };
    if (d.precip_mm != null && d.precip_mm >= WET_DAY_MM) wetDays += 1;
    const hasOutcome =
      d.recovery != null || d.hrv != null || d.rhr != null || d.sleep_performance != null;
    if (hasWeather && hasOutcome) matchedDays += 1;
  }

  return {
    start,
    end,
    days,
    pairs,
    summary: {
      weatherDays,
      airQualityDays,
      coldestNight,
      hottestDay,
      shortestDay,
      longestDay,
      wetDays,
      avgPm25: pm.length > 0 ? mean(pm) : null,
      worstAqi,
    },
    matchedDays,
    hasForecastRows: input.environment.some(
      (r) => r.weather_source === "forecast" && r.date >= start && r.date <= end,
    ),
  };
}

/** Trailing rolling mean over the last `n` calendar days (nulls skipped). */
export function rollingMean(values: (number | null)[], n: number): (number | null)[] {
  return values.map((_, i) => {
    const slice = values.slice(Math.max(0, i - n + 1), i + 1).filter((v): v is number => v != null);
    // Require at least half the window so a lone value isn't called an average.
    return slice.length >= Math.ceil(n / 2) ? mean(slice) : null;
  });
}
