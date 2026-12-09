import { describe, expect, it } from "vitest";
import { Sigma } from "@/lib/coach-ds/landform-shape";
import {
  buildMetricHistory,
  isMetricKind,
  longestStreak,
  parseWindow,
  sigmaFor,
  type MetricPoint,
  type MetricSeries,
} from "./metric-history";
import { addDaysKey } from "./format";

const TODAY = "2026-12-09";

/** One value per day, ending today (the last value is today's). */
function daily(values: (number | null)[]): MetricPoint[] {
  const out: MetricPoint[] = [];
  values.forEach((value, i) => {
    if (value != null) out.push({ day: addDaysKey(TODAY, -(values.length - 1 - i)), value });
  });
  return out;
}

const percent = (points: MetricPoint[]): MetricSeries => ({ points, unit: "%", decimals: 0 });

describe("windows", () => {
  it("reads the range parameter, rounding anything short up to 30 days", () => {
    expect(parseWindow("90d")).toBe(90);
    expect(parseWindow("1y")).toBe(365);
    expect(parseWindow("all")).toBe(365);
    expect(parseWindow("30d")).toBe(30);
    expect(parseWindow("7d")).toBe(30);
    expect(parseWindow(undefined)).toBe(30);
    expect(parseWindow(["90d", "30d"])).toBe(90);
  });

  it("smooths 30 days at 0.8 and 90 at 2", () => {
    expect(sigmaFor(30)).toBe(Sigma.metricMonth);
    expect(sigmaFor(30)).toBe(0.8);
    expect(sigmaFor(90)).toBe(2);
    expect(sigmaFor(365)).toBe(Sigma.year);
  });

  it("knows the six metrics", () => {
    for (const kind of ["recovery", "sleep", "strain", "steps", "hrv", "rhr"]) expect(isMetricKind(kind)).toBe(true);
    expect(isMetricKind("weight")).toBe(false);
  });
});

describe("buildMetricHistory", () => {
  const values = Array.from({ length: 30 }, (_, i) => 40 + (i % 5) * 10); // 40,50,60,70,80 repeating; ends at 80 (29 % 5 = 4)
  const model = buildMetricHistory({
    kind: "recovery",
    window: 30,
    series: percent(daily(values)),
    related: [{ label: "HRV", series: { points: daily(values.map((v) => v - 10)), unit: "ms", decimals: 0 } }],
    today: TODAY,
  })!;

  it("makes the average the figure and says how today compares", () => {
    expect(model.hero).toMatchObject({ figure: "60", unit: "%", lead: "Your 30-day average." });
    expect(model.hero.rest).toMatch(/\. Today’s 80 is 20 points above it\.$/);
    expect(model.average).toBe(60);
    expect(model.averageLabel).toBe("Average 60");
    expect(model.endLabel).toBe("Today");
    expect(model.startLabel).toBe("Nov 10");
  });

  it("lists the best and lowest days and counts the high days", () => {
    expect(model.rows.map((r) => r.id)).toEqual(["top", "bottom", "high"]);
    expect(model.rows[0]).toMatchObject({ figure: "80", label: "Best day" });
    expect(model.rows[1]).toMatchObject({ figure: "40", label: "Lowest day" });
    expect(model.rows[2]).toMatchObject({ figure: "12", label: "High days, 67 and up", note: "18 moderate, 0 low" });
  });

  it("puts a sample on every day of the landform, today last", () => {
    expect(model.days).toBe(30);
    expect(model.samples).toHaveLength(30);
    expect(model.samples[29]).toEqual({ day: 29, value: 80 });
    expect(model.readings.readings).toHaveLength(30);
    expect(model.readings.readings[29]).toMatchObject({ figure: "80", unitText: "%", title: "Wed, Dec 9" });
  });

  it("fills the vitals column with related readings, then the series itself", () => {
    expect(model.vitals).toHaveLength(model.rows.length);
    expect(model.vitals[0]).toMatchObject({ label: "HRV", figure: "50", unit: "ms", note: "Average. Today is 70." });
  });

  it("is null when the window has no reading", () => {
    expect(buildMetricHistory({ kind: "recovery", window: 30, series: percent([]), related: [], today: TODAY })).toBeNull();
    const stale = [{ day: "2026-01-01", value: 50 }];
    expect(buildMetricHistory({ kind: "recovery", window: 30, series: percent(stale), related: [], today: TODAY })).toBeNull();
  });
});

describe("other kinds and windows", () => {
  it("writes sleep as hours and minutes and calls the days nights", () => {
    const series: MetricSeries = { points: daily(Array.from({ length: 20 }, (_, i) => 6 + (i % 3))), unit: null, decimals: 1, isDuration: true };
    const model = buildMetricHistory({ kind: "sleep", window: 30, series, related: [], today: TODAY })!;
    expect(model.hero).toMatchObject({ unit: "h" });
    expect(model.rows[0].label).toBe("Longest night");
    expect(model.rows[1].label).toBe("Shortest night");
    expect(model.rows.map((r) => r.id)).toContain("last7");
    expect(model.vitals.some((v) => v.label === "Nights recorded")).toBe(true);
    expect(model.fill).toBe("ground");
  });

  it("compares the last 30 days with a longer window", () => {
    const values = Array.from({ length: 90 }, (_, i) => (i < 60 ? 5000 : 9000));
    const series: MetricSeries = { points: daily(values), unit: null, decimals: 0 };
    const model = buildMetricHistory({ kind: "steps", window: 90, series, related: [], today: TODAY })!;
    expect(model.hero.lead).toBe("Your 90-day average.");
    expect(model.hero.figure).toBe("6,333");
    expect(model.hero.rest).toBe("The last 30 days ran 2,667 higher.");
    expect(model.rows[0]).toMatchObject({ figure: "9,000", label: "Most steps" });
    const year = buildMetricHistory({ kind: "steps", window: 365, series, related: [], today: TODAY })!;
    expect(year.hero.lead).toBe("Your average over the year.");
    expect(year.days).toBe(365);
  });

  it("ignores readings older than the window", () => {
    const old = [{ day: addDaysKey(TODAY, -45), value: 99 }, ...daily([50, 50, 50, 50, 50])];
    const model = buildMetricHistory({ kind: "hrv", window: 30, series: { points: old, unit: "ms", decimals: 0 }, related: [], today: TODAY })!;
    expect(model.rows[0].figure).toBe("50");
    expect(model.samples).toHaveLength(5);
  });
});

describe("longestStreak", () => {
  it("finds the longest run of consecutive days meeting the test", () => {
    const points = daily([70, 80, 40, 70, 75, 90, 30, 70]);
    const run = longestStreak(points, (v) => v >= 67)!;
    expect(run.map((p) => p.value)).toEqual([70, 75, 90]);
  });

  it("breaks a streak at a missing day and is null with none", () => {
    const points = daily([70, null, 80, 90]);
    expect(longestStreak(points, (v) => v >= 67)!).toHaveLength(2);
    expect(longestStreak(daily([10, 20]), (v) => v >= 67)).toBeNull();
  });
});
