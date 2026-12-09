"use client";

import { useCallback, useId, useRef, useState, type CSSProperties, type KeyboardEvent, type PointerEvent } from "react";
import {
  areaPath,
  averageLabelPlacement,
  makeLandformShape,
  nowPoint,
  ridgePoint,
  ridgeY,
  xOfUnit,
  Sigma,
  type Layout,
  type LandformShape,
  type Sample,
} from "@/lib/coach-ds/landform-shape";
import { readingAtX, readingNearestToUnit, type LandformReadings, type Reading } from "@/lib/coach-ds/landform-readings";
import styles from "./coach-ds.module.css";

/** What fills the ridge. Recovery states are fills only, never text. */
export type LandformFill = "high" | "moderate" | "low" | "run" | "ground";

const FILL: Record<LandformFill, string> = {
  high: "var(--state-high)",
  moderate: "var(--state-moderate)",
  low: "var(--state-low)",
  run: "var(--run)",
  ground: "var(--ground)",
};

/** Text drawn on the fill. State fills are light in both schemes, so their labels stay dark. */
const LABEL_ON_FILL: Record<LandformFill, string> = {
  high: "var(--on-state)",
  moderate: "var(--on-state)",
  low: "var(--on-state)",
  run: "rgb(255 255 255 / 0.9)",
  ground: "var(--ink-2)",
};

const RULE_ON_FILL: Record<LandformFill, string> = {
  high: "var(--on-state-rule)",
  moderate: "var(--on-state-rule)",
  low: "var(--on-state-rule)",
  run: "rgb(255 255 255 / 0.5)",
  ground: "var(--ink-3)",
};

/** A pane at least this wide gets the tall ground; narrower gets the folded one. */
export const WIDE_PANE = 900;
const CHART_LABEL_PX = 13;
const LABEL_HEIGHT = 16;
/** How far the start and end labels' tops sit above the bottom of the frame. */
const LABEL_INSET = 45;

/**
 * Chart labels are set in the system face at 13px medium; a measured width
 * would need the font to be loaded, so labels are placed with this estimate
 * (a little wide, so a label never touches the ridge it was moved away from).
 */
export function estimateLabelWidth(text: string): number {
  return Math.ceil(text.length * CHART_LABEL_PX * 0.56 + 2);
}

function estimateReadoutWidth(reading: Reading): number {
  const unit = reading.unitText ? reading.unitText.length * 8 + 2 : 0;
  return Math.ceil(reading.figure.length * 16.5 + unit + 8 + reading.title.length * 6.8);
}

export type LandformProps = {
  /** One reading per unit of the window; 0 is the oldest. */
  samples: readonly Sample[];
  /** Length of the window (30 for a month). */
  days: number;
  /** The value of the dotted line. */
  average?: number | null;
  /** "Average 57": placed above the dotted line. */
  averageLabel?: string | null;
  /** "Nov 8" and "Today". */
  startLabel?: string;
  endLabel?: string;
  fill?: LandformFill;
  /** Gaussian width in units of the series; `Sigma.exact` draws through every reading. */
  sigma?: number;
  /** The newest unit is still in progress: the ridge ramps to it. */
  partialLast?: boolean;
  /** Opts the ground into scrubbing: the reading for the day (or week) under a pointer. */
  readings?: LandformReadings;
  /** Holds the scrub on this unit with no pointer (renders and tests). */
  frozenUnit?: number;
  /** Puts the dot on this unit of a window of this many units instead of the newest. */
  mark?: { unit: number; days: number };
  /** False leaves the dot off (a marked week that is outside the window). */
  showsDot?: boolean;
  /** Text edges inside the frame, from its measured width. Defaults to an inset of 24 (phone) or 32. */
  edges?: (width: number) => { leading: number; trailing: number };
  /** Overrides the measured width (tests, renders). */
  width?: number;
  /** The tall ground of a wide pane or the short one of a phone; by default decided from the width. */
  size?: "wide" | "narrow";
  /** Thickness of ground at the top and bottom of the scale; see `Layout`. */
  band?: number;
  floor?: number;
  /** Height of the frame; defaults to the band plus room for labels above the ridge. */
  height?: number;
  /** Names the chart for assistive tech; defaults to the labels. */
  ariaLabel?: string;
  className?: string;
};

