import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, render, screen, waitFor, within } from "@testing-library/react";
import GarminSplitsCard from "./GarminSplitsCard";
import GarminRouteMap from "./GarminRouteMap";
import { buildPoints } from "./GarminStreamCharts";
import { darkenStyle, parseCssColor, routeToSvg } from "./mapStyle";
import type { GarminLap, GarminRoute, GarminSeries } from "@/lib/garmin/streams";

const maplibre = vi.hoisted(() => {
  const handlers: Record<string, (() => void)[]> = {};
  const instances: unknown[] = [];
  class FakeMap {
    constructor(public opts: Record<string, unknown>) {
      instances.push(this);
    }
    on(ev: string, fn: () => void) {
      (handlers[ev] ??= []).push(fn);
    }
    addSource() {}
    addLayer() {}
    remove() {}
    touchZoomRotate = { disableRotation() {} };
  }
  class FakeMarker {
    setLngLat() {
      return this;
    }
    addTo() {
      return this;
    }
  }
  return { handlers, instances, FakeMap, FakeMarker, fail: { value: false } };
});

vi.mock("maplibre-gl/dist/maplibre-gl.css", () => ({}));
vi.mock("maplibre-gl", () => ({
  default: {
    get Map() {
      if (maplibre.fail.value) throw new Error("WebGL is not supported");
      return maplibre.FakeMap;
    },
    Marker: maplibre.FakeMarker,
  },
}));

const route: GarminRoute = {
  points: [
    [12.5, 34.5],
    [12.5027, 34.5],
    [12.5027, 34.5027],
    [12.5, 34.5027],
  ],
  bbox: [12.5, 34.5, 12.5027, 34.5027],
};

const lap = (over: Partial<GarminLap>): GarminLap => ({
  index: 1,
  start_sec: 0,
  duration_sec: 300,
  distance_m: 1000,
  avg_hr: 140,
  max_hr: 150,
  avg_speed_mps: 3.333,
  elev_gain_m: 5,
  elev_loss_m: 3,
  avg_cadence_spm: 170,
  avg_power_w: null,
  ...over,
});

beforeEach(() => {
  for (const k of Object.keys(maplibre.handlers)) delete maplibre.handlers[k];
  maplibre.instances.length = 0;
  maplibre.fail.value = false;
  vi.stubGlobal(
    "fetch",
    vi.fn(async () => Response.json({ version: 8, sources: {}, layers: [] })),
  );
});

afterEach(() => {
  cleanup();
  vi.unstubAllGlobals();
});

describe("GarminSplitsCard", () => {
  it("renders one row per lap with pace, HR and elevation, and marks the fastest", () => {
    render(
      <GarminSplitsCard
        laps={[
          lap({ index: 1, avg_speed_mps: 3.0 }),
          lap({ index: 2, avg_speed_mps: 3.5, elev_gain_m: 0, elev_loss_m: 12 }),
        ]}
      />,
    );
    const rows = screen.getAllByRole("row");
    expect(rows).toHaveLength(3); // header + 2
    const first = within(rows[1]).getAllByRole("cell").map((c) => c.textContent);
    expect(first).toEqual(["1", "1.00", "5:00", "5:33", "140/150", "+5/−3", "170"]);
    expect(rows[2].className).toBe("fastest");
    expect(rows[1].className).toBe("");
    expect(within(rows[2]).getAllByRole("cell")[3].textContent).toBe("4:46");
  });

  it("does not crown a short tail lap as the fastest", () => {
    render(
      <GarminSplitsCard
        laps={[
          lap({ index: 1, distance_m: 1600, avg_speed_mps: 3.0 }),
          lap({ index: 2, distance_m: 1600, avg_speed_mps: 3.2 }),
          lap({ index: 3, distance_m: 190, avg_speed_mps: 4.0 }),
        ]}
      />,
    );
    const rows = screen.getAllByRole("row");
    expect(rows[2].className).toBe("fastest");
    expect(rows[3].className).toBe("");
  });

  it("hides columns with no data and renders nothing without laps", () => {
    const { container, rerender } = render(<GarminSplitsCard laps={[lap({ avg_cadence_spm: null })]} />);
    expect(screen.queryByText("Cad")).toBeNull();
    expect(screen.queryByText("Pwr")).toBeNull();
    rerender(<GarminSplitsCard laps={[]} />);
    expect(container.innerHTML).toBe("");
  });
});

describe("GarminStreamCharts data", () => {
  it("derives smoothed pace (s/km) from speed and drops standing-still samples", () => {
    const series: GarminSeries = {
      step_sec: 5,
      hr: [140, 141, 142, 143, 144, 145, 146],
      speed: [3, 3, 3, 3, 3, 3, 0],
      alt: [10, 11, 12, 13, 14, 15, 16],
      cad: null,
      pwr: null,
      dist: [0, 15, 30, 45, 60, 75, 75],
    };
    const pts = buildPoints(series);
    expect(pts).toHaveLength(7);
    expect(pts[2].t).toBe(10);
    expect(pts[2].pace).toBeCloseTo(333.3, 0);
    expect(pts[6].pace).toBeCloseTo(1000 / (15 / 6), 0); // trailing 30 s mean: (3*5+0)/6
    expect(pts[3].distKm).toBeCloseTo(0.045, 5);
    expect(pts[0].cad).toBeNull();
  });
});

