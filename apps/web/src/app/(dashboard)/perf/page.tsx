import { headers } from "next/headers";
import { requireAuthOrSignin } from "@/lib/auth";
import {
  getPerfDaily,
  getPerfSummary,
  recentPerfMetrics,
  PERF_METRICS,
  type PerfMetricName,
} from "@/lib/db/perf";
import MarginRow from "@/components/coach-ds/MarginRow";
import { Empty, Intro, Page, Section } from "@/components/page-kit/Section";
import styles from "./perf.module.css";
import PerfCharts, { type PerfChartSeries } from "./PerfCharts";

export const dynamic = "force-dynamic";

type MetricMeta = {
  unit: "ms" | "";
  good: number;
  poor: number;
  desc: string;
};

// Google Web Vitals thresholds (p75 good / poor boundaries).
const META: Record<PerfMetricName, MetricMeta> = {
  LCP: { unit: "ms", good: 2500, poor: 4000, desc: "Largest Contentful Paint" },
  INP: { unit: "ms", good: 200, poor: 500, desc: "Interaction to Next Paint" },
  CLS: { unit: "", good: 0.1, poor: 0.25, desc: "Cumulative Layout Shift" },
  FCP: { unit: "ms", good: 1800, poor: 3000, desc: "First Contentful Paint" },
  TTFB: { unit: "ms", good: 800, poor: 1800, desc: "Time to First Byte" },
  FID: { unit: "ms", good: 100, poor: 300, desc: "First Input Delay" },
};

type Rating = "good" | "needs-improvement" | "poor";

function ratingOf(metric: PerfMetricName, value: number): Rating {
  const m = META[metric];
  if (value <= m.good) return "good";
  if (value > m.poor) return "poor";
  return "needs-improvement";
}

function formatValue(metric: PerfMetricName, value: number): string {
  if (META[metric].unit === "") return value.toFixed(3);
  if (value >= 1000) return `${(value / 1000).toFixed(2)}`;
  return `${Math.round(value)}`;
}

function valueUnit(metric: PerfMetricName, value: number): string {
  if (META[metric].unit === "") return "";
  return value >= 1000 ? "s" : "ms";
}

export default async function PerfPage() {
  const headerList = await headers();
  const { user } = await requireAuthOrSignin(
    new Request("http://localhost", { headers: headerList }),
  );

  const summary = getPerfSummary(user.id, 30);
  const summaryByMetric = new Map(summary.map((s) => [s.metric, s]));
  const recent = recentPerfMetrics(user.id, 50);

  const charts: PerfChartSeries[] = [];
  for (const metric of PERF_METRICS) {
    const s = summaryByMetric.get(metric);
    if (!s) continue;
    const points = getPerfDaily(user.id, metric, 30);
    if (points.length === 0) continue;
    charts.push({
      metric,
      unit: META[metric].unit,
      goodThreshold: META[metric].good,
      points: points.map((p) => ({ day: p.day.slice(5), p75: Number(p.p75.toFixed(META[metric].unit === "" ? 3 : 0)) })),
    });
  }

  const hasData = summary.length > 0;

  return (
    <Page testId="perf-page">
      <Intro>
        Core Web Vitals collected from your browser as you use the dashboard. The 75th percentile over the last 30
        days, lower is better.
      </Intro>

      {!hasData ? (
        <Empty title="No samples yet">
          Web Vitals are recorded on page loads and interactions. Browse a few pages, then refresh this one to see
          data.
        </Empty>
      ) : (
        <>
          <Section title="Web Vitals" quiet="75th percentile, last 30 days">
            <div aria-label="Web Vitals (p75)" role="group">
              {PERF_METRICS.map((metric) => {
                const s = summaryByMetric.get(metric);
                if (!s) return null;
                const rating = ratingOf(metric, s.p75);
                return (
                  <MarginRow
                    key={metric}
                    figure={{ value: formatValue(metric, s.p75), unit: valueUnit(metric, s.p75) || undefined }}
                    label={`${metric}, ${META[metric].desc}`}
                    note={`${rating.replace("-", " ")}, ${s.count} samples`}
                    emphasized={rating === "poor"}
                  />
                );
              })}
            </div>
          </Section>

          <PerfCharts charts={charts} />

          <Section title="Recent samples" quiet={`latest ${recent.length}`}>
            <div className={styles.tableWrap}>
              <table className={styles.table}>
                <thead>
                  <tr>
                    <th>Time</th>
                    <th>Metric</th>
                    <th>Value</th>
                    <th>Rating</th>
                    <th>Path</th>
                  </tr>
                </thead>
                <tbody>
                  {recent.map((r) => {
                    const m = r.metric as PerfMetricName;
                    const known = m in META;
                    return (
                      <tr key={r.id}>
                        <td className={styles.quiet}>{r.created_at.slice(5, 16).replace("T", " ")}</td>
                        <td>{r.metric}</td>
                        <td>{known ? formatValue(m, r.value) + valueUnit(m, r.value) : r.value}</td>
                        <td className={r.rating === "poor" ? styles.strong : undefined}>
                          {r.rating ? r.rating.replace("-", " ") : "—"}
                        </td>
                        <td className={styles.quiet}>{r.path ?? "—"}</td>
                      </tr>
                    );
                  })}
                </tbody>
              </table>
            </div>
          </Section>
        </>
      )}
    </Page>
  );
}