/**
 * The one distinctive shape on a screen: a smoothed, flat-filled area chart
 * that bleeds off the leading, trailing and bottom edges of its pane. A port of
 * `Landform.swift`. Reuse it for any series (recovery, weekly running distance,
 * anything else); only the fill changes.
 *
 * It carries a dotted average line with a small label, an ink dot marking "now"
 * (or the selected point) with a canvas ring, and start and end labels along
 * the bottom. On first appearance the ridge draws in; nothing loops afterwards,
 * and `prefers-reduced-motion` skips it. Hover, or touch and drag, reads the
 * raw value of the day under the pointer; the arrow keys do the same.
 */
export default function Landform({
  samples,
  days,
  average = null,
  averageLabel,
  startLabel,
  endLabel,
  fill = "ground",
  sigma = Sigma.month,
  partialLast = false,
  readings,
  frozenUnit,
  mark,
  showsDot = true,
  edges,
  width: widthProp,
  size,
  band: bandProp,
  floor: floorProp,
  height: heightProp,
  ariaLabel,
  className,
}: LandformProps) {
  const [measured, setMeasured] = useState(0);
  const measure = useCallback((el: HTMLDivElement | null) => {
    if (!el || typeof ResizeObserver === "undefined") return;
    const observer = new ResizeObserver((entries) => {
      const w = entries[0]?.contentRect.width ?? 0;
      setMeasured(Math.round(w));
    });
    observer.observe(el);
    return () => observer.disconnect();
  }, []);

  /** The unit under the pointer or key; `live` false while the readout fades out. */
  const [scrub, setScrub] = useState<{ unit: number; live: boolean } | null>(null);
  const pressed = useRef(false);
  const ids = useId().replace(/:/g, "");

  const width = widthProp ?? measured;
  const wide = size ? size === "wide" : width >= WIDE_PANE;
  const band = bandProp ?? (wide ? 218 : 155);
  const floor = floorProp ?? (wide ? 70 : 69);
  const height = heightProp ?? band + 56;
  const inset = wide ? 32 : 24;
  const { leading, trailing } = edges?.(width) ?? { leading: inset, trailing: width - inset };
  const layout: Layout = { width, height, startX: -24, nowX: trailing - 7, band, floor };
  const shape: LandformShape | null =
    width > 0 ? makeLandformShape(samples, days, average, layout, { sigma, partialLast }) : null;

  const active = frozenUnit ?? (scrub?.live ? scrub.unit : null);
  const interactive = Boolean(readings) && shape !== null && frozenUnit === undefined;

  function endScrub() {
    setScrub((s) => (s ? { ...s, live: false } : s));
  }

  function update(e: PointerEvent<HTMLDivElement>) {
    if (!shape || !readings) return;
    const box = e.currentTarget.getBoundingClientRect();
    const x = e.clientX - box.left;
    const y = e.clientY - box.top;
    // On the fill or a little above the ridge, so the page's text over the empty canvas stays the page's.
    if (y < ridgeY(shape, x) - 16) {
      endScrub();
      return;
    }
    const reading = readingAtX(readings, x, layout);
    if (reading) setScrub({ unit: reading.unit, live: true });
  }

  function onKeyDown(e: KeyboardEvent<HTMLDivElement>) {
    if (!readings || readings.readings.length === 0) return;
    const list = readings.readings;
    const current = scrub?.live ? list.findIndex((r) => r.unit === scrub.unit) : list.length;
    let next: number | null = null;
    if (e.key === "ArrowLeft") next = Math.max(0, Math.min(current, list.length) - 1);
    else if (e.key === "ArrowRight") next = Math.min(list.length - 1, current + 1);
    else if (e.key === "Home") next = 0;
    else if (e.key === "End") next = list.length - 1;
    else if (e.key === "Escape") {
      endScrub();
      return;
    } else return;
    e.preventDefault();
    setScrub({ unit: list[next].unit, live: true });
  }

  const summary =
    ariaLabel ??
    [averageLabel, startLabel ? `from ${startLabel}` : null, endLabel ? `to ${endLabel}` : null]
      .filter(Boolean)
      .join(", ");

  const rootClass = [styles.landform, interactive ? styles.landformInteractive : "", className ?? ""]
    .filter(Boolean)
    .join(" ");

  if (!shape) {
    // Too few readings, or not measured yet: the space is kept so nothing jumps.
    return <div ref={measure} className={rootClass} style={{ height }} />;
  }

  const now = nowPoint(shape);
  const dot = active !== null ? ridgePoint(shape, active, readings?.days ?? days) : mark ? ridgePoint(shape, mark.unit, mark.days) : now;
  const area = areaPath(shape);
  const shownUnit = active ?? scrub?.unit ?? null;
  const shownReading = readings && shownUnit !== null ? readingNearestToUnit(readings, shownUnit) : null;
  const labelTop = height - LABEL_INSET;

  const hairlineX = active !== null && readings ? xOfUnit(active, readings.days, layout) : null;
  const hairlineCrosses = (text: string, isTrailing: boolean) => {
    if (hairlineX === null) return false;
    const w = estimateLabelWidth(text);
    const lower = isTrailing ? trailing - w : leading;
    return hairlineX >= lower - 8 && hairlineX <= lower + w + 8;
  };

  let averageLabelView = null;
  if (shape.averageY !== null && averageLabel) {
    const w = estimateLabelWidth(averageLabel);
    const top = shape.averageY - 22;
    const placement = averageLabelPlacement(shape, w, top, LABEL_HEIGHT, leading, trailing);
    const text = (color: string, clip?: string) => (
      <text
        x={placement.x}
        y={top + 12}
        fill={color}
        className={styles.chartLabel}
        clipPath={clip ? `url(#${clip})` : undefined}
      >
        {averageLabel}
      </text>
    );
    averageLabelView =
      placement.overlap === "clear" ? (
        text("var(--ink-2)")
      ) : placement.overlap === "onFill" ? (
        text(LABEL_ON_FILL[fill])
      ) : (
        <>
          {text("var(--ink-2)", `${ids}-out`)}
          {text(LABEL_ON_FILL[fill], `${ids}-in`)}
        </>
      );
  }

  // The readout sits on the canvas just above the ridge near the pointer, kept between the text edges.
  let readout: { left: number; top: number } | null = null;
  if (shownReading && readings) {
    const cx = xOfUnit(shownReading.unit, readings.days, layout);
    let highest = height / 2;
    let min = Infinity;
    for (let x = cx - 110; x <= cx + 110; x += 10) min = Math.min(min, ridgeY(shape, Math.min(Math.max(x, 0), width)));
    if (Number.isFinite(min)) highest = min;
    const w = estimateReadoutWidth(shownReading);
    readout = {
      left: Math.min(Math.max(cx - w / 2, leading), Math.max(leading, trailing - w)),
      top: Math.max(8, highest - 2 - 34),
    };
  }

  const fades = `${styles.fades}`;
  return (
    <div
      ref={measure}
      className={rootClass}
      style={{ height }}
      tabIndex={interactive ? 0 : undefined}
      onPointerEnter={interactive ? (e) => e.pointerType === "mouse" && update(e) : undefined}
      onPointerDown={
        interactive
          ? (e) => {
              pressed.current = true;
              update(e);
            }
          : undefined
      }
      onPointerMove={interactive ? (e) => (e.pointerType === "mouse" || pressed.current) && update(e) : undefined}
      onPointerUp={
        interactive
          ? (e) => {
              pressed.current = false;
              if (e.pointerType !== "mouse") endScrub();
            }
          : undefined
      }
      onPointerCancel={
        interactive
          ? () => {
              pressed.current = false;
              endScrub();
            }
          : undefined
      }
      onPointerLeave={interactive ? () => endScrub() : undefined}
      onKeyDown={interactive ? onKeyDown : undefined}
      onBlur={interactive ? () => endScrub() : undefined}
    >
      <svg
        className={styles.landformSvg}
        width={width}
        height={height}
        viewBox={`0 0 ${width} ${height}`}
        role="img"
        aria-label={summary || undefined}
      >
        <defs>
          <clipPath id={`${ids}-draw`}>
            <rect
              className={styles.drawMask}
              x={0}
              y={0}
              width={width + 80}
              height={height}
              style={{ "--landform-draw-width": `${width + 80}px` } as CSSProperties}
            />
          </clipPath>
          <clipPath id={`${ids}-in`}>
            <path d={area} />
          </clipPath>
          <clipPath id={`${ids}-out`}>
            <path clipRule="evenodd" d={`M0 0H${width}V${height}H0Z${area}`} />
          </clipPath>
        </defs>

        <g clipPath={`url(#${ids}-draw)`}>
          <path d={area} fill={FILL[fill]} data-testid="landform-fill" />
        </g>

        {shape.averageY !== null ? (
          <g opacity={active === null ? 1 : 0} className={`${fades} ${styles.fadesOut}`}>
            <line
              x1={0}
              x2={width}
              y1={shape.averageY}
              y2={shape.averageY}
              stroke="var(--ink-3)"
              strokeWidth={1.5}
              strokeLinecap="round"
              strokeDasharray="0.1 6"
              data-testid="landform-average"
            />
            {/* Where the line crosses the fill it is drawn darker. */}
            <line
              x1={0}
              x2={width}
              y1={shape.averageY}
              y2={shape.averageY}
              stroke={RULE_ON_FILL[fill]}
              strokeWidth={1.5}
              strokeLinecap="round"
              strokeDasharray="0.1 6"
              clipPath={`url(#${ids}-in)`}
            />
            {averageLabelView}
          </g>
        ) : null}

        {readings ? (
          <line
            x1={dot.x}
            x2={dot.x}
            y1={dot.y}
            y2={height}
            stroke="var(--ink-2)"
            strokeWidth={1}
            opacity={active === null ? 0 : 1}
            className={`${fades} ${styles.fadesOut}`}
          />
        ) : null}

        {showsDot ? (
          <g className={styles.dot} data-testid="landform-dot" data-x={Math.round(dot.x)} data-y={Math.round(dot.y)}>
            <circle cx={dot.x} cy={dot.y} r={9} fill="var(--canvas)" />
            <circle cx={dot.x} cy={dot.y} r={7} fill="var(--ink)" />
          </g>
        ) : null}

        {startLabel ? (
          <text
            x={leading}
            y={labelTop + 12}
            fill={LABEL_ON_FILL[fill]}
            className={`${styles.chartLabel} ${fades}`}
            opacity={hairlineCrosses(startLabel, false) ? 0 : 1}
          >
            {startLabel}
          </text>
        ) : null}
        {endLabel ? (
          <text
            x={trailing}
            y={labelTop + 12}
            textAnchor="end"
            fill={LABEL_ON_FILL[fill]}
            className={`${styles.chartLabel} ${fades}`}
            opacity={hairlineCrosses(endLabel, true) ? 0 : 1}
          >
            {endLabel}
          </text>
        ) : null}
      </svg>

      {readings ? (
        <div
          role="status"
          aria-live="polite"
          aria-atomic="true"
          aria-hidden={active === null ? true : undefined}
          className={`${styles.readout} ${fades} ${styles.fadesOut}`}
          style={{
            left: readout?.left ?? 0,
            top: readout?.top ?? 0,
            opacity: active === null ? 0 : 1,
          }}
          data-testid="landform-readout"
        >
          {shownReading ? (
            <>
              <span className={styles.readoutFigure}>
                {shownReading.figure}
                {shownReading.unitText ? <span className={styles.readoutUnit}>{shownReading.unitText}</span> : null}
              </span>
              <span className={styles.readoutTitle}>{shownReading.title}</span>
            </>
          ) : null}
        </div>
      ) : null}
    </div>
  );
}
