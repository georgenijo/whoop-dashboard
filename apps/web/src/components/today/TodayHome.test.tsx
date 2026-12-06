import { cleanup, render, screen, within } from "@testing-library/react";
import { afterEach, describe, expect, it } from "vitest";
import { buildDayDetail, type DayDetailInput } from "@/lib/analytics/dayDetail";
import type { TodayHomeData } from "@/lib/today-home";
import TodayHome, { formatTodayLong } from "./TodayHome";

const TODAY = "2026-12-06"; // a Sunday

afterEach(cleanup);

function data(over: Partial<DayDetailInput> = {}, extra: Partial<TodayHomeData> = {}): TodayHomeData {
  return {
    today: TODAY,
    day: buildDayDetail({
      date: TODAY,
      today: TODAY,
      tz: "UTC",
      recovery: null,
      sleep: null,
      naps: [],
      cycle: null,
      workouts: [],
      journal: [],
      datesWithData: [],
      ...over,
    }),
    steps: null,
    sources: {},
    ...extra,
  };
}

function view(d: TodayHomeData, dayDetailEnabled = true) {
  return render(
    <TodayHome
      data={d}
      dayDetailEnabled={dayDetailEnabled}
      insight={<div data-testid="insight-slot">insight</div>}
      history={<div data-testid="history-slot">history</div>}
    />,
  );
}

const FULL: Partial<DayDetailInput> = {
  recovery: { date: TODAY, recovery_score: 72, hrv: 64, rhr: 51, spo2: 97, skin_temp: 33.5 },
  sleep: {
    date: TODAY, in_bed_ms: 27_000_000, light_ms: 12_600_000, deep_ms: 5_400_000, rem_ms: 5_400_000,
    awake_ms: 3_600_000, sleep_need_ms: 28_800_000, performance: 88, efficiency: 90, consistency: 70,
    disturbances: 4, respiratory_rate: 15, start_local: "2026-12-05T23:30:00", end_local: "2026-12-06T07:00:00",
  },
  cycle: { date: TODAY, strain: 7.4, kilojoule: 6000, avg_hr: 70, max_hr: 150 },
  workouts: [
    { id: "w/early", date: TODAY, sport: "Running", duration_sec: 1800, avg_hr: 150, max_hr: 175, strain: 8.1, kilojoule: 1500, distance_m: 5000, start_utc: "2026-12-06T07:00:00Z" },
    { id: "w-late", date: TODAY, sport: "Cycling", duration_sec: 3600, avg_hr: 130, max_hr: 160, strain: 6, kilojoule: 2000, distance_m: null, start_utc: "2026-12-06T17:30:00Z" },
  ],
  journal: [{ date: TODAY, title: "Felt good", content: "Slept well", mood: "great", tags: "caffeine" }],
  datesWithData: ["2026-12-06", "2026-12-05", "2026-12-03"],
};

