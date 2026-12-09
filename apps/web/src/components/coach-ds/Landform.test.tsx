import { act, cleanup, fireEvent, render, screen } from "@testing-library/react";
import { afterEach, describe, expect, it } from "vitest";
import { dailyReadings } from "@/lib/coach-ds/landform-readings";
import { Sigma, type Sample } from "@/lib/coach-ds/landform-shape";
import Landform from "./Landform";

afterEach(cleanup);

const MONTH: Sample[] = [
  [0, 62], [1, 48], [2, 71], [3, 55], [5, 83], [6, 39], [7, 66], [8, 90], [9, 44],
  [10, 58], [13, 77], [14, 31], [15, 69], [16, 52], [17, 88], [18, 47], [19, 63],
  [21, 74], [22, 36], [23, 59], [24, 81], [25, 45], [26, 67], [27, 92], [28, 54], [29, 41],
].map(([day, value]) => ({ day, value }));

const READINGS = dailyReadings(MONTH, 30, "2026-12-09", "%");

const base = { samples: MONTH, days: 30, average: 58, width: 1000, sigma: Sigma.month } as const;

describe("Landform", () => {
  it("draws nothing but keeps its space with too few readings", () => {
    const { container } = render(<Landform {...base} samples={MONTH.slice(0, 2)} />);
    expect(container.querySelector("svg")).toBeNull();
    expect((container.firstElementChild as HTMLElement).style.height).toBe("274px");
  });

  it("draws the area in the fill color token for each fill", () => {
    const fills = { high: "--state-high", moderate: "--state-moderate", low: "--state-low", run: "--run", ground: "--ground" } as const;
    for (const [fill, token] of Object.entries(fills)) {
      const { unmount } = render(<Landform {...base} fill={fill as keyof typeof fills} />);
      expect(screen.getByTestId("landform-fill").getAttribute("fill")).toBe(`var(${token})`);
      unmount();
    }
  });

  it("uses no gradient and no stroke on the ridge", () => {
    const { container } = render(<Landform {...base} fill="high" />);
    expect(container.querySelector("linearGradient, radialGradient")).toBeNull();
    expect(screen.getByTestId("landform-fill").getAttribute("stroke")).toBeNull();
  });

  it("puts the ink dot, with a canvas ring, on the newest reading a hair inside the trailing text edge", () => {
    const { container } = render(<Landform {...base} />);
    const dot = screen.getByTestId("landform-dot");
    // Trailing edge is width - 32 on a wide pane; the dot is 7 inside it.
    expect(Number(dot.getAttribute("data-x"))).toBe(1000 - 32 - 7);
    const circles = dot.querySelectorAll("circle");
    expect(circles[0].getAttribute("fill")).toBe("var(--canvas)");
    expect(circles[1].getAttribute("fill")).toBe("var(--ink)");
    expect(container.querySelector("[data-testid='landform-fill']")).not.toBeNull();
  });

  it("draws the dotted average line and its whole-number label, and the start and end labels", () => {
    render(<Landform {...base} averageLabel="Average 58" startLabel="Nov 11" endLabel="Today" />);
    expect(screen.getByTestId("landform-average").getAttribute("stroke-dasharray")).toBe("0.1 6");
    expect(screen.getAllByText("Average 58").length).toBeGreaterThanOrEqual(1);
    expect(screen.getByText("Nov 11")).toBeTruthy();
    expect(screen.getByText("Today")).toBeTruthy();
  });

  it("names the chart for assistive tech from its labels", () => {
    render(<Landform {...base} averageLabel="Average 58" startLabel="Nov 11" endLabel="Today" />);
    expect(screen.getByRole("img").getAttribute("aria-label")).toBe("Average 58, from Nov 11, to Today");
  });

  it("uses the short ground on a narrow pane and the tall one on a wide pane", () => {
    const { container, rerender } = render(<Landform {...base} width={390} />);
    expect((container.firstElementChild as HTMLElement).style.height).toBe("211px");
    rerender(<Landform {...base} width={1280} />);
    expect((container.firstElementChild as HTMLElement).style.height).toBe("274px");
  });

  it("marks a different unit than now when asked, and can leave the dot off", () => {
    const { rerender } = render(<Landform {...base} mark={{ unit: 14, days: 30 }} />);
    const x = Number(screen.getByTestId("landform-dot").getAttribute("data-x"));
    expect(x).toBeLessThan(1000 - 39);
    rerender(<Landform {...base} showsDot={false} />);
    expect(screen.queryByTestId("landform-dot")).toBeNull();
  });

  it("starts the ridge draw-in on a mask that reduced motion leaves fully open", () => {
    const { container } = render(<Landform {...base} />);
    const rect = container.querySelector("clipPath rect") as SVGRectElement;
    // Without the animation (reduced motion) the mask is already as wide as the frame plus bleed.
    expect(rect.getAttribute("width")).toBe("1080");
    expect(rect.getAttribute("style")).toContain("--landform-draw-width: 1080px");
  });
});

