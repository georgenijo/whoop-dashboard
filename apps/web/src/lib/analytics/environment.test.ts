// @vitest-environment node
import { describe, expect, it } from "vitest";
import type { EnvironmentDayRow } from "@/lib/db/environment";
import type { RecoveryRow } from "@/lib/db/recovery";
import type { SleepRow } from "@/lib/db/sleep";
import {
  MIN_PAIRED_DAYS,
  cToF,
  computeEnvironment,
  correlationInterval,
  describePair,
  effectiveSampleSize,
  environmentWindowStart,
  lag1Autocorrelation,
  pearson,
  parseEnvironmentWindow,
  rollingMean,
  strengthOf,
  type PairResult,
} from "./environment";
import { shiftDate } from "@/lib/range";

function env(date: string, over: Partial<EnvironmentDayRow> = {}): EnvironmentDayRow {
  return {
    date,
    temp_min_c: 0,
    temp_max_c: 10,
    precip_mm: 0,
    sunrise: null,
    sunset: null,
    daylight_h: 10,
    weather_source: "archive",
    weather_fetched_at: null,
    archive_checked_at: null,
    pm25_mean: 5,
    us_aqi_max: 20,
    aq_fetched_at: null,
    ...over,
  };
}

function rec(date: string, over: Partial<RecoveryRow> = {}): RecoveryRow {
  return { date, recovery_score: 60, hrv: 50, rhr: 55, spo2: null, skin_temp: null, ...over };
}

function slp(date: string, performance: number | null): SleepRow {
  return {
    date,
    in_bed_ms: null,
    light_ms: null,
    deep_ms: null,
    rem_ms: null,
    awake_ms: null,
    sleep_need_ms: null,
    performance,
    efficiency: null,
    consistency: null,
    disturbances: null,
    cycles: null,
    respiratory_rate: null,
    need_from_baseline_ms: null,
    need_from_debt_ms: null,
    need_from_strain_ms: null,
    need_from_nap_ms: null,
    start_local: null,
    end_local: null,
  };
}

const START = "2026-09-01";
const N = 30;
const END = shiftDate(START, N - 1);
const range = Array.from({ length: N }, (_, i) => shiftDate(START, i));

/** Deterministic pseudo-random values in [0, 1): no day-to-day carryover. */
function lcg(seed: number) {
  let state = seed;
  return () => {
    state = (state * 1103515245 + 12345) % 2147483648;
    return state / 2147483648;
  };
}

function pair(result: ReturnType<typeof computeEnvironment>, key: PairResult["key"]): PairResult {
  return result.pairs.find((p) => p.key === key)!;
}

describe("window helpers", () => {
  it("parses only known windows, defaulting to a year", () => {
    expect(parseEnvironmentWindow("90")).toBe("90");
    expect(parseEnvironmentWindow("all")).toBe("all");
    expect(parseEnvironmentWindow("7")).toBe("365");
    expect(parseEnvironmentWindow(undefined)).toBe("365");
  });

  it("window start is clamped to the backfill start; `all` is the backfill start", () => {
    expect(environmentWindowStart("90", "2026-11-30", "2026-01-01")).toBe("2026-09-02");
    expect(environmentWindowStart("365", "2026-11-30", "2026-06-01")).toBe("2026-06-01");
    expect(environmentWindowStart("all", "2026-11-30", "2025-02-03")).toBe("2025-02-03");
  });
});

describe("stat helpers", () => {
  it("cToF", () => {
    expect(cToF(0)).toBe(32);
    expect(cToF(100)).toBe(212);
    expect(cToF(-40)).toBe(-40);
  });

  it("strength buckets", () => {
    expect(strengthOf(0.05)).toBe("none");
    expect(strengthOf(0.2)).toBe("weak");
    expect(strengthOf(0.4)).toBe("moderate");
    expect(strengthOf(0.7)).toBe("strong");
  });

  it("Fisher-z interval: brackets r, narrows with n, null for tiny n", () => {
    const [lo30, hi30] = correlationInterval(0.3, 30)!;
    const [lo300, hi300] = correlationInterval(0.3, 300)!;
    expect(lo30).toBeLessThan(0.3);
    expect(hi30).toBeGreaterThan(0.3);
    // r = 0.3 with n = 30 cannot be told apart from zero…
    expect(lo30).toBeLessThan(0);
    // …but with n = 300 it can.
    expect(lo300).toBeGreaterThan(0);
    expect(hi300 - lo300).toBeLessThan(hi30 - lo30);
    expect(correlationInterval(0.5, 3)).toBeNull();
    // Known value: r = 0.5, n = 28 → z ± 1.96/5.
    const [lo, hi] = correlationInterval(0.5, 28)!;
    expect(lo).toBeCloseTo(Math.tanh(Math.atanh(0.5) - 0.392), 10);
    expect(hi).toBeCloseTo(Math.tanh(Math.atanh(0.5) + 0.392), 10);
  });

  it("rollingMean needs half the window", () => {
    expect(rollingMean([1, null, null, null, 5, 7, 9], 4)).toEqual([null, null, null, null, null, 6, 7]);
  });
});

