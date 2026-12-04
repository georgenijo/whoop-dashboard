import type { ReactNode } from "react";
import { hasRunExtras, type GarminRunExtras } from "@/lib/garmin/run-metrics";
import { feelLabel, type GarminSessionEffort } from "@/lib/garmin/streams";

// Per-run metrics that Garmin reports beyond pace / HR / cadence: training
// effect and load, stride, fastest splits, moving vs elapsed time, Body Battery
// and sweat-loss estimates, the run's VO2 max, and the feel / RPE the athlete
// entered on the watch. Every item is optional: a missing value hides its cell,
// and a run with none of them renders nothing at all.

function clock(sec: number): string {
  const total = Math.round(sec);
  const h = Math.floor(total / 3600);
  const m = Math.floor((total % 3600) / 60);
  const s = total % 60;
  return h > 0
    ? `${h}:${String(m).padStart(2, "0")}:${String(s).padStart(2, "0")}`
    : `${m}:${String(s).padStart(2, "0")}`;
}

type Item = { key: string; label: string; value: ReactNode; sub?: string; wide?: boolean };

function Unit({ children }: { children: string }) {
  return <span className="u">{children}</span>;
}

export function buildRunMetricItems(
  e: GarminRunExtras,
  session: GarminSessionEffort | null,
): Item[] {
  const items: Item[] = [];

  if (e.aerobic_te != null) {
    items.push({
      key: "aerobic_te",
      label: "Aerobic effect",
      value: e.aerobic_te.toFixed(1),
      sub: [e.te_label, e.aerobic_te_message].filter(Boolean).join(" · ") || undefined,
      wide: e.aerobic_te_message != null,
    });
  }
  if (e.anaerobic_te != null) {
    items.push({
      key: "anaerobic_te",
      label: "Anaerobic effect",
      value: e.anaerobic_te.toFixed(1),
      sub: e.anaerobic_te_message ?? undefined,
      wide: e.anaerobic_te_message != null,
    });
  }
  if (e.training_load != null) {
    items.push({
      key: "training_load",
      label: "Training load",
      value: Math.round(e.training_load).toLocaleString("en-US"),
      sub: "Garmin's model, not Whoop strain",
    });
  }
  if (session?.feel != null) {
    const label = feelLabel(session.feel);
    items.push({
      key: "feel",
      label: "Feel",
      value: label ?? String(session.feel),
      sub: `${session.feel}/100 · your rating`,
    });
  }
  if (session?.rpe != null) {
    items.push({
      key: "rpe",
      label: "Perceived effort",
      value: (
        <>
          {Number.isInteger(session.rpe) ? session.rpe : session.rpe.toFixed(1)}
          <Unit>/10</Unit>
        </>
      ),
      sub: "RPE · your rating",
    });
  }
  if (e.moving_duration_s != null) {
    const elapsed =
      e.elapsed_duration_s != null && e.elapsed_duration_s - e.moving_duration_s >= 30
        ? `${clock(e.elapsed_duration_s)} elapsed`
        : undefined;
    items.push({ key: "moving", label: "Moving time", value: clock(e.moving_duration_s), sub: elapsed });
  }
  if (e.avg_stride_length_cm != null) {
    items.push({
      key: "stride",
      label: "Stride length",
      value: (
        <>
          {e.avg_stride_length_cm.toFixed(1)}
          <Unit>cm</Unit>
        </>
      ),
      sub: "average",
    });
  }
  if (e.steps != null) {
    items.push({ key: "steps", label: "Steps", value: Math.round(e.steps).toLocaleString("en-US") });
  }
  const fastest: [string, string, number | null][] = [
    ["fastest_1k", "Fastest 1 km", e.fastest_1k_s],
    ["fastest_mile", "Fastest mile", e.fastest_mile_s],
    ["fastest_5k", "Fastest 5 km", e.fastest_5k_s],
  ];
  for (const [key, label, sec] of fastest) {
    if (sec != null) items.push({ key, label, value: clock(sec) });
  }
  if (e.body_battery_delta != null) {
    const d = Math.round(e.body_battery_delta);
    items.push({
      key: "body_battery",
      label: "Body Battery",
      value: d > 0 ? `+${d}` : d < 0 ? `−${Math.abs(d)}` : "0",
      sub: "change over the run",
    });
  }
  if (e.water_ml != null) {
    items.push({
      key: "water",
      label: "Fluid loss",
      value: (
        <>
          {Math.round(e.water_ml).toLocaleString("en-US")}
          <Unit>ml</Unit>
        </>
      ),
      sub: "estimated sweat loss",
    });
  }
  if (e.vo2max != null) {
    items.push({
      key: "vo2max",
      label: "Run VO2 max",
      value: Number.isInteger(e.vo2max) ? String(e.vo2max) : e.vo2max.toFixed(1),
      sub: "Garmin estimate",
    });
  }
  return items;
}

export default function GarminRunMetricsCard({
  extras,
  session,
}: {
  extras: GarminRunExtras;
  session: GarminSessionEffort | null;
}) {
  if (!hasRunExtras(extras) && !session) return null;
  const items = buildRunMetricItems(extras, session);
  if (items.length === 0) return null;
  return (
    <section className="card" data-testid="garmin-run-metrics">
      <div className="card-head">
        <div>
          <div className="card-title">
            <span className="dot" style={{ background: "#00aaff", color: "#00aaff" }} />
            Run metrics
          </div>
          <div className="card-sub" style={{ marginTop: 4 }}>
            Garmin
          </div>
        </div>
      </div>
      <div className="gmetrics">
        {items.map((it) => (
          <div className={it.wide ? "gmetric wide" : "gmetric"} key={it.key} data-metric={it.key}>
            <span className="lbl">{it.label}</span>
            <span className="val">{it.value}</span>
            {it.sub ? <span className="sub">{it.sub}</span> : null}
          </div>
        ))}
      </div>
    </section>
  );
}
