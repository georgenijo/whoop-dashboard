import { describe, expect, it } from "vitest";
import { darkenStyle, parseCssColor, routeToSvg } from "./mapStyle";

// A small loop near 12.5°N: [lat, lon] points, bbox [minLat, minLon, maxLat, maxLon].
const route = {
  points: [
    [12.5108, 77.5],
    [12.5108, 77.5027],
    [12.5135, 77.5027],
    [12.5135, 77.5],
    [12.5110, 77.5001],
  ] as [number, number][],
  bbox: [12.5108, 77.5, 12.5135, 77.5027] as [number, number, number, number],
};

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