describe("computeEnvironment — date pairing", () => {
  it("overnight low is the wake day's low; daytime exposures come from the day before", () => {
    const result = computeEnvironment({
      start: "2026-09-02",
      end: "2026-09-02",
      environment: [
        env("2026-09-01", { temp_max_c: 30, daylight_h: 13, pm25_mean: 20, temp_min_c: 99 }),
        env("2026-09-02", { temp_min_c: 10, temp_max_c: 20, daylight_h: 12.9, pm25_mean: 4 }),
      ],
      recovery: [rec("2026-09-02", { recovery_score: 71 })],
      sleep: [slp("2026-09-02", 88)],
    });
    expect(result.days).toHaveLength(1);
    expect(result.days[0]).toMatchObject({
      date: "2026-09-02",
      low_f: 50,
      high_f: 68,
      prev_high_f: 86,
      prev_daylight_h: 13,
      prev_pm25: 20,
      recovery: 71,
      sleep_performance: 88,
    });
  });

  it("a day with no weather still appears, with nulls, and is not counted as matched", () => {
    const result = computeEnvironment({
      start: START,
      end: shiftDate(START, 1),
      environment: [env(START)],
      recovery: [rec(START), rec(shiftDate(START, 1))],
      sleep: [],
    });
    expect(result.days.map((d) => d.low_f)).toEqual([32, null]);
    expect(result.matchedDays).toBe(1);
    expect(result.summary.weatherDays).toBe(1);
  });
});

