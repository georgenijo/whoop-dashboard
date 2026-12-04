import { afterEach, describe, expect, it } from "vitest";
import { cleanup, render, screen, within } from "@testing-library/react";
import GarminRunMetricsCard, { buildRunMetricItems } from "./GarminRunMetricsCard";
import GarminZonesCard, { hasGarminZones } from "./GarminZonesCard";
import { buildPoints } from "./GarminStreamCharts";
import Vo2MaxTrendCard, { pivotVo2Rows } from "@/components/stats/Vo2MaxTrendCard";
import { emptyRunExtras, type GarminRunExtras } from "@/lib/garmin/run-metrics";
import type { GarminSeries } from "@/lib/garmin/streams";

afterEach(cleanup);

const FULL: GarminRunExtras = {
  aerobic_te: 4.6,
  anaerobic_te: 2.1,
  te_label: "Lactate threshold",
  aerobic_te_message: "Highly improving lactate threshold",
  anaerobic_te_message: "Maintaining anaerobic power",
  training_load: 157.5,
  avg_stride_length_cm: 86.9,
  steps: 10132,
  fastest_1k_s: 331,
  fastest_mile_s: 540,
  fastest_5k_s: 1721,
  moving_duration_s: 7590,
  elapsed_duration_s: 7700,
  body_battery_delta: -20,
  water_ml: 380,
  vo2max: 44,
};

const metric = (key: string) => document.querySelector(`[data-metric="${key}"]`) as HTMLElement | null;

describe("GarminRunMetricsCard", () => {
  it("renders every reported metric, humanised, with the athlete's own rating", () => {
    render(<GarminRunMetricsCard extras={FULL} session={{ feel: 75, rpe: 7 }} />);
    expect(screen.getByText("Run metrics")).toBeTruthy();
    expect(metric("aerobic_te")!.textContent).toContain("4.6");
    expect(metric("aerobic_te")!.textContent).toContain("Lactate threshold · Highly improving lactate threshold");
    expect(metric("anaerobic_te")!.textContent).toContain("Maintaining anaerobic power");
    expect(metric("training_load")!.textContent).toContain("158");
    expect(metric("feel")!.textContent).toContain("Strong");
    expect(metric("feel")!.textContent).toContain("75/100");
    expect(metric("rpe")!.textContent).toContain("7/10");
    expect(metric("moving")!.textContent).toContain("2:06:30");
    expect(metric("moving")!.textContent).toContain("2:08:20 elapsed");
    expect(metric("stride")!.textContent).toContain("86.9cm");
    expect(metric("steps")!.textContent).toContain("10,132");
    expect(metric("fastest_1k")!.textContent).toContain("5:31");
    expect(metric("fastest_mile")!.textContent).toContain("9:00");
    expect(metric("fastest_5k")!.textContent).toContain("28:41");
    expect(metric("body_battery")!.textContent).toContain("−20");
    expect(metric("water")!.textContent).toContain("380ml");
    expect(metric("vo2max")!.textContent).toContain("44");
    // The raw Garmin key suffix never shows.
    expect(document.body.textContent).not.toMatch(/_\d+|LACTATE_/);
  });

  it("hides every missing item instead of showing placeholders", () => {
    render(
      <GarminRunMetricsCard
        extras={{ ...emptyRunExtras(), training_load: 80, fastest_5k_s: null, vo2max: null }}
        session={null}
      />,
    );
    expect(Array.from(document.querySelectorAll("[data-metric]")).map((n) => n.getAttribute("data-metric"))).toEqual([
      "training_load",
    ]);
    expect(document.body.textContent).not.toContain("—");
  });

  it("renders nothing for a run with no extras and no rating", () => {
    const { container } = render(<GarminRunMetricsCard extras={emptyRunExtras()} session={null} />);
    expect(container.innerHTML).toBe("");
  });

  it("shows a rating on its own, and skips 'elapsed' when it barely differs from moving time", () => {
    const items = buildRunMetricItems(
      { ...emptyRunExtras(), moving_duration_s: 3600, elapsed_duration_s: 3610 },
      { feel: null, rpe: 6.5 },
    );
    expect(items.map((i) => i.key)).toEqual(["rpe", "moving"]);
    expect(items[1].sub).toBeUndefined();
  });

  it("formats a positive Body Battery change with a plus sign", () => {
    const [it0] = buildRunMetricItems({ ...emptyRunExtras(), body_battery_delta: 5 }, null);
    expect(it0.value).toBe("+5");
  });
});

