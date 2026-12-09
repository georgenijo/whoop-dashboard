"use client";

import { useCallback, useState } from "react";
import { zoneOf, type ProfileSample } from "@/lib/activity/run-geometry";
import styles from "./run.module.css";

/** The measured width and height of an element; 0 until it has been laid out. */
export function useSize(): [{ width: number; height: number }, (el: HTMLElement | null) => void] {
  const [size, setSize] = useState({ width: 0, height: 0 });
  const ref = useCallback((el: HTMLElement | null) => {
    if (!el || typeof ResizeObserver === "undefined") return;
    const observer = new ResizeObserver((entries) => {
      const box = entries[0]?.contentRect;
      if (box) setSize({ width: Math.round(box.width), height: Math.round(box.height) });
    });
    observer.observe(el);
    return () => observer.disconnect();
  }, []);
  return [size, ref];
}

/** The text inset of a plate of this width: the pane's own, so the charts' labels sit under the title. */
export function plateInset(width: number): number {
  return width >= 700 ? 48 : width >= 480 ? 32 : 24;
}

export const zoneColor = (zone: number): string => `var(--zone-${Math.min(5, Math.max(1, zone))})`;

export type ChartPoint = { x: number; y: number };

/**
 * A line cut into stretches of one zone, each drawn in the zone's color, so the
 * heart-rate line keeps its zone colors where it crosses a floor.
 */
export function ZoneLine({
  samples,
  point,
  maxHr,
  strokeWidth = 2.5,
}: {
  samples: readonly ProfileSample[];
  point: (s: ProfileSample) => ChartPoint;
  maxHr: number;
  strokeWidth?: number;
}) {
  const runs: { zone: number; points: ChartPoint[] }[] = [];
  let zone = zoneOf(samples[0].value, maxHr);
  let run: ChartPoint[] = [];
  for (const sample of samples) {
    const next = zoneOf(sample.value, maxHr);
    const p = point(sample);
    if (next !== zone) {
      run.push(p);
      if (run.length >= 2) runs.push({ zone, points: run });
      run = [];
      zone = next;
    }
    run.push(p);
  }
  if (run.length >= 2) runs.push({ zone, points: run });
  return (
    <g fill="none" strokeWidth={strokeWidth} strokeLinecap="round" strokeLinejoin="round">
      {runs.map((r, i) => (
        <polyline key={i} points={r.points.map((p) => `${p.x.toFixed(1)},${p.y.toFixed(1)}`).join(" ")} stroke={zoneColor(r.zone)} />
      ))}
    </g>
  );
}

const DOTTED = { strokeWidth: 1.5, strokeLinecap: "round" as const, strokeDasharray: "0.1 6" };

/**
 * The heart-rate line in zone colors against the dotted average. The plot runs
 * between the text edges; the average rule bleeds across the plate.
 */
export function HeartRateChart({
  samples,
  maxHr,
  averageHr,
  averageLabel,
  width,
  leading,
  trailing,
  top,
  bottom,
}: {
  samples: readonly ProfileSample[];
  maxHr: number;
  averageHr: number | null;
  averageLabel: string | null;
  width: number;
  leading: number;
  trailing: number;
  top: number;
  bottom: number;
}) {
  const values = [...samples.map((s) => s.value), ...(averageHr != null ? [averageHr] : [])];
  const low = Math.min(...values);
  const high = Math.max(Math.max(...values), low + 1);
  const plot = trailing - leading;
  const y = (v: number) => bottom - ((v - low) / (high - low)) * (bottom - top);
  const point = (s: ProfileSample): ChartPoint => ({ x: leading + s.x * plot, y: y(s.value) });
  const ruleY = averageHr != null ? y(averageHr) : null;
  return (
    <g>
      <ZoneLine samples={samples} point={point} maxHr={maxHr} />
      {ruleY !== null ? (
        <>
          <line x1={0} x2={width} y1={ruleY} y2={ruleY} stroke="var(--ink-3)" {...DOTTED} />
          {averageLabel ? (
            <text
              x={trailing}
              y={ruleY + 22}
              textAnchor="end"
              fill="var(--ink-2)"
              className={styles.chartLabel}
            >
              {averageLabel}
            </text>
          ) : null}
        </>
      ) : null}
    </g>
  );
}

/**
 * The plate's lower edge: the elevation profile, canvas-colored below, so the
 * ground ends in the shape of the hills the run climbed.
 */
export function ElevationEdge({
  samples,
  climbLabel,
  width,
  height,
  base,
  band,
  leading,
  trailing,
}: {
  samples: readonly ProfileSample[];
  climbLabel: string | null;
  width: number;
  height: number;
  base: number;
  band: number;
  leading: number;
  trailing: number;
}) {
  let d = `M0 ${height}`;
  if (samples.length >= 2) {
    const lo = Math.min(...samples.map((s) => s.value));
    const hi = Math.max(Math.max(...samples.map((s) => s.value)), lo + 1);
    const plot = trailing - leading;
    d += ` L0 ${base - 2}`;
    for (const s of samples) {
      d += ` L${(leading + s.x * plot).toFixed(1)} ${(base - 2 - ((s.value - lo) / (hi - lo)) * band).toFixed(1)}`;
    }
    d += ` L${width} ${base - 2}`;
  } else {
    d += ` L0 ${base} L${width} ${base}`;
  }
  d += ` L${width} ${height} Z`;
  return (
    <g>
      <path d={d} fill="var(--canvas)" />
      {climbLabel ? (
        <text x={trailing} y={base - band - 12} textAnchor="end" fill="var(--ink-2)" className={styles.chartLabel}>
          {climbLabel}
        </text>
      ) : null}
    </g>
  );
}

/** The first mile carries its unit ("13:31 /mi") when it is at least this wide. */
const UNIT_THRESHOLD = 62;

/** The pace of each mile, under the edge, between dotted ticks. */
export function PaceRuler({
  edges,
  labels,
  unit,
  leading,
  trailing,
  top,
  height,
}: {
  edges: readonly number[];
  labels: readonly string[];
  unit: string;
  leading: number;
  trailing: number;
  top: number;
  height: number;
}) {
  if (edges.length === 0) return null;
  const width = trailing - leading;
  const narrow = edges[0] * width < UNIT_THRESHOLD;
  return (
    <g>
      {edges.map((edge, i) => {
        const x = leading + edge * width;
        return <line key={i} x1={x} x2={x} y1={top + 2} y2={height} stroke="var(--ink-3)" {...{ ...DOTTED, strokeDasharray: "0.1 5" }} />;
      })}
      {labels.map((label, i) => {
        const from = i === 0 ? 0 : edges[i - 1];
        const x = leading + from * width + (i === 0 ? 0 : 12);
        return (
          <text key={i} x={x} y={top + 30} fill="var(--ink-2)" className={styles.chartLabel}>
            {i === 0 && !narrow ? `${label} ${unit}` : label}
          </text>
        );
      })}
    </g>
  );
}
