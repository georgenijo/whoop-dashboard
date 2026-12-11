"use client";

import {
  useCallback,
  useEffect,
  useId,
  useRef,
  useState,
  type CSSProperties,
  type KeyboardEvent,
  type PointerEvent,
  type ReactNode,
} from "react";
import {
  areaPath,
  averageLabelPlacement,
  makeLandformShape,
  nowPoint,
  rangeBands,
  ridgeNamePlacement,
  ridgePoint,
  ridgeY,
  xOfUnit,
  Sigma,
  type Box,
  type Layout,
  type LandformShape,
  type Sample,
} from "@/lib/coach-ds/landform-shape";
import { readingAtX, readingNearestToUnit, type LandformReadings, type Reading } from "@/lib/coach-ds/landform-readings";
import styles from "./coach-ds.module.css";

/**
 * What fills the ridge. Recovery states are fills only, never text. `near` and
 * `far` are the neutral nearer and farther, for the ridges of a range.
 */
export type LandformFill = "high" | "moderate" | "low" | "run" | "ground" | "near" | "far";

const FILL: Record<LandformFill, string> = {
  high: "var(--state-high)",
  moderate: "var(--state-moderate)",
  low: "var(--state-low)",
  run: "var(--run)",
  ground: "var(--ground)",
  near: "var(--ground-near)",
  far: "var(--ground-far)",
};

/** Text drawn on the fill. State fills are light in both schemes, so their labels stay dark. */
const LABEL_ON_FILL: Record<LandformFill, string> = {
  high: "var(--on-state)",
  moderate: "var(--on-state)",
  low: "var(--on-state)",
  run: "rgb(255 255 255 / 0.9)",
  ground: "var(--ink-2)",
  near: "var(--on-ground-near)",
  far: "var(--ink-2)",
};

const RULE_ON_FILL: Record<LandformFill, string> = {
  high: "var(--on-state-rule)",
  moderate: "var(--on-state-rule)",
  low: "var(--on-state-rule)",
  run: "rgb(255 255 255 / 0.5)",
  ground: "var(--ink-3)",
  near: "var(--ink-3)",
  far: "var(--ink-3)",
};

/** A pane at least this wide gets the tall ground; narrower gets the folded one. */
export const WIDE_PANE = 900;
/** How long the ridges a change of series replaced take to fade out (`.sceneOut`). */
const SCENE_FADE_MS = 220;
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

/**
 * Another series standing behind the ridge, on its own scale. It carries a
 * name and never a number: its heights cannot be read against the front
 * ridge's average line.
 */
export type LandformRidge = {
  /** Names the series ("sleep"), so a ridge that changes place cross-fades. */
  id: string;
  /** Written just above the ridge ("Sleep"). */
  name?: string;
  samples: readonly Sample[];
  /** Defaults to the neutral of its place: `ground` behind the front, `far` behind that. */
  fill?: LandformFill;
  sigma?: number;
  partialLast?: boolean;
};

