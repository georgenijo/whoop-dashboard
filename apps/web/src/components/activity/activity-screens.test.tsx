import { cleanup, fireEvent, render, screen, within } from "@testing-library/react";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import type { ActivityWeek } from "@/app/api/ios/activity/contract";
import { buildLog } from "@/lib/activity/log";
import { buildMetricHistory } from "@/lib/activity/metric-history";
import { buildRunDetail } from "@/lib/activity/run-detail";
import type { MetricPageData, YearPageData, ActivityPageData } from "@/lib/activity/server";
import { addDaysKey } from "@/lib/activity/format";
import { buildYear } from "@/lib/activity/year";
import type { WorkoutDetailResponse } from "@/lib/ios/workout-detail";

const replace = vi.fn();
let search = new URLSearchParams();
vi.mock("next/navigation", () => ({
  useRouter: () => ({ replace, push: vi.fn(), refresh: vi.fn() }),
  usePathname: () => "/activity",
  useSearchParams: () => search,
}));

// The route plate loads its tiles after mount; the tests never reach the network.
vi.mock("maplibre-gl", () => ({ default: { Map: vi.fn() } }));

import ActivityScreen from "./ActivityScreen";
import LoadMore from "./LoadMore";
import MetricHistoryScreen from "./MetricHistoryScreen";
import RunScreen from "./RunScreen";
import YearScreen from "./YearScreen";

/** Reports every observed element as 1000 by 700, so grounds and plates lay themselves out. */
class FakeResizeObserver {
  constructor(private callback: (entries: { contentRect: { width: number; height: number } }[]) => void) {}
  observe() {
    this.callback([{ contentRect: { width: 1000, height: 700 } }]);
  }
  unobserve() {}
  disconnect() {}
}

beforeEach(() => {
  replace.mockReset();
  search = new URLSearchParams();
  vi.stubGlobal("ResizeObserver", FakeResizeObserver);
  vi.stubGlobal("fetch", vi.fn(() => Promise.reject(new Error("offline"))));
  vi.stubGlobal(
    "matchMedia",
    vi.fn(() => ({ matches: false, addEventListener: vi.fn(), removeEventListener: vi.fn() })),
  );
});
afterEach(() => {
  cleanup();
  vi.unstubAllGlobals();
});

const TODAY = "2026-12-09";
const MILE = 1609.344;

function session(id: string, date: string, over: Record<string, unknown> = {}) {
  return {
    id,
    date,
    start: null,
    sport: "Running",
    duration_sec: 1800,
    distance_m: 3 * MILE,
    strain: 8,
    avg_hr: 150,
    sources: [],
    has_route: false,
    ...over,
  };
}

function week(start: string, sessions: ReturnType<typeof session>[], over: Partial<ActivityWeek> = {}): ActivityWeek {
  return {
    start,
    end: addDaysKey(start, 6),
    is_current: start === "2026-12-07",
    sessions: sessions as never,
    totals: {
      sessions: sessions.length,
      duration_sec: sessions.reduce((n, s) => n + s.duration_sec, 0),
      run_distance_m: sessions.reduce((n, s) => n + (s.distance_m ?? 0), 0),
    },
    recovery_avg: 60,
    sleep_avg_hours: 7,
    steps: [],
    ...over,
  };
}

const series = Array.from({ length: 12 }, (_, i) => ({ start: addDaysKey("2026-09-21", i * 7), distance_m: 4000 + i * 1000 }));

function activityData(over: Partial<ActivityPageData> = {}): ActivityPageData {
  const weeks = [
    week("2026-12-07", [session("a", "2026-12-08", { strain: 12.4, distance_m: 5.2 * MILE }), session("b", "2026-12-07", { sport: "Weightlifting", distance_m: null })]),
    week("2026-11-30", [session("c", "2026-12-01")]),
  ];
  const log = buildLog({
    weeks,
    runDistanceByWeek: series,
    records: { longest_run: null, biggest_run_week: { start: "2026-12-07", distance_m: 5.2 * MILE, previous_best_m: 4 * MILE } },
    today: TODAY,
    lens: "all",
    unit: "mi",
  });
  return { today: TODAY, unit: "mi", lens: "all", weeks: 6, more: true, log, ...over };
}

