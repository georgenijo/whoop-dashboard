"use client";

import { Section } from "@/components/page-kit/Section";
import TrendLandform from "@/components/page-kit/TrendLandform";

export type PerfChartSeries = {
  metric: string;
  unit: "ms" | "";
  goodThreshold: number;
  points: { day: string; p75: number }[];
};

function fmt(unit: "ms" | "", v: number): string {
  if (unit === "") return v.toFixed(3);
  return v >= 1000 ? `${(v / 1000).toFixed(2)}s` : `${Math.round(v)}ms`;
}

/** Each metric's daily 75th percentile as a landform, with what counts as good in the caption. */
export default function PerfCharts({ charts }: { charts: PerfChartSeries[] }) {
  if (charts.length === 0) return null;
  return (
    <>
      {charts.map((c) => (
        <Section
          key={c.metric}
          title={`${c.metric}, daily`}
          quiet={`75th percentile. Good is ${fmt(c.unit, c.goodThreshold)} or under.`}
        >
          {c.points.length > 1 ? (
            <TrendLandform
              samples={c.points.map((p, index) => ({ day: index, value: p.p75 }))}
              days={c.points.length}
              startLabel={c.points[0].day}
              endLabel={c.points[c.points.length - 1].day}
              ariaLabel={`${c.metric} daily 75th percentile, ${c.points[0].day} to ${c.points[c.points.length - 1].day}`}
              testId={`perf-chart-${c.metric}`}
            />
          ) : null}
        </Section>
      ))}
    </>
  );
}
