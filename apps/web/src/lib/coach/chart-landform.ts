import { recoveryFill } from "@/lib/coach-ds/today-copy";
import { MINIMUM_SAMPLES, type Sample } from "@/lib/coach-ds/landform-shape";
import type { LandformReadings } from "@/lib/coach-ds/landform-readings";
import type { LandformFill } from "@/components/coach-ds/Landform";
import type { ChartBlock } from "@/lib/coach/presentation";
import type { CoachChartSpec } from "@/lib/coach/visualization";

/**
 * What a Coach chart's landform is built from, as pure functions so the
 * choices (fill, dotted line, window) are testable without a view. A port of
 * `CoachLandformData` in apps/ios/Sources/CoachInlineChartView.swift.
 */

type Series = ChartBlock["series"][number];

/** A fenced `xychart-beta` chart is the same thing as a one-series chart block. */
export function chartBlockOf(chart: CoachChartSpec): ChartBlock {
  return {
    version: 1,
    type: "chart",
    fallback: chart.title,
    title: chart.title,
    labels: chart.labels,
    series: [
      {
        id: "value",
        label: chart.title,
        unit: chart.unit,
        kind: chart.type,
        values: chart.values,
      },
    ],
    references: [],
    anomalies: [],
  };
}

/** The series that draws the ridge: the first that is not a bar, else the first. */
export function primarySeries(block: ChartBlock): Series | undefined {
  return block.series.find((series) => series.kind !== "bar") ?? block.series[0];
}

/** The series as readings by unit; a missing reading leaves a gap the ridge bridges. */
export function chartSamples(values: ReadonlyArray<number | null | undefined>): Sample[] {
  const samples: Sample[] = [];
  values.forEach((value, day) => {
    if (typeof value === "number" && Number.isFinite(value)) samples.push({ day, value });
  });
  return samples;
}

/** A chart with fewer readings than this is a table, not a landform. */
export function drawsLandform(samples: readonly Sample[]): boolean {
  return samples.length >= MINIMUM_SAMPLES;
}

/**
 * Recovery keeps its state color, the fill of the latest reading; every other
 * chart stands on neutral ground.
 */
export function chartFill(title: string, series: Series | undefined): LandformFill {
  const text = `${title} ${series?.label ?? ""}`.toLowerCase();
  if (!text.includes("recovery")) return "ground";
  const last = [...(series?.values ?? [])].reverse().find((v): v is number => typeof v === "number");
  return last === undefined ? "ground" : recoveryFill(last);
}

/** 57, not 56.8; a series of single digits keeps its decimal. */
export function chartFigure(value: number): string {
  return Math.abs(value) >= 10 ? String(Math.round(value)) : String(Math.round(value * 10) / 10);
}

/**
 * The dotted line: the reference for a single-series chart, or the mean of
 * the plotted values. References in multi-series charts aren't tied to a series.
 */
export function chartAverage(
  block: ChartBlock,
  series: Series | undefined,
): { value: number; label: string } | null {
  const reference = block.series.length === 1 ? block.references[0] : undefined;
  if (reference) return { value: reference.value, label: `${reference.label}, ${chartFigure(reference.value)}` };
  const values = (series?.values ?? []).filter((v): v is number => typeof v === "number" && Number.isFinite(v));
  if (values.length < MINIMUM_SAMPLES) return null;
  const mean = values.reduce((sum, v) => sum + v, 0) / values.length;
  return { value: mean, label: `Average, ${chartFigure(mean)}` };
}

/** The first and last of the chart's own period labels ("Nov 24", "Today"). */
export function chartEnds(labels: readonly string[]): { start: string | undefined; end: string | undefined } {
  return { start: labels[0], end: labels.length > 1 ? labels[labels.length - 1] : undefined };
}

/** A table cell or readout: up to two decimals for small values, none for large; "—" for a gap. */
export function chartValueText(value: number | null | undefined): string {
  if (typeof value !== "number" || !Number.isFinite(value)) return "—";
  const magnitude = Math.abs(value);
  const digits = magnitude >= 100 ? 0 : magnitude >= 10 ? 1 : 2;
  return new Intl.NumberFormat("en-US", { maximumFractionDigits: digits }).format(value);
}

/** What a pointer reads on the ridge: the raw value on each unit, titled by the chart's own label. */
export function chartReadings(block: ChartBlock, series: Series): LandformReadings {
  const unitText = series.unit ? series.unit : null;
  const readings: LandformReadings["readings"] = [];
  series.values.forEach((value, unit) => {
    if (typeof value !== "number" || !Number.isFinite(value)) return;
    readings.push({ unit, figure: chartValueText(value), unitText, title: block.labels[unit] ?? "" });
  });
  return { days: Math.max(series.values.length, 2), readings };
}