describe("GarminZonesCard", () => {
  it("shows Garmin's five zones with time and share", () => {
    render(<GarminZonesCard seconds={[95, 600, 1500, 900, 300]} />);
    const card = screen.getByTestId("garmin-zones");
    expect(within(card).getByText(/from Garmin/)).toBeTruthy();
    const cells = card.querySelectorAll(".zone-legend .zc");
    expect(cells).toHaveLength(5);
    expect(cells[0].textContent).toContain("Z1");
    expect(cells[0].textContent).toContain("1:35");
    expect(cells[2].textContent).toContain("25:00");
    expect(cells[2].textContent).toContain("44%"); // 1500 / 3395
    expect(card.querySelectorAll(".zone-bar > span")).toHaveLength(5);
  });

  it("recognises usable zone data only", () => {
    expect(hasGarminZones([0, 0, 0, 0, 0])).toBe(false);
    expect(hasGarminZones([1, 2, 3])).toBe(false);
    expect(hasGarminZones(null)).toBe(false);
    expect(hasGarminZones(undefined)).toBe(false);
    expect(hasGarminZones([0, 0, 10, 0, 0])).toBe(true);
    const { container } = render(<GarminZonesCard seconds={[0, 0, 0, 0, 0]} />);
    expect(container.innerHTML).toBe("");
  });
});

describe("stride series", () => {
  it("converts FIT millimetres to centimetres for the chart", () => {
    const series: GarminSeries = {
      step_sec: 5,
      hr: [140, 141],
      speed: null,
      alt: null,
      cad: null,
      pwr: null,
      dist: null,
      stride: [869, null],
    };
    const pts = buildPoints(series);
    expect(pts[0].stride).toBeCloseTo(86.9, 5);
    expect(pts[1].stride).toBeNull();
    // Streams parsed before the stride channel existed have none.
    const { stride: _omit, ...old } = series;
    void _omit;
    expect(buildPoints(old)[0].stride).toBeNull();
  });
});

describe("Vo2MaxTrendCard", () => {
  const rows = [
    { date: "2026-11-01", sport: "running", vo2max: 43.2 },
    { date: "2026-11-20", sport: "running", vo2max: 44.0 },
    { date: "2026-12-02", sport: "running", vo2max: 44.9 },
    { date: "2026-12-02", sport: "cycling", vo2max: 50.5 },
  ];

  it("labels the estimate, shows the latest value and the change over the range", () => {
    render(<Vo2MaxTrendCard rows={rows} rangeLabel="Last 90 days" />);
    const card = screen.getByTestId("vo2max-card");
    expect(within(card).getByText("Garmin VO2 max (est.)")).toBeTruthy();
    expect(card.textContent).toContain("Last 90 days");
    expect(card.textContent).toContain("44.9");
    expect(card.textContent).toContain("Dec 2");
    expect(card.textContent).toContain("+1.7 over range");
    expect(card.textContent).toMatch(/not a lab test/);
  });

  it("renders nothing without data", () => {
    const { container } = render(<Vo2MaxTrendCard rows={[]} rangeLabel="2026" />);
    expect(container.innerHTML).toBe("");
  });

  it("folds rows into one point per day with a column per sport, running first", () => {
    const { data, sports } = pivotVo2Rows([rows[3], ...rows.slice(0, 3)]);
    expect(sports).toEqual(["running", "cycling"]);
    expect(data).toEqual([
      { date: "2026-11-01", running: 43.2 },
      { date: "2026-11-20", running: 44 },
      { date: "2026-12-02", running: 44.9, cycling: 50.5 },
    ]);
  });

  it("shows a single reading without a change figure", () => {
    render(<Vo2MaxTrendCard rows={[rows[0]]} rangeLabel="2026" />);
    expect(screen.getByTestId("vo2max-card").textContent).not.toContain("over range");
  });
});
