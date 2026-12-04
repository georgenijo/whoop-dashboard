"use client";

import { Area, AreaChart, Line, LineChart, ResponsiveContainer, Tooltip, XAxis, YAxis } from "recharts";
import { paceFromSpeed, type GarminSeries } from "@/lib/garmin/streams";

// Small per-channel charts (pace, elevation, cadence, power) from the Garmin
// series, sharing one elapsed-time axis. Heart rate has its own card above.

type Point = {
  t: number;
  pace: number | null;
  alt: number | null;
  cad: number | null;
  pwr: number | null;
  /** centimetres per step */
  stride: number | null;
  distKm: number | null;
};

/** Trailing mean of speed over ~30 s, so pace is readable at 5 s resolution. */
const PACE_SMOOTH_SEC = 30;

export function buildPoints(series: GarminSeries): Point[] {
  const { step_sec: step, speed } = series;
  const n = (series.hr ?? series.speed ?? series.alt ?? series.cad ?? series.pwr ?? series.dist ?? series.stride ?? [])
    .length;
  const win = Math.max(1, Math.round(PACE_SMOOTH_SEC / step));
  const pts: Point[] = [];
  for (let i = 0; i < n; i++) {
    let pace: number | null = null;
    if (speed) {
      let sum = 0;
      let cnt = 0;
      for (let j = Math.max(0, i - win + 1); j <= i; j++) {
        const v = speed[j];
        if (v != null) {
          sum += v;
          cnt += 1;
        }
      }
      pace = cnt > 0 ? paceFromSpeed(sum / cnt) : null;
    }
    pts.push({
      t: i * step,
      pace,
      alt: series.alt?.[i] ?? null,
      cad: series.cad?.[i] ?? null,
      pwr: series.pwr?.[i] ?? null,
      // FIT records step length in millimetres; the chart reads centimetres.
      stride: series.stride?.[i] != null ? (series.stride[i] as number) / 10 : null,
      distKm: series.dist?.[i] != null ? (series.dist[i] as number) / 1000 : null,
    });
  }
  return pts;
}

function clock(sec: number): string {
  const m = Math.round(sec / 60);
  return `${Math.floor(m / 60)}:${String(m % 60).padStart(2, "0")}`;
}

function paceLabel(secPerKm: number): string {
  const total = Math.round(secPerKm);
  return `${Math.floor(total / 60)}:${String(total % 60).padStart(2, "0")}`;
}

function percentile(sorted: number[], p: number): number {
  return sorted[Math.min(sorted.length - 1, Math.max(0, Math.floor(p * (sorted.length - 1))))];
}

const AXIS_TICK = { fill: "var(--fg-3)", fontSize: 10, fontFamily: "var(--font-mono)" };
const AXIS_LINE = { stroke: "rgba(255,255,255,0.06)" };
const TOOLTIP_STYLE = {
  background: "rgba(12,12,18,0.92)",
  border: "1px solid rgba(255,255,255,0.1)",
  borderRadius: 8,
  fontFamily: "var(--font-mono)",
  fontSize: 11,
};

type ChannelDef = {
  key: "pace" | "alt" | "cad" | "stride" | "pwr";
  title: string;
  unit: string;
  color: string;
  format: (v: number) => string;
  area?: boolean;
  /** Higher pace value = slower, so the axis is flipped (faster on top). */
  reversed?: boolean;
};

const CHANNELS: ChannelDef[] = [
  { key: "pace", title: "Pace", unit: "/km", color: "#7b61ff", format: paceLabel, reversed: true },
  { key: "alt", title: "Elevation", unit: "m", color: "#00d4aa", format: (v) => `${Math.round(v)}`, area: true },
  { key: "cad", title: "Cadence", unit: "spm", color: "#4db8f0", format: (v) => `${Math.round(v)}` },
  { key: "stride", title: "Stride length", unit: "cm", color: "#b48cff", format: (v) => v.toFixed(0) },
  { key: "pwr", title: "Power", unit: "W", color: "#ffaa00", format: (v) => `${Math.round(v)}` },
];

