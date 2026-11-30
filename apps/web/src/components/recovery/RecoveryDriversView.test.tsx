// @vitest-environment node
import { renderToString } from "react-dom/server";
import { describe, expect, it } from "vitest";
import RecoveryDriversView, { signedBound } from "./RecoveryDriversView";
import type { FactorReady, RecoveryDriversViewResult } from "@/lib/analytics/recoveryDriversView";

// Synthetic result objects only.
const factor = (over: Partial<FactorReady> = {}): FactorReady => ({
  key: "sleep_duration",
  label: "Sleep duration",
  timing: "night",
  kind: "continuous",
  n: 30,
  status: "ready",
  high: { label: "Higher", range: "7.6–8.4 h asleep", mean: 68, n: 10 },
  low: { label: "Lower", range: "5.9–6.8 h asleep", mean: 58, n: 10 },
  effect: 10,
  ciLow: 0.04,
  ciHigh: 19.96,
  r: 0.41,
  pattern: "clear",
  strength: "moderate",
  ...over,
});

const result = (f: FactorReady): RecoveryDriversViewResult => ({
  today: "2026-11-27",
  windowDays: 30,
  start: "2026-10-29",
  recoveryDays: 30,
  enough: true,
  factors: [f],
  journalDays: 0,
  stepsSource: null,
});

const html = (f: FactorReady) => renderToString(<RecoveryDriversView result={result(f)} />).replace(/<!-- -->/g, "");

describe("signedBound", () => {
  it("never shows a nonzero bound as zero", () => {
    expect(signedBound(12.34)).toBe("+12.3");
    expect(signedBound(-3.06)).toBe("−3.1");
    expect(signedBound(0.04)).toBe("+0.04");
    expect(signedBound(-0.004)).toBe("−0.004");
    expect(signedBound(0.0004)).toBe("+<0.001");
    expect(signedBound(0)).toBe("±0");
  });
});

describe("RecoveryDriversView", () => {
  it("a clear badge always sits next to an interval whose displayed bounds share a sign", () => {
    const out = html(factor());
    expect(out).toContain("moderate pattern");
    expect(out).toMatch(/data-testid="ci-sleep_duration">\+0\.04 to \+20\.0</);
    expect(out).not.toMatch(/data-testid="ci-sleep_duration">[+−±]0\.0 /);
    // The bar's accessible label uses the same formatting.
    expect(out).toContain("95% range +0.04 to +20.0");
  });

  it("a negative interval keeps its minus signs", () => {
    const out = html(factor({ effect: -9, ciLow: -17.2, ciHigh: -0.04, r: -0.4 }));
    expect(out).toMatch(/data-testid="ci-sleep_duration">−17\.2 to −0\.04</);
  });

  it("an unclear factor says so and shows group spans and separate day counts", () => {
    const out = html(factor({ pattern: "unclear", strength: null, ciLow: -3.1, ciHigh: 12.4 }));
    expect(out).toContain("no clear pattern");
    expect(out).toContain("7.6–8.4 h asleep");
    expect(out).toContain("(from 10 vs 10 days)");
    expect(out).toContain("(over all 30 days)");
    expect(out).toContain("Correlation, not cause.");
  });
});
