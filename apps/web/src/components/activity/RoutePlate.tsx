"use client";

import "maplibre-gl/dist/maplibre-gl.css";
import { useEffect, useMemo, useRef, useState, type CSSProperties, type ReactNode } from "react";
import { darkenStyle, OPENFREEMAP_STYLE_URL } from "@/components/workouts/mapStyle";
import { fitRoute, projectPoint, type Fit, type RouteBead, type RoutePoint, type RouteSegment } from "@/lib/activity/run-geometry";
import type { RunDetailModel } from "@/lib/activity/run-detail";
import { ElevationEdge, HeartRateChart, PaceRuler, plateInset, useSize, zoneColor } from "./plate-parts";
import styles from "./run.module.css";

/** What the plate draws: a slice of the run page's model. */
export type PlateModel = Pick<
  RunDetailModel,
  | "route"
  | "segments"
  | "beads"
  | "profile"
  | "maxHr"
  | "averageHr"
  | "averageHrLabel"
  | "climbLabel"
  | "splitEdges"
  | "splitPaceLabels"
  | "paceUnit"
>;

const RULER_HEIGHT = 56;
const ELEVATION_BAND = 22;
const CHART_TO_EDGE = 36;
const HEART_RATE_HEIGHT = 95;
const ROUTE_GAP = 12;
const ROUTE_CASING = 8;
const ROUTE_LINE = 4.5;
/** Room kept clear of the title block over the top of the plate. */
const TITLE_CLEAR = 112;
/** The map dissolves into the plate over this many pixels at the bottom, and at the top. */
const BOTTOM_FADE = 120;
const TOP_FADE = 64;

/** A mile's number sits this far from its bead along the route's normal, on the side with more room. */
const NUMERAL_OFFSET = 15;

type Pt = { x: number; y: number };

const dist = (a: Pt, b: Pt) => Math.hypot(a.x - b.x, a.y - b.y);

function numeralFor(bead: Pt, route: Pt[], leading: number, trailing: number): Pt {
  if (route.length < 2) return bead;
  let index = 0;
  let nearest = Infinity;
  route.forEach((p, i) => {
    const d = dist(p, bead);
    if (d < nearest) {
      nearest = d;
      index = i;
    }
  });
  const a = route[Math.max(0, index - 5)];
  const b = route[Math.min(route.length - 1, index + 5)];
  const length = Math.max(dist(a, b), 0.001);
  const normal = { x: -(b.y - a.y) / length, y: (b.x - a.x) / length };
  const candidates = [
    { x: bead.x + normal.x * NUMERAL_OFFSET, y: bead.y + normal.y * NUMERAL_OFFSET },
    { x: bead.x - normal.x * NUMERAL_OFFSET, y: bead.y - normal.y * NUMERAL_OFFSET },
  ];
  const others = route.filter((p) => dist(p, bead) > NUMERAL_OFFSET * 1.6);
  const room = (p: Pt) => others.reduce((m, o) => Math.min(m, dist(o, p)), Infinity);
  const best = room(candidates[0]) >= room(candidates[1]) ? candidates[0] : candidates[1];
  return { x: Math.min(Math.max(best.x, leading + 6), trailing - 6), y: Math.max(best.y, 10) };
}

/** Web Mercator zoom that puts `fit.pointsPerDegree` pixels on a degree of latitude at the route's center. */
export function zoomFor(fit: Fit): number {
  return Math.log2((360 * fit.cosLat * fit.pointsPerDegree) / 512);
}

function prefersDark(): boolean {
  const theme = document.documentElement.dataset.theme;
  if (theme === "dark") return true;
  if (theme === "light") return false;
  return window.matchMedia("(prefers-color-scheme: dark)").matches;
}

/**
 * The map under the route: muted OpenFreeMap tiles, not interactive, framed by
 * the same fit the overlay uses, so the line above it lands on the streets. The
 * tiles load after mount; until they do (or when WebGL or the network is
 * unavailable) the plate is plain ground and the route still draws.
 */