describe("computeEnvironment — correlations", () => {
  it(`needs ${MIN_PAIRED_DAYS} paired days`, () => {
    const short = range.slice(0, MIN_PAIRED_DAYS - 1);
    const result = computeEnvironment({
      start: START,
      end: short[short.length - 1],
      environment: short.map((d, i) => env(d, { temp_min_c: i })),
      recovery: [],
      sleep: short.map((d, i) => slp(d, 50 + i)),
    });
    const p = pair(result, "low_vs_sleep");
    expect(p.status).toBe("insufficient");
    expect(p.n).toBe(MIN_PAIRED_DAYS - 1);
    expect(describePair(p)).toBe(`Not enough matched days yet (${MIN_PAIRED_DAYS - 1} of ${MIN_PAIRED_DAYS} needed).`);
  });

  it("a smooth shared trend → r = 1 but few independent days, so it is flagged as possibly chance", () => {
    // Both series climb steadily day after day — the seasonal-trend case.
    const result = computeEnvironment({
      start: START,
      end: END,
      environment: range.map((d, i) => env(d, { temp_min_c: i })), // 32°F … 84.2°F
      recovery: [],
      sleep: range.map((d, i) => slp(d, 60 + i)),
    });
    const p = pair(result, "low_vs_sleep");
    expect(p.status).toBe("ok");
    if (p.status !== "ok") return;
    expect(p.n).toBe(30);
    expect(p.r).toBeCloseTo(1, 10);
    expect(p.strength).toBe("strong");
    expect(p.nEff).toBeLessThan(3);
    expect(p.interval).toBeNull();
    expect(p.couldBeChance).toBe(true);
    expect(describePair(p)).toBe("A strong positive pattern, but it could easily be chance with this much data.");
    // The plain comparison is still shown.
    expect(p.low.n).toBe(10);
    expect(p.high.n).toBe(10);
    expect(p.sentence).toBe(
      "On your coldest third of nights (overnight low ≤ 48°F), sleep performance averaged 65%; " +
        "on the warmest third (≥ 68°F) it averaged 85%.",
    );
  });

  it("independent day-to-day values with a real link → strong, not chance, nEff ≈ n", () => {
    const rand = lcg(42);
    const days = Array.from({ length: 60 }, (_, i) => shiftDate(START, i));
    const lows = days.map(() => rand() * 20 - 5);
    const result = computeEnvironment({
      start: START,
      end: days[days.length - 1],
      environment: days.map((d, i) => env(d, { temp_min_c: lows[i] })),
      recovery: [],
      sleep: days.map((d, i) => slp(d, 60 + lows[i] + (rand() - 0.5) * 4)),
    });
    const p = pair(result, "low_vs_sleep");
    expect(p.status).toBe("ok");
    if (p.status !== "ok") return;
    expect(p.r).toBeGreaterThan(0.9);
    expect(p.nEff).toBeGreaterThan(40);
    expect(p.nEff).toBeLessThanOrEqual(60);
    expect(p.interval![0]).toBeGreaterThan(0);
    expect(p.couldBeChance).toBe(false);
    expect(describePair(p)).toBe("A strong pattern: overnight low going up tends to come with higher sleep performance.");
  });

  it("negative link pairs prior-day daylight to recovery and reads 'negative'", () => {
    const result = computeEnvironment({
      start: START,
      end: END,
      environment: [env(shiftDate(START, -1), { daylight_h: 9 }), ...range.map((d, i) => env(d, { daylight_h: 9 + (i + 1) * 0.1 }))],
      // recovery on D = 90 - 10 * daylight(D-1)
      recovery: range.map((d, i) => rec(d, { recovery_score: 90 - 10 * (9 + i * 0.1) })),
      sleep: [],
    });
    const p = pair(result, "daylight_vs_recovery");
    expect(p.status).toBe("ok");
    if (p.status !== "ok") return;
    expect(p.n).toBe(30);
    expect(p.r).toBeCloseTo(-1, 10);
    // Daylight changes smoothly, so 30 days carry little independent evidence.
    expect(describePair(p)).toMatch(/strong negative pattern, but it could easily be chance/);
  });

  it("a weak link over few days is flagged as possibly chance", () => {
    // Alternating noise with a tiny trend: r ≈ 0.2 at n = 30.
    const result = computeEnvironment({
      start: START,
      end: END,
      environment: range.map((d, i) => env(d, { temp_min_c: i })),
      recovery: range.map((d, i) => rec(d, { rhr: 55 + (i % 2 === 0 ? 10 : -10) + i * 0.25 })),
      sleep: [],
    });
    const p = pair(result, "low_vs_rhr");
    expect(p.status).toBe("ok");
    if (p.status !== "ok") return;
    expect(Math.abs(p.r)).toBeGreaterThan(0.1);
    expect(Math.abs(p.r)).toBeLessThan(0.3);
    // Opposite-signed autocorrelations: nEff is capped at n, not inflated.
    expect(p.nEff).toBeLessThanOrEqual(30);
    expect(p.couldBeChance).toBe(true);
    expect(describePair(p)).toMatch(/could easily be chance/);
  });

  it("no variance in the environment value → no_variation, not NaN", () => {
    const result = computeEnvironment({
      start: START,
      end: END,
      environment: range.map((d) => env(d, { pm25_mean: 5 })),
      recovery: range.map((d, i) => rec(d, { hrv: 40 + i })),
      sleep: [],
    });
    const p = pair(result, "pm25_vs_hrv");
    expect(p.status).toBe("insufficient");
    expect(describePair(p)).toBe("No variation to compare: every matched day has the same PM2.5 or HRV.");
  });

  it("a constant exposure carrying float noise is still 'no variation' (no fabricated thirds)", () => {
    // 11.1 built two ways differs in the last bit; the old uncentered sums
    // reported a tiny non-zero variance and a fake 68% vs 82% comparison.
    const result = computeEnvironment({
      start: START,
      end: END,
      environment: range.map((d, i) => env(d, { daylight_h: i % 2 ? 11.1 : 3.7 * 3 })),
      recovery: range.map((d, i) => rec(d, { recovery_score: 60 + i })),
      sleep: [],
    });
    expect(3.7 * 3).not.toBe(11.1);
    expect(pair(result, "daylight_vs_recovery").status).toBe("insufficient");
  });

  it("drops the thirds sentence when tied values make the thirds overlap", () => {
    // 25 days at 10 h, 5 at 14 h: the 'longest third' still starts at 10 h.
    const result = computeEnvironment({
      start: START,
      end: END,
      environment: [env(shiftDate(START, -1), { daylight_h: 10 }), ...range.map((d, i) => env(d, { daylight_h: i >= 24 && i < 29 ? 14 : 10 }))],
      recovery: range.map((d, i) => rec(d, { recovery_score: 50 + (i % 7) })),
      sleep: [],
    });
    const p = pair(result, "daylight_vs_recovery");
    expect(p.status).toBe("ok");
    if (p.status !== "ok") return;
    expect(p.sentence).toBeNull();
  });
});

