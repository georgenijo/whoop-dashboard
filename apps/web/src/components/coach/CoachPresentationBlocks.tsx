"use client";

import { memo, useState } from "react";
import Link from "next/link";
import { ChevronRight } from "lucide-react";
import type {
  CoachPresentationBlock,
  ComparisonBlock,
  MetricStripBlock,
} from "@/lib/coach/presentation";
import MarginRow from "@/components/coach-ds/MarginRow";
import CoachChartCard from "./CoachChartCard";
import { formatBlockNumber as number } from "./CoachChartParts";

type Metric = MetricStripBlock["metrics"][number];

/** The one comparison item that is unambiguously this metric (same label, unit and current value). */
function comparisonMatch(metric: Metric, comparison?: ComparisonBlock): ComparisonBlock["items"][number] | undefined {
  if (metric.value === null || !comparison) return undefined;
  const matches = comparison.items.filter((item) =>
    item.label === metric.label && item.unit === metric.unit && item.current === metric.value,
  );
  return matches.length === 1 ? matches[0] : undefined;
}

/**
 * Whether the label already says the unit: "Green days" with unit "days".
 * Showing it after the figure too reads "8 of 31 days Green days".
 */
export function labelCarriesUnit(label: string, unit: string): boolean {
  const u = unit.trim().toLowerCase();
  if (!u || !/^[a-z]/.test(u)) return false;
  const words = label.toLowerCase().replace(/\([^)]*\)/g, " ").trim().split(/\s+/);
  return words.at(-1) === u;
}

/** Key metrics as margin rows: the value in the margin, the label and what it is against beside it. */
function MetricRows({ metrics, comparison }: { metrics: MetricStripBlock["metrics"]; comparison?: ComparisonBlock }) {
  return (
    <div className="coach-rich-metrics">
      {metrics.map((metric) => {
        const match = comparisonMatch(metric, comparison);
        const baseline = match?.baseline != null ? match : undefined;
        const direction = baseline
          ? comparisonChange(baseline)
          : metric.value === null || metric.direction === "neutral"
            ? null
            : metric.direction === "up" ? "↑ Higher" : "↓ Lower";
        const baselineText = baseline && baseline.baseline !== null ? `Baseline ${number(baseline.baseline, baseline.unit)}` : null;
        const note = [direction, baselineText].filter(Boolean).join(", ") || (metric.value === null ? "Not available" : null);
        const showsUnit =
          metric.value !== null &&
          metric.unit &&
          !metric.display_value.toLowerCase().includes(metric.unit.toLowerCase()) &&
          !labelCarriesUnit(metric.label, metric.unit);
        return (
          <MarginRow
            key={metric.label}
            figure={metric.value === null ? { value: "—" } : { value: metric.display_value, unit: showsUnit ? metric.unit : undefined }}
            label={metric.label}
            note={note}
          />
        );
      })}
    </div>
  );
}

function comparisonChange(item: ComparisonBlock["items"][number]): string {
  if (item.current === null || item.baseline === null) return "Not available";
  const delta = item.current - item.baseline;
  if (!Number.isFinite(delta)) return "Not available";
  if (delta === 0) return "Unchanged";
  const magnitude = Math.abs(delta);
  const unit = item.unit === "%" ? (magnitude === 1 ? "pt" : "pts") : item.unit;
  const change = magnitude < 0.01 ? `<${number(0.01, unit)}` : number(Number(magnitude.toFixed(2)), unit);
  return `${delta > 0 ? "↑" : "↓"} ${change}`;
}

function changeClass(item: ComparisonBlock["items"][number]): string {
  if (item.current === null || item.baseline === null || item.current === item.baseline) return "is-flat";
  const tone = item.tone && item.tone !== "neutral" ? ` tone-${item.tone}` : "";
  return `${item.current > item.baseline ? "is-up" : "is-down"}${tone}`;
}

function Comparison({ block }: { block: ComparisonBlock }) {
  return (
    <details className="coach-rich-details coach-rich-comparison">
      <summary><ChevronRight size={16} aria-hidden="true" /><span>{block.title}</span><small>{block.items.length} {block.items.length === 1 ? "metric" : "metrics"}</small></summary>
      <div className="coach-rich-table-wrap">
        <table className="coach-rich-table">
          <caption className="sr-only">{block.title}</caption>
          <thead><tr><th scope="col">Metric</th><th scope="col">Current</th><th scope="col">Baseline</th><th scope="col">Change</th></tr></thead>
          <tbody>{block.items.map((item) => (
            <tr key={item.label}>
              <th scope="row">{item.label}</th>
              <td>{number(item.current, item.unit)}</td>
              <td>{number(item.baseline, item.unit)}</td>
              <td className={`coach-rich-change ${changeClass(item)}`}>{comparisonChange(item)}</td>
            </tr>
          ))}</tbody>
        </table>
      </div>
      {block.items.some((item) => item.unit === "%") ? <p className="coach-rich-table-note">Changes in percentages are shown in percentage points.</p> : null}
    </details>
  );
}

