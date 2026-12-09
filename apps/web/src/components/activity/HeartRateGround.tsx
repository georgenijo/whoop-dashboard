"use client";

import type { ProfileSample } from "@/lib/activity/run-geometry";
import { SCALE_PADDING_ABOVE, SCALE_PADDING_BELOW } from "@/lib/coach-ds/landform-shape";
import { ElevationEdge, PaceRuler, plateInset, useSize, ZoneLine, type ChartPoint } from "./plate-parts";
import type { PlateModel } from "./RoutePlate";
import styles from "./run.module.css";

/** The ground is at least this thick at the lowest heart rate. */
const FLOOR = 58;
const LABEL_HEIGHT = 20;

/**
 * Where the average's label goes: above or below the dotted line, at the left
 * or right text edge, whichever corner the heart-rate line stays out of.
 */
export function labelSpot(
  label: string,
  line: readonly ChartPoint[],
  ruleY: number,
  leading: number,
  trailing: number,
): { width: number; trailing: boolean; y: number } {
  const width = label.length * 7.6 + 8;
  const candidates = [
    { trailing: false, y: ruleY - 22 },
    { trailing: true, y: ruleY - 22 },
    { trailing: false, y: ruleY + 4 },
    { trailing: true, y: ruleY + 4 },
  ];
  for (const c of candidates) {
    const x0 = c.trailing ? trailing - width : leading;
    const left = x0 - 6;
    const right = left + width + 12;
    const top = c.y - 4;
    const bottom = top + LABEL_HEIGHT + 8;
    if (!line.some((p) => p.x >= left && p.x <= right && p.y >= top && p.y <= bottom)) return { width, trailing: c.trailing, y: c.y };
  }
  return { width, trailing: false, y: candidates[0].y };
}

/**
 * The ground of a session with no route: the heart-rate curve filled with
 * `ground`, a band along the bottom of the left page. The line keeps its zone
 * colors; the average is the dotted rule. The curve runs between the text edges
 * and bleeds flat to both sides of the frame, and the elevation and pace of
 * each mile follow when the run has them.
 */
export default function HeartRateGround({ model }: { model: PlateModel }) {
  const [size, measure] = useSize();
  const { width, height } = size;
  const leading = plateInset(width);
  const trailing = width - leading;
  const samples = model.profile.heartRate;
  const maxHr = model.maxHr;
  const hasRuler = model.splitEdges.length > 0;
  // The pace ruler needs its own band under the curve.
  const ruler = hasRuler ? 56 : 0;

  let body = null;
  if (width > 0 && height > 0 && maxHr != null && samples.length >= 2) {
    const values = [...samples.map((s) => s.value), ...(model.averageHr != null ? [model.averageHr] : [])];
    const rawLow = Math.min(...values);
    const rawHigh = Math.max(Math.max(...values), rawLow + 1);
    const low = rawLow - (rawHigh - rawLow) * SCALE_PADDING_BELOW;
    const high = rawHigh + (rawHigh - rawLow) * SCALE_PADDING_ABOVE;
    const bottomEdge = height - ruler;
    const band = bottomEdge - 10;
    const y = (v: number) => bottomEdge - (FLOOR + ((v - low) / (high - low)) * (band - FLOOR));
    const plot = trailing - leading;
    const point = (s: ProfileSample): ChartPoint => ({ x: leading + s.x * plot, y: y(s.value) });
    const line = samples.map(point);
    const area = `M0 ${height} L0 ${line[0].y} ${line.map((p) => `L${p.x.toFixed(1)} ${p.y.toFixed(1)}`).join(" ")} L${width} ${line[line.length - 1].y} L${width} ${height} Z`;
    const ruleY = model.averageHr != null ? y(model.averageHr) : null;
    const spot = ruleY !== null && model.averageHrLabel ? labelSpot(model.averageHrLabel, line, ruleY, leading, trailing) : null;
    body = (
      <svg
        className={styles.groundSvg}
        width={width}
        height={height}
        viewBox={`0 0 ${width} ${height}`}
        role="img"
        aria-label={model.averageHrLabel ? `Heart rate. ${model.averageHrLabel}` : "Heart rate"}
      >
        <path d={area} fill="var(--ground)" />
        <ZoneLine samples={samples} point={point} maxHr={maxHr} />
        {ruleY !== null ? (
          <line x1={0} x2={width} y1={ruleY} y2={ruleY} stroke="var(--ink-3)" strokeWidth={1.5} strokeLinecap="round" strokeDasharray="0.1 6" />
        ) : null}
        {spot && model.averageHrLabel ? (
          <text
            x={spot.trailing ? trailing : leading}
            y={spot.y + 14}
            textAnchor={spot.trailing ? "end" : "start"}
            fill="var(--ink-2)"
            className={styles.chartLabel}
          >
            {model.averageHrLabel}
          </text>
        ) : null}
        {hasRuler ? (
          <>
            <ElevationEdge
              samples={model.profile.altitude}
              climbLabel={null}
              width={width}
              height={height}
              base={bottomEdge}
              band={0}
              leading={leading}
              trailing={trailing}
            />
            <PaceRuler
              edges={model.splitEdges}
              labels={model.splitPaceLabels}
              unit={model.paceUnit}
              leading={leading}
              trailing={trailing}
              top={bottomEdge}
              height={height}
            />
          </>
        ) : null}
      </svg>
    );
  }
  return (
    <div ref={measure} className={styles.heartRateGround} data-testid="heart-rate-ground">
      {body}
    </div>
  );
}
