"use client";

import "maplibre-gl/dist/maplibre-gl.css";
import { useEffect, useMemo, useRef, useState } from "react";
import type { GarminRoute } from "@/lib/garmin/streams";
import { darkenStyle, OPENFREEMAP_STYLE_URL, routeToSvg } from "./mapStyle";

// Route map for a Garmin workout. The bare route shape is server-rendered as
// SVG (instant, and the fallback if WebGL or tiles are unavailable); MapLibre GL
// JS is imported lazily after mount and fades in over it once the OpenFreeMap
// tiles have loaded. Authenticated pages only: the coordinates are never put in
// a share card or any public surface.

const ROUTE_COLOR = "#ffaa00";

export default function GarminRouteMap({ route }: { route: GarminRoute }) {
  const containerRef = useRef<HTMLDivElement>(null);
  const [mapReady, setMapReady] = useState(false);
  const svg = useMemo(() => routeToSvg(route.points, route.bbox), [route]);

  useEffect(() => {
    const el = containerRef.current;
    if (!el) return;
    let cancelled = false;
    let cleanup: (() => void) | null = null;

    (async () => {
      try {
        const [{ default: maplibregl }, styleRes] = await Promise.all([
          import("maplibre-gl"),
          fetch(OPENFREEMAP_STYLE_URL, { cache: "force-cache" }),
        ]);
        if (cancelled) return;
        if (!styleRes.ok) throw new Error("style unavailable");
        const style = darkenStyle(await styleRes.json());
        if (cancelled) return;

        const map = new maplibregl.Map({
          container: el,
          style: style as never,
          bounds: [
            [route.bbox[1], route.bbox[0]],
            [route.bbox[3], route.bbox[2]],
          ],
          fitBoundsOptions: { padding: 36, maxZoom: 16 },
          // Two-finger pan on touch and ctrl+scroll on desktop, so the map
          // never traps the page scroll.
          cooperativeGestures: true,
          attributionControl: { compact: true },
          pitchWithRotate: false,
          dragRotate: false,
        });
        map.touchZoomRotate.disableRotation();

        const lonLat = route.points.map(([lat, lon]) => [lon, lat]);
        map.on("load", () => {
          map.addSource("route", {
            type: "geojson",
            data: {
              type: "Feature",
              properties: {},
              geometry: { type: "LineString", coordinates: lonLat },
            },
          });
          map.addLayer({
            id: "route-casing",
            type: "line",
            source: "route",
            layout: { "line-join": "round", "line-cap": "round" },
            paint: { "line-color": "#000000", "line-opacity": 0.55, "line-width": 7 },
          });
          map.addLayer({
            id: "route-line",
            type: "line",
            source: "route",
            layout: { "line-join": "round", "line-cap": "round" },
            paint: { "line-color": ROUTE_COLOR, "line-width": 3.5 },
          });
          const dot = (color: string, label: string) => {
            const d = document.createElement("div");
            d.setAttribute("role", "img");
            d.setAttribute("aria-label", label);
            d.style.cssText = `width:14px;height:14px;border-radius:50%;background:${color};border:2px solid #fff;box-shadow:0 0 0 1px rgba(0,0,0,.5),0 2px 6px rgba(0,0,0,.5)`;
            return d;
          };
          const first = lonLat[0] as [number, number];
          const last = lonLat[lonLat.length - 1] as [number, number];
          new maplibregl.Marker({ element: dot("#00d4aa", "Start") }).setLngLat(first).addTo(map);
          new maplibregl.Marker({ element: dot("#ff4d6d", "Finish") }).setLngLat(last).addTo(map);
          // The compact attribution opens expanded and, on a phone, covers a
          // good part of the route. It stays one tap away behind the (i).
          el.querySelectorAll(".maplibregl-ctrl-attrib").forEach((a) => {
            a.classList.remove("maplibregl-compact-show");
            a.removeAttribute("open");
          });
          if (!cancelled) setMapReady(true);
        });
        // Before `load` an error means the style or its first tiles are
        // unreachable: keep the SVG route. After `load`, a stray tile error
        // must not replace a working map.
        let loaded = false;
        map.on("load", () => {
          loaded = true;
        });
        map.on("error", () => {
          if (!loaded && !cancelled) setMapReady(false);
        });
        cleanup = () => map.remove();
      } catch {
        // WebGL unsupported, style/tiles unreachable, or blocked: SVG stays.
        if (!cancelled) setMapReady(false);
      }
    })();

    return () => {
      cancelled = true;
      cleanup?.();
    };
  }, [route]);

  return (
    <div className="route-map" data-map-ready={mapReady ? "true" : "false"}>
      {svg ? (
        <svg
          className="route-map-fallback"
          viewBox={`0 0 ${svg.width} ${svg.height}`}
          preserveAspectRatio="xMidYMid meet"
          role="img"
          aria-label="Route shape"
        >
          <path
            d={svg.d}
            fill="none"
            stroke="rgba(0,0,0,.55)"
            strokeWidth="7"
            strokeLinejoin="round"
            strokeLinecap="round"
            vectorEffect="non-scaling-stroke"
          />
          <path
            d={svg.d}
            fill="none"
            stroke={ROUTE_COLOR}
            strokeWidth="3.5"
            strokeLinejoin="round"
            strokeLinecap="round"
            vectorEffect="non-scaling-stroke"
          />
          <circle cx={svg.start[0]} cy={svg.start[1]} r="6" fill="#00d4aa" stroke="#fff" strokeWidth="2" />
          <circle cx={svg.finish[0]} cy={svg.finish[1]} r="6" fill="#ff4d6d" stroke="#fff" strokeWidth="2" />
        </svg>
      ) : null}
      <div ref={containerRef} className="route-map-gl" />
    </div>
  );
}
