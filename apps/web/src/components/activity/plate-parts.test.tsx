import { cleanup, render } from "@testing-library/react";
import { afterEach, describe, expect, it } from "vitest";
import { insetFor } from "@/components/coach-ds/ScreenGround";
import { ElevationEdge, HeartRateChart, PaceRuler, ZoneLine, plateInset, zoneColor } from "./plate-parts";

afterEach(cleanup);

const svg = (children: React.ReactNode) => render(<svg>{children}</svg>).container.querySelector("svg")!;

describe("zoneColor and insets", () => {
  it("maps zones to the design tokens and clamps", () => {
    expect(zoneColor(1)).toBe("var(--zone-1)");
    expect(zoneColor(5)).toBe("var(--zone-5)");
    expect(zoneColor(9)).toBe("var(--zone-5)");
    expect(zoneColor(0)).toBe("var(--zone-1)");
  });

  it("uses the pane's own text inset", () => {
    expect(plateInset(390)).toBe(24);
    expect(plateInset(520)).toBe(32);
    expect(plateInset(720)).toBe(48);
    expect(insetFor(390)).toBe(24);
    expect(insetFor(700)).toBe(32);
    expect(insetFor(1440)).toBe(48);
  });
});

describe("ZoneLine", () => {
  const samples = [
    { x: 0, value: 110 },
    { x: 0.25, value: 130 },
    { x: 0.5, value: 150 },
    { x: 0.75, value: 175 },
    { x: 1, value: 176 },
  ];

  it("cuts the heart-rate line where it crosses a zone floor and colors each stretch", () => {
    const el = svg(<ZoneLine samples={samples} point={(s) => ({ x: s.x * 100, y: 100 - s.value / 2 })} maxHr={190} />);
    const strokes = [...el.querySelectorAll("polyline")].map((p) => p.getAttribute("stroke"));
    // 110 is 58% of 190 (zone 1), 130 is 68% (2), 150 is 79% (3), 175 is 92% (5).
    expect(strokes).toEqual(["var(--zone-1)", "var(--zone-2)", "var(--zone-3)", "var(--zone-5)"]);
  });
});

describe("HeartRateChart", () => {
  it("draws the dotted average rule across the plate and labels it", () => {
    const el = svg(
      <HeartRateChart
        samples={[{ x: 0, value: 130 }, { x: 1, value: 160 }]}
        maxHr={190}
        averageHr={146}
        averageLabel="Average 146 bpm, Garmin"
        width={400}
        leading={24}
        trailing={376}
        top={100}
        bottom={195}
      />,
    );
    const rule = el.querySelector("line")!;
    expect(rule.getAttribute("x1")).toBe("0");
    expect(rule.getAttribute("x2")).toBe("400");
    expect(rule.getAttribute("stroke-dasharray")).toBe("0.1 6");
    expect(el.textContent).toContain("Average 146 bpm, Garmin");
  });
});

describe("ElevationEdge and PaceRuler", () => {
  it("makes the elevation the plate's lower edge, canvas-colored, with the climb labeled", () => {
    const el = svg(
      <ElevationEdge
        samples={[{ x: 0, value: 10 }, { x: 0.5, value: 40 }, { x: 1, value: 20 }]}
        climbLabel="Climbed 281 ft"
        width={400}
        height={500}
        base={444}
        band={22}
        leading={24}
        trailing={376}
      />,
    );
    expect(el.querySelector("path")!.getAttribute("fill")).toBe("var(--canvas)");
    expect(el.textContent).toBe("Climbed 281 ft");
  });

  it("puts a pace under each mile between dotted ticks, with the unit on the first when it has room", () => {
    const wide = svg(<PaceRuler edges={[0.4, 0.8]} labels={["14:00", "13:20"]} unit="/mi" leading={24} trailing={376} top={444} height={500} />);
    expect([...wide.querySelectorAll("text")].map((t) => t.textContent)).toEqual(["14:00 /mi", "13:20"]);
    expect(wide.querySelectorAll("line")).toHaveLength(2);
    cleanup();
    const narrow = svg(<PaceRuler edges={[0.1, 0.2]} labels={["14:00", "13:20"]} unit="/mi" leading={24} trailing={376} top={444} height={500} />);
    expect([...narrow.querySelectorAll("text")].map((t) => t.textContent)).toEqual(["14:00", "13:20"]);
  });
});