describe("ActivityScreen", () => {
  it("is the hero week as figure, sessions as rows, history under a week heading, and a link to Year", () => {
    render(<ActivityScreen data={activityData()} />);
    expect(screen.getByRole("heading", { level: 1 }).textContent).toBe("Activity");
    expect(screen.getByLabelText("5.2 mi")).toBeInTheDocument();
    expect(screen.getByTestId("hero-caption").textContent).toContain("This week.");

    const heroWeek = within(screen.getByTestId("hero-week"));
    const run = heroWeek.getByRole("link", { name: /Run, 5\.20 mi/ });
    expect(run.getAttribute("href")).toBe("/workouts/a");
    expect(heroWeek.getByText("Dec 8")).toBeInTheDocument();
    expect(heroWeek.getByText("strain 12.4")).toBeInTheDocument();

    expect(screen.getByRole("heading", { name: "November 30 to December 6" })).toBeInTheDocument();
    expect(screen.getByRole("link", { name: /Year in review/ }).getAttribute("href")).toBe("/activity/year");
  });

  it("offers the four lenses as links, with the current one selected", () => {
    render(<ActivityScreen data={activityData()} />);
    const hrefs = ["All sessions", "Runs", "Steps", "Other"].map((name) => screen.getByRole("link", { name }).getAttribute("href"));
    expect(hrefs).toEqual(["/activity", "/activity?lens=runs", "/activity?lens=steps", "/activity?lens=other"]);
  });

  it("draws the running ground with the previous best line", () => {
    render(<ActivityScreen data={activityData()} />);
    expect(screen.getByRole("img", { name: /Running distance over the last 12 weeks\. Previous best 4\.0 mi/ })).toBeInTheDocument();
  });

  it("leaves the ground plain when there is no running to draw", () => {
    const data = activityData();
    data.log = { ...data.log, landform: null };
    render(<ActivityScreen data={data} />);
    expect(screen.queryByRole("img", { name: /Running distance/ })).toBeNull();
  });
});

describe("ActivityScreen, Steps lens", () => {
  function stepsData(): ActivityPageData {
    const day = (date: string, steps: number, distance_m: number | null) => ({ date, steps, distance_m });
    const weeks = [
      week("2026-12-07", [], { steps: [day("2026-12-07", 10_000, 7200), day("2026-12-08", 4_000, null)] }),
      week("2026-11-30", [], { steps: [day("2026-12-01", 8_000, 6000), day("2026-12-02", 10_000, 8000)] }),
    ];
    const stepsByWeek = Array.from({ length: 12 }, (_, i) => ({ start: addDaysKey("2026-09-21", i * 7), avg_steps: 6000 + i * 100 }));
    const log = buildLog({ weeks, runDistanceByWeek: series, stepsByWeek, records: { longest_run: null, biggest_run_week: null }, today: TODAY, lens: "steps", unit: "mi" });
    return { today: TODAY, unit: "mi", lens: "steps", weeks: 6, more: false, log };
  }

  it("is the daily average, a row per day with its distance, and week headings that open Steps history", () => {
    render(<ActivityScreen data={stepsData()} />);
    expect(screen.getByLabelText("7,000")).toBeInTheDocument();
    expect(screen.getByTestId("hero-caption").textContent).toContain("Steps a day, this week.");

    const heroWeek = within(screen.getByTestId("hero-week"));
    expect(heroWeek.getByText("10,000 steps")).toBeInTheDocument();
    expect(heroWeek.getByText("4.5 mi")).toBeInTheDocument();
    expect(heroWeek.getByText("4,000 steps")).toBeInTheDocument();

    const heading = screen.getByRole("link", { name: "November 30 to December 6" });
    expect(heading.getAttribute("href")).toBe("/history/steps");
    expect(screen.getByText("Averaged 9,000 steps a day.")).toBeInTheDocument();
  });

  it("draws the daily-average ground, named for steps", () => {
    render(<ActivityScreen data={stepsData()} />);
    expect(screen.getByRole("img", { name: /Steps a day over the last 12 weeks\. 12-week avg 6,550 a day/ })).toBeInTheDocument();
    expect(screen.queryByRole("img", { name: /Running distance/ })).toBeNull();
  });

  it("marks Steps as the selected lens", () => {
    render(<ActivityScreen data={stepsData()} />);
    expect(screen.getByRole("link", { name: "Steps" }).getAttribute("aria-current")).not.toBeNull();
  });
});