function MapUnder({ fit, width, height }: { fit: Fit; width: number; height: number }) {
  const ref = useRef<HTMLDivElement>(null);
  const mapRef = useRef<{ jumpTo: (o: { center: [number, number]; zoom: number }) => void; resize: () => void } | null>(null);
  const [dark, setDark] = useState(false);
  const view = useRef({ fit, width, height });
  useEffect(() => {
    view.current = { fit, width, height };
  }, [fit, width, height]);

  useEffect(() => {
    const query = window.matchMedia("(prefers-color-scheme: dark)");
    const update = () => setDark(prefersDark());
    update();
    query.addEventListener("change", update);
    return () => query.removeEventListener("change", update);
  }, []);

  useEffect(() => {
    const el = ref.current;
    if (!el) return;
    let cancelled = false;
    let remove: (() => void) | null = null;
    (async () => {
      try {
        const [{ default: maplibregl }, response] = await Promise.all([
          import("maplibre-gl"),
          fetch(OPENFREEMAP_STYLE_URL, { cache: "force-cache" }),
        ]);
        if (cancelled || !response.ok) return;
        const json = await response.json();
        if (cancelled) return;
        const { fit: f } = view.current;
        const map = new maplibregl.Map({
          container: el,
          style: (dark ? darkenStyle(json) : json) as never,
          center: [f.centerLon, f.centerLat],
          zoom: zoomFor(f),
          interactive: false,
          attributionControl: { compact: true },
          fadeDuration: 0,
        });
        mapRef.current = map;
        map.on("load", () => {
          // The compact attribution opens expanded and covers the plate; it stays one tap away behind the (i).
          el.querySelectorAll(".maplibregl-ctrl-attrib").forEach((a) => {
            a.classList.remove("maplibregl-compact-show");
            a.removeAttribute("open");
          });
        });
        remove = () => {
          mapRef.current = null;
          map.remove();
        };
      } catch {
        // No WebGL, or the style or tiles are unreachable or blocked: the plate stays plain ground.
      }
    })();
    return () => {
      cancelled = true;
      remove?.();
    };
  }, [dark]);

  useEffect(() => {
    const map = mapRef.current;
    if (!map) return;
    map.resize();
    map.jumpTo({ center: [fit.centerLon, fit.centerLat], zoom: zoomFor(fit) });
  }, [fit, width, height]);

  return <div ref={ref} className={styles.map} style={{ width, height }} aria-hidden="true" />;
}

/**
 * The hero of a run. The map, muted, sits under the GPS line; the line is
 * colored per segment by heart-rate zone, with mile beads and start and end
 * marks; the heart-rate line runs below it against the average; the elevation
 * profile is the plate's lower edge, with the pace of each mile under it. The
 * title block is the page's, drawn over the top of the plate (`children`).
 */