describe("TodayHome", () => {
  it("formats the long local date", () => {
    expect(formatTodayLong("2026-12-06")).toBe("Sunday, December 6");
  });

  it("renders the header, readings tiles linking to their pages, and the slots", () => {
    view(data(FULL, { steps: { count: 8421, source: "whoop" } }));
    expect(screen.getByRole("heading", { level: 1 }).textContent).toBe("Today");
    expect(screen.getByText("Sunday, December 6")).toBeTruthy();
    expect(screen.getByTestId("insight-slot")).toBeTruthy();
    expect(screen.getByTestId("history-slot")).toBeTruthy();

    const tile = (id: string) => document.querySelector(`[data-tile="${id}"]`) as HTMLAnchorElement;
    expect(tile("recovery").getAttribute("href")).toBe("/recovery");
    expect(tile("sleep").getAttribute("href")).toBe("/sleep");
    expect(tile("strain").getAttribute("href")).toBe("/strain");
    expect(tile("steps").getAttribute("href")).toBe("/steps");

    expect(within(tile("recovery")).getByText("72%")).toBeTruthy();
    expect(within(tile("recovery")).getByText("Green")).toBeTruthy();
    expect(within(tile("recovery")).getByText(/HRV 64 ms · RHR 51 bpm/)).toBeTruthy();
    expect(within(tile("sleep")).getByText("6h 30m")).toBeTruthy();
    expect(within(tile("sleep")).getByText("88% performance")).toBeTruthy();
    expect(within(tile("strain")).getByText("7.4")).toBeTruthy();
    expect(within(tile("strain")).getByText("1,434 kcal")).toBeTruthy();
    expect(within(tile("steps")).getByText("8,421")).toBeTruthy();
  });

  it("lists today's workouts newest first, each linking to its page", () => {
    view(data(FULL));
    const section = screen.getByRole("region", { name: "Today’s workouts" });
    const links = within(section).getAllByRole("link");
    expect(links.map((l) => l.getAttribute("href"))).toEqual(["/workouts/w-late", "/workouts/w%2Fearly"]);
    expect(links[0].textContent).toMatch(/Cycling/);
    expect(links[0].textContent).toMatch(/5:30 PM/);
    expect(links[0].textContent).toMatch(/1h 00m · strain 6\.0 · 130 bpm avg/);
    expect(links[1].textContent).toMatch(/Running/);
    expect(links[1].textContent).toMatch(/5\.00 km/);
  });

  it("shows source badges only for workouts that have them", () => {
    view(data(FULL, { sources: { "w-late": ["whoop", "garmin"], "w/early": ["healthkit"] } }));
    const badges = screen.getAllByTestId("workout-sources");
    expect(badges).toHaveLength(2);
    expect(badges[0].textContent).toMatch(/Garmin/);
    expect(badges[1].textContent).toMatch(/Apple/);
  });

  it("shows quiet empty states when nothing has synced today", () => {
    view(data());
    expect(screen.getByText("Not scored yet")).toBeTruthy();
    expect(screen.getAllByText("Waiting for today’s data")).toHaveLength(3);
    expect(screen.getByText("No workouts yet today.")).toBeTruthy();
    expect(screen.queryByRole("region", { name: "Today’s journal" })).toBeNull();
    // Tiles stay tappable even when empty.
    expect(document.querySelector('[data-tile="recovery"]')?.getAttribute("href")).toBe("/recovery");
  });

  it("renders today's journal only when there are entries", () => {
    view(data(FULL));
    const journal = screen.getByRole("region", { name: "Today’s journal" });
    expect(within(journal).getByText("Felt good")).toBeTruthy();
    expect(within(journal).getByText("Slept well")).toBeTruthy();
    expect(within(journal).getByText("caffeine")).toBeTruthy();
  });

  it("history is a collapsed disclosure", () => {
    view(data(FULL));
    const details = document.querySelector("details.overview-disclosure") as HTMLDetailsElement;
    expect(details).not.toBeNull();
    expect(details.open).toBe(false);
    expect(within(details).getByText("History")).toBeTruthy();
    expect(within(details).getByTestId("history-slot")).toBeTruthy();
  });

  describe("earlier-days navigation (DAY_DETAIL)", () => {
    it("links to yesterday and offers earlier days with data, excluding today", () => {
      view(data(FULL));
      expect(screen.getByRole("link", { name: /^Yesterday/ }).getAttribute("href")).toBe("/day/2026-12-05");
      const select = screen.getByRole("combobox", { name: "Jump to an earlier day" }) as HTMLSelectElement;
      expect([...select.options].map((o) => o.value)).toEqual(["2026-12-05", "2026-12-03"]);
      expect(select.form?.getAttribute("action")).toBe("/day");
      expect(select.form?.getAttribute("method")).toBe("get");
    });

    it("yesterday link stays when no earlier day has data; the picker is hidden", () => {
      view(data());
      expect(screen.getByRole("link", { name: /^Yesterday/ }).getAttribute("href")).toBe("/day/2026-12-05");
      expect(screen.queryByRole("combobox")).toBeNull();
    });

    it("renders no day navigation when DAY_DETAIL is off", () => {
      view(data(FULL), false);
      expect(screen.queryByRole("navigation", { name: "Earlier days" })).toBeNull();
      expect(screen.queryByRole("link", { name: /Yesterday/ })).toBeNull();
      expect(screen.queryByRole("combobox")).toBeNull();
      expect(document.querySelector('a[href^="/day"]')).toBeNull();
    });
  });
});