describe("stat primitives", () => {
  it("pearson uses centered sums and matches a hand calculation", () => {
    const fit = pearson([
      { x: 1, y: 2 },
      { x: 2, y: 4 },
      { x: 3, y: 5 },
      { x: 4, y: 4 },
      { x: 5, y: 5 },
    ])!;
    expect(fit.r).toBeCloseTo(0.7745966692, 9);
    expect(fit.slope).toBeCloseTo(0.6, 10);
    expect(fit.intercept).toBeCloseTo(2.2, 10);
    // Large offsets do not cancel away the signal.
    const big = pearson([1, 2, 3, 4, 5].map((v, i) => ({ x: 1e9 + v, y: [2, 4, 5, 4, 5][i] })))!;
    expect(big.r).toBeCloseTo(0.7745966692, 6);
    expect(pearson([{ x: 1, y: 1 }, { x: 1, y: 2 }])).toBeNull();
  });

  it("lag-1 autocorrelation needs consecutive days and 10 pairs", () => {
    const series = Array.from({ length: 20 }, (_, i) => ({ date: shiftDate(START, i), v: i }));
    expect(lag1Autocorrelation(series)).toBeCloseTo(1, 10);
    // Every other day only: no consecutive pairs → unknown, not "independent".
    expect(lag1Autocorrelation(series.filter((_, i) => i % 2 === 0))).toBeNull();
  });

  it("effective sample size shrinks for trending series and stays ≈ n for independent ones", () => {
    const rand = lcg(7);
    const dates = Array.from({ length: 100 }, (_, i) => shiftDate(START, i));
    const indep = dates.map((date) => ({ date, x: rand(), y: rand() }));
    const trend = dates.map((date, i) => ({ date, x: i + rand(), y: i + rand() }));
    expect(effectiveSampleSize(indep)).toBeGreaterThan(70);
    expect(effectiveSampleSize(trend)).toBeLessThan(5);
  });

  it("five years of smooth seasonal cycles carry almost no independent evidence", () => {
    // Two annual sine waves, phase-shifted, r ≈ 0.6 over 1826 days.
    const days = Array.from({ length: 1826 }, (_, i) => shiftDate("2021-12-01", i));
    const result = computeEnvironment({
      start: days[0],
      end: days[days.length - 1],
      environment: days.map((d, i) => env(d, { temp_min_c: 10 * Math.sin((2 * Math.PI * i) / 365.25) })),
      recovery: [],
      sleep: days.map((d, i) => slp(d, 70 + 10 * Math.sin((2 * Math.PI * i) / 365.25 + 0.93))),
    });
    const p = pair(result, "low_vs_sleep");
    expect(p.status).toBe("ok");
    if (p.status !== "ok") return;
    expect(p.r).toBeGreaterThan(0.5);
    expect(p.r).toBeLessThan(0.7);
    expect(p.nEff!).toBeLessThan(4);
    expect(p.couldBeChance).toBe(true);
  });

  it("every-other-day data: carryover unknown → no range, flagged as possibly chance", () => {
    const rand = lcg(3);
    const days = Array.from({ length: 60 }, (_, i) => shiftDate(START, 2 * i));
    const lows = days.map(() => rand() * 20);
    const result = computeEnvironment({
      start: days[0],
      end: days[days.length - 1],
      environment: days.map((d, i) => env(d, { temp_min_c: lows[i] })),
      recovery: [],
      sleep: days.map((d, i) => slp(d, 60 + lows[i])),
    });
    const p = pair(result, "low_vs_sleep");
    expect(p.status).toBe("ok");
    if (p.status !== "ok") return;
    expect(p.r).toBeCloseTo(1, 6);
    expect(p.nEff).toBeNull();
    expect(p.interval).toBeNull();
    expect(p.couldBeChance).toBe(true);
  });
});

describe("computeEnvironment — summary", () => {
  it("extremes, wet days, PM2.5 and forecast marker", () => {
    const result = computeEnvironment({
      start: START,
      end: shiftDate(START, 2),
      environment: [
        env(START, { temp_min_c: -5, precip_mm: 0.5, daylight_h: 12, pm25_mean: 2, us_aqi_max: 10 }),
        env(shiftDate(START, 1), { temp_max_c: 35, precip_mm: 1, daylight_h: 13, pm25_mean: 4, us_aqi_max: 80 }),
        env(shiftDate(START, 2), { precip_mm: 12, weather_source: "forecast", pm25_mean: null, us_aqi_max: null }),
      ],
      recovery: [],
      sleep: [],
    });
    const s = result.summary;
    expect(s.coldestNight).toEqual({ date: START, f: 23 });
    expect(s.hottestDay).toEqual({ date: shiftDate(START, 1), f: 95 });
    expect(s.shortestDay?.h).toBe(10);
    expect(s.longestDay?.h).toBe(13);
    expect(s.wetDays).toBe(2);
    expect(s.avgPm25).toBe(3);
    expect(s.airQualityDays).toBe(2);
    expect(s.worstAqi).toEqual({ date: shiftDate(START, 1), aqi: 80 });
    expect(result.hasForecastRows).toBe(true);
    expect(result.matchedDays).toBe(0);
  });
});