/** Distinct colors per series: its own metric color, unless an earlier series already took it. */
function SyncButton() {
  const [syncState, setSyncState] = useState<"idle" | "running" | "done" | "error">("idle");
  return (
    <button
      type="button"
      className={`coach-rich-sync is-${syncState}`}
      disabled={syncState === "running"}
      onClick={async () => {
        setSyncState("running");
        try {
          const response = await fetch("/api/sync", { method: "POST" });
          setSyncState(response.ok ? "done" : "error");
        } catch {
          setSyncState("error");
        }
      }}
    >
      {syncState === "running" ? "Syncing…" : syncState === "done" ? "Sync requested" : "Sync now"}
    </button>
  );
}

function RichBlock({ block, comparison }: { block: CoachPresentationBlock; comparison?: ComparisonBlock }) {
  if (block.type === "chart") return <CoachChartCard block={block} />;
  return (
    <section className={`coach-rich-block coach-rich-${block.type}`} aria-label={block.fallback}>
      {block.type === "metric_strip" ? (
        <>
          <MetricRows metrics={block.metrics.slice(0, 3)} comparison={comparison} />
          {block.metrics.length > 3 ? <details className="coach-rich-details coach-rich-extra-metrics"><summary><ChevronRight size={16} aria-hidden="true" /><span>View {block.metrics.length - 3} more {block.metrics.length === 4 ? "metric" : "metrics"}</span></summary><MetricRows metrics={block.metrics.slice(3)} comparison={comparison} /></details> : null}
        </>
      ) : block.type === "comparison" ? (
        <Comparison block={block} />
      ) : block.type === "action_plan" ? (
        <><h3>{block.title}</h3><div className="coach-rich-plan">{block.sections.map((section) => <div key={section.timeframe}><h4>{section.timeframe}</h4><ul>{section.items.map((item) => <li key={item}>{item}</li>)}</ul></div>)}</div></>
      ) : block.type === "data_freshness" ? (
        <><h3>Data freshness</h3>{block.sources.map((source) => <div className={`coach-rich-freshness status-${source.status.toLowerCase().replace(/[^a-z]+/g, "-")}`} key={source.source}><span>{source.source}</span><strong>{source.status}</strong><small>{source.last_available_date ?? "No data"}</small></div>)}{block.sync_available ? <SyncButton /> : null}</>
      ) : block.type === "workout_plan" ? (
        <><h3>{block.title}</h3>{block.date ? <p>{block.date}</p> : null}<ol>{block.exercises.map((exercise) => <li key={`${exercise.name}:${exercise.prescription}`}><strong>{exercise.name}</strong> — {exercise.prescription}{exercise.notes ? <small>{exercise.notes}</small> : null}</li>)}</ol><Link href="/plans">Open Plans</Link></>
      ) : (
        <details><summary>{block.title}</summary><p>{block.date_range}, {block.record_count} records, {block.missing_days} missing days</p><p>Sources: {block.sources.join(", ")}</p><ul>{block.points.map((point) => <li key={point}>{point}</li>)}</ul></details>
      )}
    </section>
  );
}

function CoachPresentationBlocks({ blocks }: { blocks: CoachPresentationBlock[] }) {
  if (blocks.length === 0) return null;
  const comparisons = blocks.filter((block) => block.type === "comparison");
  const comparison = comparisons.length === 1 ? comparisons[0] : undefined;
  // A comparison whose every item already sits beside its key metric (value,
  // change and baseline) would only repeat those rows in a table: drop it.
  const metrics = blocks.flatMap((block) => (block.type === "metric_strip" ? block.metrics : []));
  const comparisonShownInline =
    comparison !== undefined &&
    comparison.items.every((item) => metrics.some((metric) => comparisonMatch(metric, comparison) === item));
  const shown = comparisonShownInline ? blocks.filter((block) => block !== comparison) : blocks;
  return (
    <div className="coach-rich-blocks">
      {shown.map((block, index) => (
        <div className="coach-rich-enter" key={`${block.type}:${index}`}>
          <RichBlock block={block} comparison={comparison} />
        </div>
      ))}
    </div>
  );
}

// Every bubble re-renders per streamed token; finished messages keep the same
// `blocks` array, so a shallow memo stops their charts re-animating each time.
export default memo(CoachPresentationBlocks);