type Layer = { key: string; area: string; fill: LandformFill };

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
  /**
   * A range: up to two more series behind the ridge, the nearest first. The
   * ridges then stand one behind another, each lower in the frame than the one
   * behind it. Only the front ridge has an average line, a dot and readings.
   */
  ridges?: readonly LandformRidge[];
  /** Names the front series ("recovery"), so bringing another forward cross-fades. */
  seriesId?: string;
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
  ridges,
  seriesId = "front",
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
  /** The ridges last drawn, and the ones a change of series is fading out. */
  const [scene, setScene] = useState<{ keys: string; size: string; layers: Layer[] } | null>(null);
  const [leaving, setLeaving] = useState<{ id: number; layers: Layer[] } | null>(null);
  // The fade is 220ms (see `.sceneOut`); with Reduce Motion nothing is shown and this only tidies up.
  useEffect(() => {
    if (!leaving) return;
    const timer = setTimeout(() => setLeaving(null), SCENE_FADE_MS + 40);
    return () => clearTimeout(timer);
  }, [leaving]);

  const width = widthProp ?? measured;
  const wide = size ? size === "wide" : width >= WIDE_PANE;
  const height = heightProp ?? (bandProp ?? (wide ? 218 : 155)) + 56;
  const inset = wide ? 32 : 24;
  const { leading, trailing } = edges?.(width) ?? { leading: inset, trailing: width - inset };
  const frame = { width, height, startX: -24, nowX: trailing - 7 };

  // The ridges behind, nearest first; one with too few readings is left out.
  const backs: { ridge: LandformRidge; shape: LandformShape; fill: LandformFill }[] = [];
  if (width > 0) {
    for (const ridge of ridges ?? []) {
      if (backs.length === 2) break;
      const behind = makeLandformShape(
        ridge.samples,
        days,
        null,
        { ...frame, ...rangeBands(height, backs.length + 1) },
        { sigma: ridge.sigma ?? sigma, partialLast: ridge.partialLast },
      );
      if (behind) backs.push({ ridge, shape: behind, fill: ridge.fill ?? (backs.length === 0 ? "ground" : "far") });
    }
  }
  const front = backs.length > 0 ? rangeBands(height, 0) : null;
  const band = bandProp ?? front?.band ?? (wide ? 218 : 155);
  const floor = floorProp ?? front?.floor ?? (wide ? 70 : 69);
  const layout: Layout = { ...frame, band, floor };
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
    // On the fill or a little above the highest ridge, so the page's text over the empty canvas stays the page's.
    if (y < Math.min(ridgeY(shape, x), ...backs.map((b) => ridgeY(b.shape, x))) - 16) {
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

  // Every ridge, the farthest first. A ridge keeps its key while it keeps its place.
  const layers: (Layer & { shape: LandformShape; name?: string })[] = [
    ...backs
      .map((b, i) => ({ key: `${i + 1}:${b.ridge.id}`, area: areaPath(b.shape), fill: b.fill, shape: b.shape, name: b.ridge.name }))
      .reverse(),
    { key: `0:${seriesId}`, area, fill, shape },
  ];
  const frontIndex = layers.length - 1;
  // When the series change places the ridges just drawn are kept on top for a moment and fade out.
  const keys = layers.map((l) => l.key).join("|");
  const sized = `${width}x${height}`;
  if (scene === null || scene.keys !== keys || scene.size !== sized) {
    if (scene !== null && scene.keys !== keys && scene.size === sized) {
      setLeaving({ id: (leaving?.id ?? 0) + 1, layers: scene.layers });
    }
    setScene({ keys, size: sized, layers: layers.map((l) => ({ key: l.key, area: l.area, fill: l.fill })) });
  }

  /** `node`, shown only where ridge `index` is the nearest ground (-1: where the canvas shows). */
  const within = (index: number, node: ReactNode): ReactNode => {
    let out = node;
    for (let j = frontIndex; j > index; j--) out = <g clipPath={`url(#${ids}-out${j})`}>{out}</g>;
    return index >= 0 ? <g clipPath={`url(#${ids}-in${index})`}>{out}</g> : out;
  };
  /** A label that may lie across several ridges: drawn once for each, in the color that reads on it. */
  const acrossRidges = (label: (color: string) => ReactNode, from = -1, to = frontIndex): ReactNode[] => {
    const copies: ReactNode[] = [];
    for (let i = from; i <= to; i++) {
      copies.push(<g key={i}>{within(i, label(i < 0 ? "var(--ink-2)" : LABEL_ON_FILL[layers[i].fill]))}</g>);
    }
    return copies;
  };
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

  /** Labels already placed, so a ridge's name keeps clear of them. */
  const placed: Box[] = [];
  let averageLabelView: ReactNode = null;
  if (shape.averageY !== null && averageLabel) {
    const w = estimateLabelWidth(averageLabel);
    const top = shape.averageY - 22;
    const placement = averageLabelPlacement(shape, w, top, LABEL_HEIGHT, leading, trailing);
    placed.push({ x: placement.x, top, width: w, height: LABEL_HEIGHT });
    const text = (color: string) => (
      <text x={placement.x} y={top + 12} fill={color} className={styles.chartLabel}>
        {averageLabel}
      </text>
    );
    averageLabelView =
      placement.overlap === "onFill"
        ? text(LABEL_ON_FILL[fill])
        : placement.overlap === "clear"
          ? // Above the front ridge: over the canvas, or over the ridges behind when there are any.
            frontIndex === 0
            ? text("var(--ink-2)")
            : acrossRidges(text, -1, frontIndex - 1)
          : acrossRidges(text);
  }

  // Each ridge behind is named where it stands clearest of the ones in front of it; the nearest is placed first.
  const names: ReactNode[] = [];
  for (let i = frontIndex - 1; i >= 0; i--) {
    const layer = layers[i];
    if (!layer.name) continue;
    const box = ridgeNamePlacement(
      layer.shape,
      layers.slice(i + 1).map((l) => l.shape),
      estimateLabelWidth(layer.name),
      LABEL_HEIGHT,
      leading,
      trailing,
      placed,
    );
    if (!box) continue;
    placed.push(box);
    names.push(
      <g key={layer.key} data-testid="landform-ridge-name">
        {acrossRidges((color) => (
          <text x={box.x} y={box.top + 12} fill={color} className={styles.chartLabel}>
            {layer.name}
          </text>
        ))}
      </g>,
    );
  }

  // The readout sits on the canvas just above the ridge near the pointer, kept between the text edges.
  let readout: { left: number; top: number } | null = null;
  if (shownReading && readings) {
    const cx = xOfUnit(shownReading.unit, readings.days, layout);
    let highest = height / 2;
    let min = Infinity;
    for (let x = cx - 110; x <= cx + 110; x += 10) {
      const at = Math.min(Math.max(x, 0), width);
      for (const layer of layers) min = Math.min(min, ridgeY(layer.shape, at));
    }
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
          {layers.map((layer, i) => (
            <clipPath key={`in${i}`} id={`${ids}-in${i}`}>
              <path d={layer.area} />
            </clipPath>
          ))}
          {layers.map((layer, i) => (
            <clipPath key={`out${i}`} id={`${ids}-out${i}`}>
              <path clipRule="evenodd" d={`M0 0H${width}V${height}H0Z${layer.area}`} />
            </clipPath>
          ))}
        </defs>

        <g clipPath={`url(#${ids}-draw)`}>
          {layers.map((layer, i) =>
            i === frontIndex ? (
              <path key={layer.key} d={layer.area} fill={FILL[layer.fill]} data-testid="landform-fill" />
            ) : (
              <path key={layer.key} d={layer.area} fill={FILL[layer.fill]} data-testid="landform-ridge" />
            ),
          )}
        </g>

        {shape.averageY !== null || names.length > 0 ? (
          <g opacity={active === null ? 1 : 0} className={`${fades} ${styles.fadesOut}`}>
            {shape.averageY !== null ? (
              <>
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
                {/* Where the line crosses a fill it is drawn again in that fill's own rule color. */}
                {layers.map((layer, i) => (
                  <g key={layer.key}>
                    {within(
                      i,
                      <line
                        x1={0}
                        x2={width}
                        y1={shape.averageY ?? 0}
                        y2={shape.averageY ?? 0}
                        stroke={RULE_ON_FILL[layer.fill]}
                        strokeWidth={1.5}
                        strokeLinecap="round"
                        strokeDasharray="0.1 6"
                      />,
                    )}
                  </g>
                ))}
                {averageLabelView}
              </>
            ) : null}
            {names}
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

        {leaving ? (
          <g key={leaving.id} className={styles.sceneOut} aria-hidden="true" data-testid="landform-leaving">
            <rect x={0} y={0} width={width} height={height} fill="var(--canvas)" />
            {leaving.layers.map((layer) => (
              <path key={layer.key} d={layer.area} fill={FILL[layer.fill]} />
            ))}
          </g>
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