function MiniChart({ def, points }: { def: ChannelDef; points: Point[] }) {
  const values = points.map((p) => p[def.key]).filter((v): v is number => v != null);
  if (values.length < 2) return null;
  const sorted = [...values].sort((a, b) => a - b);
  // A flat-zero channel is a sensor that was never there (a watch without a
  // power meter reports 0 W), not data worth a chart.
  if (sorted[sorted.length - 1] <= 0) return null;
  // Pace spikes (a stop, a walk break) would flatten the whole run: clip the
  // axis to the 3rd..97th percentile and clamp the data into it.
  const clip = def.key === "pace" || def.key === "cad" || def.key === "stride";
  const lo = clip ? percentile(sorted, 0.03) : sorted[0];
  const hi = clip ? percentile(sorted, 0.97) : sorted[sorted.length - 1];
  const pad = Math.max((hi - lo) * 0.08, def.key === "alt" ? 2 : 1);
  const domain: [number, number] = [Math.max(0, Math.floor(lo - pad)), Math.ceil(hi + pad)];
  const data = points.map((p) => {
    const v = p[def.key];
    return { ...p, [def.key]: v == null ? null : Math.min(domain[1], Math.max(domain[0], v)) };
  });
  const avg = values.reduce((s, v) => s + v, 0) / values.length;

  const axes = (
    <>
      <XAxis
        dataKey="t"
        type="number"
        domain={[0, "dataMax"]}
        tick={AXIS_TICK}
        axisLine={AXIS_LINE}
        tickLine={false}
        tickFormatter={clock}
        minTickGap={32}
      />
      <YAxis
        width={38}
        domain={domain}
        reversed={def.reversed}
        allowDataOverflow
        tick={AXIS_TICK}
        axisLine={false}
        tickLine={false}
        tickCount={4}
        tickFormatter={(v: number) => def.format(v)}
      />
      <Tooltip
        contentStyle={TOOLTIP_STYLE}
        labelFormatter={(t) => clock(Number(t))}
        formatter={(v) => [`${def.format(Number(v))} ${def.unit}`, def.title]}
      />
    </>
  );
  const margin = { top: 6, right: 8, bottom: 0, left: 0 };

  return (
    <div className="gstream">
      <div className="gstream-head">
        <span className="gstream-title">
          <i style={{ background: def.color }} />
          {def.title}
        </span>
        <span className="gstream-avg">
          avg <b>{def.format(avg)}</b> {def.unit}
        </span>
      </div>
      <div className="gstream-plot">
        <ResponsiveContainer width="100%" height="100%">
          {def.area ? (
            <AreaChart data={data} margin={margin} syncId="garmin-streams">
              {axes}
              <Area
                type="monotone"
                dataKey={def.key}
                stroke={def.color}
                strokeWidth={1.6}
                fill={def.color}
                fillOpacity={0.18}
                dot={false}
                isAnimationActive={false}
                connectNulls={false}
              />
            </AreaChart>
          ) : (
            <LineChart data={data} margin={margin} syncId="garmin-streams">
              {axes}
              <Line
                type="monotone"
                dataKey={def.key}
                stroke={def.color}
                strokeWidth={1.6}
                dot={false}
                isAnimationActive={false}
                connectNulls={false}
              />
            </LineChart>
          )}
        </ResponsiveContainer>
      </div>
    </div>
  );
}

export default function GarminStreamCharts({ series }: { series: GarminSeries }) {
  const points = buildPoints(series);
  const shown = CHANNELS.filter((c) => points.some((p) => (p[c.key] ?? 0) > 0));
  if (shown.length === 0) return null;
  return (
    <section className="card">
      <div className="card-head">
        <div>
          <div className="card-title">
            <span className="dot" style={{ background: "#7b61ff", color: "#7b61ff" }} />
            Pace &amp; Elevation
          </div>
          <div className="card-sub" style={{ marginTop: 4 }}>
            Garmin · {points.length.toLocaleString()} points
          </div>
        </div>
      </div>
      {shown.map((def) => (
        <MiniChart key={def.key} def={def} points={points} />
      ))}
    </section>
  );
}