describe("LoadMore", () => {
  it("asks for the next page of weeks through the URL", () => {
    search = new URLSearchParams("lens=runs");
    render(<LoadMore weeks={6} pageSize={6} more />);
    fireEvent.click(screen.getByRole("button", { name: "Earlier weeks" }));
    expect(replace).toHaveBeenCalledTimes(1);
    const url = new URL(replace.mock.calls[0][0] as string, "http://localhost");
    expect(url.pathname).toBe("/activity");
    expect(url.searchParams.get("weeks")).toBe("12");
    expect(url.searchParams.get("lens")).toBe("runs");
  });

  it("does not ask twice for the same page", () => {
    render(<LoadMore weeks={6} pageSize={6} more />);
    const button = screen.getByRole("button", { name: "Earlier weeks" });
    fireEvent.click(button);
    fireEvent.click(button);
    expect(replace).toHaveBeenCalledTimes(1);
  });

  it("says the history is complete when there is no more", () => {
    render(<LoadMore weeks={6} pageSize={6} more={false} />);
    expect(screen.queryByRole("button")).toBeNull();
    expect(screen.getByText("That is every week on record.")).toBeInTheDocument();
  });
});

describe("YearScreen", () => {
  function yearData(): YearPageData {
    const weeks = Array.from({ length: 50 }, (_, i) => week(addDaysKey("2025-12-29", i * 7), [session(`s${i}`, addDaysKey("2025-12-29", i * 7))])).reverse();
    return {
      today: TODAY,
      unit: "mi",
      model: buildYear({
        year: { year: 2026, sessions: 262, duration_sec: 400 * 3600, run_distance_m: 120 * MILE, sports: [{ sport: "Walking", sessions: 129 }] } as never,
        records: {
          longest_run: { workout_id: "w9", date: "2026-10-04", distance_m: 8.2 * MILE, previous_best_m: null },
          biggest_run_week: { start: "2026-09-28", distance_m: 21 * MILE, previous_best_m: null },
        },
        weeks,
        unit: "mi",
        today: TODAY,
      }),
    };
  }

  it("leads with sessions this year, then records with dates, and no vitals", () => {
    render(<YearScreen data={yearData()} />);
    expect(screen.getByRole("heading", { level: 1 }).textContent).toBe("Year");
    expect(screen.getByLabelText("262")).toBeInTheDocument();
    expect(screen.getByTestId("hero-caption").textContent).toContain("Sessions in 2026.");
    expect(screen.getByRole("link", { name: /Longest run/ }).getAttribute("href")).toBe("/workouts/w9");
    expect(screen.getByText("Sunday, October 4")).toBeInTheDocument();
    expect(screen.getByText("Hardest session, by strain")).toBeInTheDocument();
    expect(screen.queryByText(/Resting heart rate|Heart rate variability/)).toBeNull();
    expect(screen.getByRole("link", { name: /Activity/ }).getAttribute("href")).toBe("/activity");
  });

  it("draws the month ruler under the weekly ground", () => {
    render(<YearScreen data={yearData()} />);
    const ground = screen.getByRole("img", { name: /Sessions each week of the year/ });
    expect(ground).toBeInTheDocument();
  });
});

describe("MetricHistoryScreen", () => {
  const points = Array.from({ length: 30 }, (_, i) => ({ day: addDaysKey(TODAY, -(29 - i)), value: 40 + (i % 5) * 10 }));

  function metricData(over: Partial<MetricPageData> = {}): MetricPageData {
    return {
      kind: "recovery",
      window: 30,
      today: TODAY,
      model: buildMetricHistory({ kind: "recovery", window: 30, series: { points, unit: "%", decimals: 0 }, related: [], today: TODAY }),
      ...over,
    };
  }

  it("makes the average the figure and lists the best and lowest days", () => {
    render(<MetricHistoryScreen data={metricData()} />);
    expect(screen.getByRole("heading", { level: 1 }).textContent).toBe("Recovery");
    expect(screen.getByLabelText("60 %")).toBeInTheDocument();
    expect(screen.getByTestId("hero-caption").textContent).toContain("Your 30-day average.");
    expect(screen.getByText("Best day")).toBeInTheDocument();
    expect(screen.getByText("Lowest day")).toBeInTheDocument();
    expect(screen.getByRole("link", { name: /Today/ }).getAttribute("href")).toBe("/");
  });

  it("offers 30 days, 90 days and a year, keeping the metric in the link", () => {
    render(<MetricHistoryScreen data={metricData({ kind: "sleep" })} />);
    expect(screen.getByRole("link", { name: "30 days" }).getAttribute("href")).toBe("/history/sleep?range=30d");
    expect(screen.getByRole("link", { name: "90 days" }).getAttribute("href")).toBe("/history/sleep?range=90d");
    expect(screen.getByRole("link", { name: "Year" }).getAttribute("href")).toBe("/history/sleep?range=1y");
  });

  it("says so when the window has no readings", () => {
    render(<MetricHistoryScreen data={metricData({ kind: "steps", model: null })} />);
    expect(screen.getByText("No steps readings in this window yet.")).toBeInTheDocument();
  });
});