describe("Landform scrub", () => {
  it("is not interactive without readings", () => {
    const { container } = render(<Landform {...base} />);
    expect((container.firstElementChild as HTMLElement).tabIndex).toBe(-1);
    expect(screen.queryByTestId("landform-readout")).toBeNull();
  });

  it("holds a frozen unit: the dot moves to it and the readout names the day's raw value", () => {
    render(<Landform {...base} readings={READINGS} frozenUnit={22} />);
    const readout = screen.getByTestId("landform-readout");
    // Day 22 of the window ending 2026-12-09 is 2026-12-02, a Wednesday, scored 36.
    expect(readout.textContent).toContain("36");
    expect(readout.textContent).toContain("%");
    expect(readout.textContent).toContain("Wed, Dec 2");
    expect(readout.getAttribute("aria-hidden")).toBeNull();
    expect(Number(screen.getByTestId("landform-dot").getAttribute("data-x"))).toBeCloseTo(-24 + 22 * ((1000 - 39 + 24) / 29), -1);
  });

  it("reads the nearest day with a reading when the unit has a gap", () => {
    // Day 4 has no reading; the nearest (the newer of day 3 and 5) is day 5, scored 83.
    render(<Landform {...base} readings={READINGS} frozenUnit={4} />);
    expect(screen.getByTestId("landform-readout").textContent).toContain("83");
  });

  it("steps through readings with the arrow keys and lets go on Escape", () => {
    const { container } = render(<Landform {...base} readings={READINGS} />);
    const root = container.firstElementChild as HTMLElement;
    expect(root.tabIndex).toBe(0);
    fireEvent.keyDown(root, { key: "ArrowLeft" });
    // From nothing selected, Left lands on the newest reading (day 29, scored 41).
    expect(screen.getByTestId("landform-readout").textContent).toContain("41");
    fireEvent.keyDown(root, { key: "ArrowLeft" });
    expect(screen.getByTestId("landform-readout").textContent).toContain("54");
    fireEvent.keyDown(root, { key: "Home" });
    expect(screen.getByTestId("landform-readout").textContent).toContain("62");
    fireEvent.keyDown(root, { key: "Escape" });
    expect(screen.getByTestId("landform-readout").getAttribute("aria-hidden")).toBe("true");
  });

  it("follows a mouse over the fill and ignores one over the empty canvas", () => {
    const { container } = render(<Landform {...base} readings={READINGS} />);
    const root = container.firstElementChild as HTMLElement;
    // jsdom lays nothing out: the box is at 0,0, so client coordinates are frame coordinates.
    act(() => {
      fireEvent.pointerMove(root, { pointerType: "mouse", clientX: -24 + 10 * ((1000 - 39 + 24) / 29), clientY: 270 });
    });
    expect(screen.getByTestId("landform-readout").textContent).toContain("58");
    act(() => {
      fireEvent.pointerMove(root, { pointerType: "mouse", clientX: 500, clientY: 2 });
    });
    expect(screen.getByTestId("landform-readout").getAttribute("aria-hidden")).toBe("true");
    act(() => {
      fireEvent.pointerLeave(root, { pointerType: "mouse" });
    });
  });
});