describe("mapStyle", () => {
  it("parses rgb and hsl colours", () => {
    expect(parseCssColor("rgb(242,243,240)")).toEqual([242, 243, 240]);
    const [r, g, b] = parseCssColor("hsl(0,0%,98%)")!;
    expect([Math.round(r), Math.round(g), Math.round(b)]).toEqual([250, 250, 250]);
    expect(parseCssColor("#fff")).toEqual([255, 255, 255]);
    expect(parseCssColor("#f8f4f0")).toEqual([248, 244, 240]);
    expect(parseCssColor("not-a-colour")).toBeNull();
  });

  it("darkens hex colours and keeps alpha", () => {
    const out = darkenStyle({
      layers: [
        { id: "a", type: "line", paint: { "line-color": "#fff" } },
        { id: "b", type: "line", paint: { "line-color": "hsla(0,0%,85%,0.53)" } },
      ],
    });
    const a = parseCssColor((out.layers[0].paint as Record<string, string>)["line-color"])!;
    expect(a[0]).toBeLessThan(90);
    expect((out.layers[1].paint as Record<string, string>)["line-color"]).toMatch(/^rgba\(.*, 0\.53\)$/);
  });

  it("darkens a light style without touching its structure or input", () => {
    const input = {
      sources: { s: { type: "vector" } },
      layers: [
        { id: "background", type: "background", paint: { "background-color": "rgb(242,243,240)" } },
        { id: "road", type: "line", paint: { "line-color": "hsl(0,0%,100%)", "line-width": 2 } },
        {
          id: "label",
          type: "symbol",
          paint: { "text-color": "rgb(60,60,60)", "text-halo-color": "rgb(255,255,255)" },
        },
        {
          id: "park",
          type: "fill",
          paint: { "fill-color": ["interpolate", ["linear"], ["zoom"], 0, "rgb(230,233,229)", 8, "rgb(200,200,200)"] },
        },
      ],
    };
    const before = JSON.stringify(input);
    const out = darkenStyle(input);
    expect(JSON.stringify(input)).toBe(before);
    expect(out.sources).toEqual(input.sources);

    const lum = (s: unknown) => {
      const c = parseCssColor(String(s))!;
      return (c[0] + c[1] + c[2]) / 3;
    };
    const paint = (id: string) => out.layers.find((l) => l.id === id)!.paint as Record<string, unknown>;
    expect(lum(paint("background")["background-color"])).toBeLessThan(40);
    expect(lum(paint("road")["line-color"])).toBeLessThan(90);
    expect(lum(paint("road")["line-color"])).toBeGreaterThan(lum(paint("background")["background-color"]));
    expect(paint("road")["line-width"]).toBe(2);
    expect(lum(paint("label")["text-color"])).toBeGreaterThan(120);
    expect(lum(paint("label")["text-halo-color"])).toBeLessThan(40);
    const stops = paint("park")["fill-color"] as unknown[];
    expect(stops.slice(0, 4)).toEqual(["interpolate", ["linear"], ["zoom"], 0]);
    expect(stops[5]).toBe(8); // numeric stops are untouched
    expect(lum(stops[4])).toBeLessThan(40);
    expect(lum(stops[6])).toBeLessThan(40);
  });

  it("projects the route into an aspect-correct SVG box", () => {
    const svg = routeToSvg(route.points, route.bbox)!;
    expect(svg.d.startsWith("M")).toBe(true);
    expect(Math.max(svg.width, svg.height)).toBeLessThanOrEqual(400);
    // A loop 0.0027° tall and 0.0027° wide is slightly narrower than tall at
    // 12.5°N (longitude degrees shrink by cos(lat)): aspect-correct, not stretched.
    expect(svg.width / svg.height).toBeCloseTo(Math.cos((12.5135 * Math.PI) / 180), 1);
    expect(svg.width).toBeLessThan(svg.height);
    expect(svg.start).not.toEqual(svg.finish);
    expect(routeToSvg([[1, 1]], [1, 1, 1, 1])).toBeNull();
  });
});

describe("GarminRouteMap", () => {
  it("always renders the route shape (SVG), and hides it behind the map only once tiles loaded", async () => {
    const { container } = render(<GarminRouteMap route={route} />);
    expect(container.querySelector("svg.route-map-fallback path")).not.toBeNull();
    expect(container.querySelector(".route-map")!.getAttribute("data-map-ready")).toBe("false");

    await waitFor(() => expect(maplibre.instances).toHaveLength(1));
    const opts = (maplibre.instances[0] as { opts: Record<string, unknown> }).opts;
    expect(opts.bounds).toEqual([
      [34.5, 12.5],
      [34.5027, 12.5027],
    ]);
    expect(opts.cooperativeGestures).toBe(true);
    maplibre.handlers.load.forEach((fn) => fn());
    await waitFor(() =>
      expect(container.querySelector(".route-map")!.getAttribute("data-map-ready")).toBe("true"),
    );
  });

  it("falls back to the SVG when WebGL is unavailable", async () => {
    maplibre.fail.value = true;
    const { container } = render(<GarminRouteMap route={route} />);
    await new Promise((r) => setTimeout(r, 30));
    expect(container.querySelector("svg.route-map-fallback path")).not.toBeNull();
    expect(container.querySelector(".route-map")!.getAttribute("data-map-ready")).toBe("false");
  });

  it("falls back to the SVG when the style cannot be fetched", async () => {
    vi.stubGlobal("fetch", vi.fn(async () => new Response("no", { status: 503 })));
    const { container } = render(<GarminRouteMap route={route} />);
    await new Promise((r) => setTimeout(r, 30));
    expect(maplibre.instances).toHaveLength(0);
    expect(container.querySelector(".route-map")!.getAttribute("data-map-ready")).toBe("false");
    expect(container.querySelector("svg.route-map-fallback")).not.toBeNull();
  });
});
