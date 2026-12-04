"use client";

import { CartesianGrid, Line, LineChart, ResponsiveContainer, Tooltip, XAxis, YAxis } from "recharts";

// Garmin VO2 max (est.) over time. Garmin derives it from outdoor runs (and
// rides, when it has the data), so it moves in small steps after qualifying
// sessions: a line, not bars. Running is the headline series; cycling is drawn
// only when Garmin reports one.

export type Vo2MaxRow = { date: string; sport: string; vo2max: number };

const SPORT_STYLE: Record<string, { label: string; color: string }> = {
  running: { label: "Running", color: "#00aaff" },
  cycling: { label: "Cycling", color: "#ffaa00" },
};

const AXIS_TICK = { fill: "var(--fg-3)", fontSize: 10, fontFamily: "var(--font-mono)" };
const TOOLTIP_STYLE = {
  background: "rgba(12,12,18,0.92)",
  border: "1px solid rgba(255,255,255,0.1)",
  borderRadius: 8,
  fontFamily: "var(--font-mono)",
  fontSize: 11,
};

function dayLabel(iso: string): string {
  return new Date(`${iso}T00:00:00Z`).toLocaleDateString("en-US", {
    month: "short",
    day: "numeric",
    timeZone: "UTC",
  });
}

function fmt(v: number): string {
  return v.toFixed(1);
}

/** Rows folded to one point per date with a column per sport. */
export function pivotVo2Rows(rows: Vo2MaxRow[]): {
  data: Record<string, number | string>[];
  sports: string[];
} {
  const sports: string[] = [];
  const byDate = new Map<string, Record<string, number | string>>();
  for (const r of rows) {
    if (!sports.includes(r.sport)) sports.push(r.sport);
    const point = byDate.get(r.date) ?? { date: r.date };
    point[r.sport] = r.vo2max;
    byDate.set(r.date, point);
  }
  const data = [...byDate.values()].sort((a, b) => String(a.date).localeCompare(String(b.date)));
  // Running first: it is the headline series.
  sports.sort((a, b) => (a === "running" ? -1 : b === "running" ? 1 : a.localeCompare(b)));
  return { data, sports };
}

export default function Vo2MaxTrendCard({ rows, rangeLabel }: { rows: Vo2MaxRow[]; rangeLabel: string }) {
  if (rows.length === 0) return null;
  const { data, sports } = pivotVo2Rows(rows);
  const head = sports[0];
  const headRows = rows.filter((r) => r.sport === head);
  const latest = headRows[headRows.length - 1];
  const first = headRows[0];
  const delta = headRows.length > 1 ? latest.vo2max - first.vo2max : null;
  const values = rows.map((r) => r.vo2max);
  const lo = Math.floor(Math.min(...values) - 1);
  // Span rounded up to a multiple of 4 so the five y ticks land on whole numbers.
  const hi = lo + Math.ceil((Math.ceil(Math.max(...values) + 1) - lo) / 4) * 4;

  return (
    <section className="card" data-testid="vo2max-card">
      <div className="card-head">
        <div>
          <div className="card-title">
            <span className="dot" style={{ background: "#00aaff", color: "#00aaff" }} />
            Garmin VO2 max (est.)
          </div>
          <div className="card-sub" style={{ marginTop: 4 }}>
            {rangeLabel} · ml/kg/min · {SPORT_STYLE[head]?.label ?? head}
          </div>
        </div>
        <div style={{ textAlign: "right" }}>
          <div className="tnum" style={{ fontFamily: "var(--font-display)", fontSize: 24, fontWeight: 600 }}>
            {fmt(latest.vo2max)}
          </div>
          <div className="card-sub">
            {dayLabel(latest.date)}
            {delta != null ? ` · ${delta >= 0 ? "+" : "−"}${fmt(Math.abs(delta))} over range` : ""}
          </div>
        </div>
      </div>
      <div className="vo2-plot">
        <ResponsiveContainer width="100%" height="100%">
          <LineChart data={data} margin={{ top: 6, right: 8, bottom: 0, left: 0 }}>
            <CartesianGrid stroke="rgba(255,255,255,0.05)" vertical={false} />
            <XAxis
              dataKey="date"
              tick={AXIS_TICK}
              axisLine={{ stroke: "rgba(255,255,255,0.06)" }}
              tickLine={false}
              tickFormatter={dayLabel}
              minTickGap={40}
            />
            <YAxis
              width={34}
              domain={[lo, hi]}
              tick={AXIS_TICK}
              axisLine={false}
              tickLine={false}
              tickCount={5}
              allowDecimals={false}
            />
            <Tooltip
              contentStyle={TOOLTIP_STYLE}
              labelFormatter={(d) => dayLabel(String(d))}
              formatter={(v, name) => [fmt(Number(v)), SPORT_STYLE[String(name)]?.label ?? String(name)]}
            />
            {sports.map((sport) => (
              <Line
                key={sport}
                type="monotone"
                dataKey={sport}
                stroke={SPORT_STYLE[sport]?.color ?? "#7b61ff"}
                strokeWidth={1.8}
                dot={data.length < 40 ? { r: 2 } : false}
                connectNulls
                isAnimationActive={false}
              />
            ))}
          </LineChart>
        </ResponsiveContainer>
      </div>
      <div className="vo2-note">
        Garmin&apos;s estimate, derived from outdoor runs. It changes in small steps after qualifying
        sessions and is not a lab test.
      </div>
    </section>
  );
}
