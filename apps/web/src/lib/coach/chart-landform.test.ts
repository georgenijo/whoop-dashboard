import { describe, expect, it } from "vitest";
import {
  chartAverage,
  chartBlockOf,
  chartEnds,
  chartReadings,
  chartValueText,
  chartFigure,
  chartFill,
  chartSamples,
  drawsLandform,
  primarySeries,
} from "./chart-landform";
import type { CoachChartSpec } from "./visualization";

const spec: CoachChartSpec = {
  type: "line",
  title: "Recovery, last 5 days",
  unit: "%",
  labels: ["Dec 4", "Dec 5", "Dec 6", "Dec 7", "Today"],
  values: [40, 52, 61, 47, 58],
  yMin: null,
  yMax: null,
};

describe("chart landform data", () => {
  it("turns a fenced chart into a one-series block", () => {
    const block = chartBlockOf(spec);
    expect(block.series).toHaveLength(1);
    expect(block.series[0]).toMatchObject({ id: "value", kind: "line", unit: "%" });
  });

  it("draws the first line series, or the first series when all are bars", () => {
    const block = chartBlockOf(spec);
    block.series = [
      { id: "a", label: "A", unit: "", kind: "bar", values: [1] },
      { id: "b", label: "B", unit: "", kind: "line", values: [2] },
    ];
    expect(primarySeries(block)?.id).toBe("b");
    block.series[1].kind = "bar";
    expect(primarySeries(block)?.id).toBe("a");
  });

  it("keeps real readings by position and leaves gaps", () => {
    expect(chartSamples([1, null, 3, undefined, 5])).toEqual([
      { day: 0, value: 1 },
      { day: 2, value: 3 },
      { day: 4, value: 5 },
    ]);
  });

  it("draws a landform from three readings and a table from fewer", () => {
    expect(drawsLandform(chartSamples([1, 2]))).toBe(false);
    expect(drawsLandform(chartSamples([1, 2, 3]))).toBe(true);
  });

  it("fills recovery with its latest state color and everything else with ground", () => {
    const block = chartBlockOf(spec);
    expect(chartFill(block.title, primarySeries(block))).toBe("moderate");
    const high = chartBlockOf({ ...spec, values: [40, 52, 61, 47, 80] });
    expect(chartFill(high.title, primarySeries(high))).toBe("high");
    const sleep = chartBlockOf({ ...spec, title: "Sleep hours" });
    expect(chartFill(sleep.title, primarySeries(sleep))).toBe("ground");
  });

  it("uses the chart's own reference as the dotted line, else the mean", () => {
    const block = chartBlockOf(spec);
    expect(chartAverage(block, primarySeries(block))).toEqual({ value: 51.6, label: "Average, 52" });
    block.references = [{ label: "30-day average", value: 57, unit: "%" }];
    expect(chartAverage(block, primarySeries(block))).toEqual({ value: 57, label: "30-day average, 57" });
    const short = chartBlockOf({ ...spec, labels: ["a", "b"], values: [1, 2] });
    expect(chartAverage(short, primarySeries(short))).toBeNull();
  });

  it("writes 57, not 56.8, and keeps one decimal for single digits", () => {
    expect(chartFigure(56.8)).toBe("57");
    expect(chartFigure(7.46)).toBe("7.5");
    expect(chartFigure(-0.02)).toBe("0");
  });

  it("labels the ends of the chart with its own period labels", () => {
    expect(chartEnds(spec.labels)).toEqual({ start: "Dec 4", end: "Today" });
    expect(chartEnds(["Only"])).toEqual({ start: "Only", end: undefined });
  });

  it("reads raw values by unit, skipping gaps", () => {
    const block = chartBlockOf({ ...spec, values: [40, 52.25, 61, 47, 58] });
    block.series[0].values = [40, null, 61.5, 47, 58];
    const readings = chartReadings(block, block.series[0]);
    expect(readings.days).toBe(5);
    expect(readings.readings.map((r) => [r.unit, r.figure, r.unitText, r.title])).toEqual([
      [0, "40", "%", "Dec 4"],
      [2, "61.5", "%", "Dec 6"],
      [3, "47", "%", "Dec 7"],
      [4, "58", "%", "Today"],
    ]);
  });

  it("formats table values", () => {
    expect(chartValueText(6.954)).toBe("6.95");
    expect(chartValueText(48.26)).toBe("48.3");
    expect(chartValueText(1234.5)).toBe("1,235");
    expect(chartValueText(null)).toBe("—");
  });
});