export default function RoutePlate({ model, children }: { model: PlateModel; children?: ReactNode }) {
  const [size, measure] = useSize();
  const { width, height } = size;
  const leading = plateInset(width);
  const trailing = width - leading;
  const edgeBase = height - RULER_HEIGHT;
  const chartBottom = edgeBase - ELEVATION_BAND - CHART_TO_EDGE;
  const chartTop = chartBottom - HEART_RATE_HEIGHT;
  const routeBottom = Math.max(1, chartTop - ROUTE_GAP);
  const hasChart = model.profile.heartRate.length >= 2 && model.maxHr != null;

  const fit = useMemo(
    () =>
      width > 0 && height > 0
        ? fitRoute(model.route, width, routeBottom, { top: TITLE_CLEAR, leading, bottom: 24, trailing: leading })
        : null,
    [model.route, width, height, routeBottom, leading],
  );

  return (
    <div ref={measure} className={styles.plate} data-testid="route-plate">
      {fit ? (
        <>
          <div
            className={styles.mapFrame}
            style={{ height: routeBottom, "--fade-top": `${TOP_FADE}px`, "--fade-bottom": `${BOTTOM_FADE}px` } as CSSProperties}
          >
            <MapUnder fit={fit} width={width} height={routeBottom} />
            <div className={styles.mapWash} />
          </div>
          <svg className={styles.plateSvg} width={width} height={height} viewBox={`0 0 ${width} ${height}`} role="img" aria-label={plateLabel(model)}>
            <RouteLayer fit={fit} segments={model.segments} route={model.route} beads={model.beads} leading={leading} trailing={trailing} />
            {hasChart && model.maxHr != null ? (
              <HeartRateChart
                samples={model.profile.heartRate}
                maxHr={model.maxHr}
                averageHr={model.averageHr}
                averageLabel={model.averageHrLabel}
                width={width}
                leading={leading}
                trailing={trailing}
                top={chartTop}
                bottom={chartBottom}
              />
            ) : null}
            <ElevationEdge
              samples={model.profile.altitude}
              climbLabel={model.climbLabel}
              width={width}
              height={height}
              base={edgeBase}
              band={ELEVATION_BAND}
              leading={leading}
              trailing={trailing}
            />
            <PaceRuler
              edges={model.splitEdges}
              labels={model.splitPaceLabels}
              unit={model.paceUnit}
              leading={leading}
              trailing={trailing}
              top={edgeBase}
              height={height}
            />
          </svg>
        </>
      ) : null}
      {children}
    </div>
  );
}

function plateLabel(model: PlateModel): string {
  const parts = ["Route, colored by heart-rate zone"];
  if (model.averageHrLabel) parts.push(model.averageHrLabel);
  if (model.climbLabel) parts.push(model.climbLabel);
  if (model.splitPaceLabels.length > 0) parts.push(`Splits ${model.splitPaceLabels.join(", ")}`);
  return parts.join(". ");
}

function RouteLayer({
  fit,
  segments,
  route,
  beads,
  leading,
  trailing,
}: {
  fit: Fit;
  segments: RouteSegment[];
  route: RoutePoint[];
  beads: RouteBead[];
  leading: number;
  trailing: number;
}) {
  const projected = route.map((p) => projectPoint(fit, p));
  const path = (points: RoutePoint[]) =>
    points
      .map((p, i) => {
        const q = projectPoint(fit, p);
        return `${i === 0 ? "M" : "L"}${q.x.toFixed(1)} ${q.y.toFixed(1)}`;
      })
      .join("");
  const start = projected[0];
  const end = projected[projected.length - 1];
  return (
    <g>
      <g fill="none" strokeLinecap="round" strokeLinejoin="round">
        {segments.map((s, i) => (
          <path key={`c${i}`} d={path(s.points)} stroke="var(--canvas)" strokeWidth={ROUTE_CASING} />
        ))}
        {segments.map((s, i) => (
          <path key={`l${i}`} d={path(s.points)} stroke={zoneColor(s.zone)} strokeWidth={ROUTE_LINE} />
        ))}
      </g>
      {beads.map((bead) => {
        const at = projectPoint(fit, bead.point);
        const label = numeralFor(at, projected, leading, trailing);
        return (
          <g key={bead.index}>
            <circle cx={at.x} cy={at.y} r={3.5} fill="var(--canvas)" />
            <text x={label.x} y={label.y + 4.5} textAnchor="middle" fill="var(--ink-2)" className={styles.chartLabel}>
              {bead.index}
            </text>
          </g>
        );
      })}
      {start ? <circle cx={start.x} cy={start.y} r={6} fill="var(--canvas)" stroke="var(--ink)" strokeWidth={3} data-testid="route-start" /> : null}
      {end ? <circle cx={end.x} cy={end.y} r={7} fill="var(--ink)" stroke="var(--canvas)" strokeWidth={2.5} data-testid="route-end" /> : null}
    </g>
  );
}