describe("RunScreen", () => {
  function workout(over: Record<string, unknown> = {}): WorkoutDetailResponse {
    return {
      id: "w1",
      date: "2026-12-06",
      sport: "Running",
      source: "whoop",
      start_local: "2026-12-06T09:40:00",
      end_local: null,
      duration_sec: 2520,
      strain: 14.2,
      avg_hr: 150,
      max_hr: 180,
      kilojoule: null,
      distance_m: null,
      zones: { z1_ms: 0, z2_ms: 300_000, z3_ms: 900_000, z4_ms: 300_000, z5_ms: 0 },
      hr_series: null,
      profile: { max_hr: 190, resting_hr: 50 },
      derived: null,
      ...over,
    } as WorkoutDetailResponse;
  }
  const context = { unit: "mi" as const, records: { longest_run: null, biggest_run_week: null }, today: TODAY, weeks: [], runDistanceByWeek: series, dayStrain: null };

  it("collapses the plate without a route and leads with the session", () => {
    const model = buildRunDetail(workout({ sport: "Weightlifting", duration_sec: 2700 }), context);
    render(<RunScreen model={model} />);
    expect(screen.queryByTestId("route-plate")).toBeNull();
    expect(screen.getByRole("heading", { level: 1 }).textContent).toBe("Weightlifting");
    expect(screen.getByText("Sunday, December 6")).toBeInTheDocument();
    expect(screen.getByTestId("hero-caption").textContent).toContain("45 min of weightlifting.");
    const capsule = screen.getByRole("link", { name: /Ask Coach about this session/ });
    expect(capsule.getAttribute("href")).toBe("/coach");
  });

  it("lists zone minutes as one-line rows, highest zone first", () => {
    const model = buildRunDetail(workout({ sport: "Weightlifting" }), context);
    render(<RunScreen model={model} />);
    const lines = within(screen.getByTestId("zones")).getAllByLabelText(/^Zone/);
    expect(lines.map((l) => l.getAttribute("aria-label"))).toEqual(["Zone 4, 5 minutes", "Zone 3, 15 minutes", "Zone 2, 5 minutes"]);
  });

  it("with a route puts the plate on the left page and the numbers on the right", () => {
    const n = 100;
    const garmin = {
      distance_m: 3 * MILE,
      avg_hr: 146,
      max_hr: 170,
      avg_pace_sec_per_km: 500,
      route: { points: Array.from({ length: 40 }, (_, i) => [40 + i * 0.0008, -75]) },
      series: {
        step_sec: 5,
        hr: Array.from({ length: n }, (_, i) => 125 + i * 0.4),
        alt: Array.from({ length: n }, (_, i) => 20 + (i % 10)),
        dist: Array.from({ length: n }, (_, i) => (i / (n - 1)) * 3 * MILE),
      },
      laps: [],
    };
    const model = buildRunDetail(workout({ garmin }), context);
    render(<RunScreen model={model} />);
    expect(screen.getByTestId("route-plate")).toBeInTheDocument();
    expect(screen.getByRole("heading", { level: 1 }).textContent).toBe("Run");
    expect(screen.getByRole("link", { name: /Activity/ }).getAttribute("href")).toBe("/activity");
    expect(screen.getByLabelText("3.00 mi")).toBeInTheDocument();
    expect(screen.getByRole("link", { name: /Ask Coach about this run/ })).toBeInTheDocument();
    // Pace, heart rate and strain are rows on the right page.
    expect(screen.getByText("Average pace per mile")).toBeInTheDocument();
    expect(screen.getByText("Average heart rate")).toBeInTheDocument();
    expect(screen.getByText("Strain")).toBeInTheDocument();
  });
});
