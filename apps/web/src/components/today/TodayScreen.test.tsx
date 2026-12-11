import { cleanup, fireEvent, render, screen, within } from "@testing-library/react";
import { afterEach, describe, expect, it } from "vitest";
import type { GroundSeries, TodayFacts } from "@/lib/coach-ds/today-copy";
import { groundSeries, landformReadings, landformSamples } from "@/lib/coach-ds/today-copy";
import type { TodayPageData } from "@/lib/today-page";
import TodayScreen, { TodayFallback } from "./TodayScreen";
import { insetFor } from "./TodayGround";
import TodayNudge from "./TodayNudge";

afterEach(cleanup);

const TODAY = "2026-12-09";

const FACTS: TodayFacts = {
  today: TODAY,
  score: 52,
  scoreDate: TODAY,
  isFallback: false,
  recoveryAverage: 61,
  sleepHours: 6.1,
  sleepNeedHours: 8.2,
  hrv: 48,
  hrvChange: -3,
  hrvAverage: 55,
  rhr: 58,
  rhrChange: 2,
  rhrAverage: 54,
  strain: 12.3,
  strainDay: "2026-12-08",
  hardest: { kind: "unknown" },
  stepsToday: 4210,
  stepsYesterday: 9876,
  yesterdayWorkouts: [],
  yesterday: "2026-12-08",
};

// Twelve days of readings ending on the 9th.
const TREND = Array.from({ length: 12 }, (_, i) => {
  const day = new Date(Date.UTC(2026, 11, 9 - (11 - i)));
  return { date: day.toISOString().slice(0, 10), recovery_score: 40 + i * 3 };
});

/** The same twelve days as a row's series on the ground. */
const rowSeries = (id: GroundSeries["id"], name: string): GroundSeries =>
  groundSeries({ id, name, points: TREND.map((t, i) => ({ date: t.date, value: 5 + i })), today: TODAY, unit: null });

function ground(ids: GroundSeries["id"][] = ["recovery", "sleep", "strain", "hrv", "rhr", "steps"]): TodayPageData["landform"] {
  const samples = landformSamples(TREND, TODAY);
  const readings = landformReadings(samples, TODAY);
  const recovery: GroundSeries = { id: "recovery", name: "Recovery", samples, readings, average: 61, averageLabel: "Average 61", endLabel: "Today" };
  return { samples, readings, series: ids.map((id) => (id === "recovery" ? recovery : rowSeries(id, id))) };
}

function data(over: Partial<Omit<TodayPageData, "facts">> & { facts?: Partial<TodayFacts> } = {}): TodayPageData {
  return {
    today: TODAY,
    tz: "UTC",
    distanceUnit: "km",
    context: { distanceUnit: "km", tz: "UTC" },
    landform: ground(),
    workouts: [],
    ...over,
    facts: { ...FACTS, ...over.facts },
  };
}

describe("TodayScreen", () => {
  it("is the one page: title, date, the figure, and a caption that says what the figure is", () => {
    render(<TodayScreen data={data()} />);
    expect(screen.getByRole("heading", { level: 1 }).textContent).toBe("Today");
    expect(screen.getByText("Wednesday, December 9")).toBeTruthy();
    const figure = screen.getByRole("link", { name: /Recovery, 52 percent/ });
    expect(figure.getAttribute("href")).toBe("/history/recovery");
    const caption = screen.getByTestId("hero-caption");
    expect(caption.textContent).toContain("Moderate recovery.");
    expect(caption.textContent).toContain("6.1 hours of sleep");
    expect(caption.textContent).toContain("9 below your 30-day average.");
  });

  it("has the five rows, each a link to its page, in the spec's order", () => {
    render(<TodayScreen data={data()} />);
    const rows = within(screen.getByRole("region", { name: "Today in numbers" }));
    const hrefs = rows.getAllByRole("link").map((a) => a.getAttribute("href"));
    expect(hrefs).toEqual(["/history/sleep", "/history/hrv", "/history/rhr", "/history/strain", "/history/steps", "/coach"]);
    expect(rows.getByText("Heart rate variability")).toBeTruthy();
    expect(rows.getByText("Resting heart rate")).toBeTruthy();
    expect(rows.getByText("Strain on Tuesday")).toBeTruthy();
    expect(rows.getByText("9,876 yesterday")).toBeTruthy();
  });

  it("says plainly when there are no workouts, and lists today's when there are", () => {
    const { unmount } = render(<TodayScreen data={data()} />);
    expect(screen.getByText("No workouts yet today")).toBeTruthy();
    unmount();
    render(
      <TodayScreen
        data={data({
          workouts: [
            { id: "w/1", sport: "running", startTimeIso: "2026-12-09T07:05:00.000Z", durationSec: 2400, distanceM: 5000, avgHr: 150, strain: 11 },
          ],
        })}
      />,
    );
    expect(screen.queryByText("No workouts yet today")).toBeNull();
    const link = screen.getByRole("link", { name: /Running/ });
    expect(link.getAttribute("href")).toBe("/workouts/w%2F1");
    expect(link.textContent).toContain("7:05 AM, 40m, 150 bpm");
  });

  it("offers one capsule: Review with Coach", () => {
    render(<TodayScreen data={data()} />);
    const capsule = screen.getByRole("link", { name: "Review with Coach" });
    expect(capsule.getAttribute("href")).toBe("/coach");
  });

  it("with no reading shows no figure and no landform, and invents nothing", () => {
    const empty = data({
      facts: {
        score: null,
        scoreDate: null,
        recoveryAverage: null,
        sleepHours: null,
        hrv: null,
        rhr: null,
        strain: null,
        stepsToday: null,
        stepsYesterday: null,
      },
      landform: { samples: [], readings: { days: 30, readings: [] }, series: [] },
    });
    const { container } = render(<TodayScreen data={empty} />);
    expect(screen.queryByRole("link", { name: /Recovery, \d+ percent/ })).toBeNull();
    expect(screen.getByLabelText("Recovery, no reading yet")).toBeTruthy();
    expect(screen.getByTestId("hero-caption").textContent).toContain("No reading yet.");
    expect(container.querySelector("svg")).toBeNull();
    expect(screen.getByText("Not recorded yet")).toBeTruthy();
    // Heart rate variability and resting heart rate each say so, in their own row.
    expect(screen.getAllByText("No reading yet")).toHaveLength(2);
  });

  it("owns up to a fallback day", () => {
    render(<TodayScreen data={data({ facts: { isFallback: true, scoreDate: "2026-12-07", score: 71 } })} />);
    expect(screen.getByTestId("hero-caption").textContent).toContain("Today’s reading hasn’t arrived.");
    expect(screen.getByTestId("hero-caption").textContent).toContain("This is Monday’s");
  });

  it("draws the nudge under the date when one is given", () => {
    render(
      <TodayScreen
        data={data()}
       
        nudge={
          <TodayNudge href="/settings" action="Reconnect">
            Your Whoop connection expired.
          </TodayNudge>
        }
      />,
    );
    expect(screen.getByText("Your Whoop connection expired.")).toBeTruthy();
    expect(screen.getByRole("link", { name: /^Reconnect/ }).getAttribute("href")).toBe("/settings");
  });
});

describe("TodayFallback", () => {
  it("shows only the title and the day, with no figure or sentence", () => {
    render(<TodayFallback day={TODAY} />);
    expect(screen.getByTestId("today-loading").getAttribute("aria-busy")).toBe("true");
    expect(screen.getByRole("heading", { level: 1 }).textContent).toBe("Today");
    expect(screen.getByText("Wednesday, December 9")).toBeTruthy();
    expect(screen.queryByText(/No reading/)).toBeNull();
  });
});

describe("insetFor", () => {
  it("is 24 on a phone, 32 between, 48 on two pages", () => {
    expect([0, 390, 599].map(insetFor)).toEqual([24, 24, 24]);
    expect([600, 899].map(insetFor)).toEqual([32, 32]);
    expect([900, 1440].map(insetFor)).toEqual([48, 48]);
  });
});

describe("TodayScreen on an Apple Health main device", () => {
  it("Apple Health main device with no score leads with HRV, then resting heart rate", () => {
    render(
      <TodayScreen
        data={data({ facts: { score: null, scoreDate: null, hrv: 48.4, rhr: 55, vitalsHero: true } })}
      />,
    );
    const link = screen.getByRole("link", { name: /HRV 48 ms/ });
    expect(link.getAttribute("href")).toBe("/history/hrv");
    expect(link.textContent).toContain("ms");
    const caption = screen.getByTestId("hero-caption").textContent ?? "";
    expect(caption).toContain("Resting heart rate 55 bpm");
    expect(caption).toContain("Coach’s recovery score appears after a few days of Apple Watch data.");
    expect(screen.queryByTestId("hero-note")).toBeNull();
  });

  it("a recovery score Coach calculated from Apple Health says so", () => {
    render(
      <TodayScreen
        data={data({ facts: { score: 62, hrv: 48.4, rhr: 55, vitalsHero: true, scoreNote: "Calculated by Coach from Apple Health." } })}
      />,
    );
    expect(screen.getByRole("link", { name: /Recovery, 62 percent/ })).toBeTruthy();
    expect(screen.getByTestId("hero-note").textContent).toBe("Calculated by Coach from Apple Health.");
  });

  it("a Whoop score carries no note", () => {
    render(<TodayScreen data={data({ facts: { score: 62 } })} />);
    expect(screen.queryByTestId("hero-note")).toBeNull();
  });

  it("without the flag a missing score keeps today's empty state", () => {
    render(
      <TodayScreen
        data={data({ facts: { score: null, scoreDate: null, hrv: 48, rhr: 55 } })}
      />,
    );
    expect(screen.getByLabelText("Recovery, no reading yet")).toBeTruthy();
    expect(screen.getByTestId("hero-caption").textContent).toContain("No reading yet.");
  });

  it("a score still wins over vitals", () => {
    render(<TodayScreen data={data({ facts: { vitalsHero: true } })} />);
    expect(screen.getByRole("link", { name: /Recovery, 52 percent/ })).toBeTruthy();
  });

  it("no main device shows the choose-device prompt linking to Settings → Devices, with no recovery content", () => {
    render(<TodayScreen data={data({ needsMainDevice: true })} />);
    expect(screen.getByTestId("today-choose-device")).toBeTruthy();
    expect(screen.getByText("Choose your main device.")).toBeTruthy();
    expect(screen.getByRole("link", { name: /Choose your device/ }).getAttribute("href")).toBe("/settings#devices");
    expect(screen.queryByTestId("hero-caption")).toBeNull();
    expect(screen.queryByText("No workouts yet today")).toBeNull();
  });
});

describe("TodayScreen range", () => {
  const groundOf = (container: HTMLElement) => container.querySelector("[data-front]");
  const row = (container: HTMLElement, series: string) => container.querySelector(`[data-series='${series}']`) as HTMLElement;

  it("stands recovery in front, and marks no row for it: the hero is recovery's", () => {
    const { container } = render(<TodayScreen data={data()} />);
    expect(groundOf(container)?.getAttribute("data-front")).toBe("recovery");
    expect(screen.queryByTestId("row-mark")).toBeNull();
  });

  it("brings a row's series forward while a mouse is on the row, and puts recovery back when it leaves the rows", () => {
    const { container } = render(<TodayScreen data={data()} />);
    fireEvent.pointerEnter(row(container, "hrv"), { pointerType: "mouse" });
    expect(groundOf(container)?.getAttribute("data-front")).toBe("hrv");
    expect(within(row(container, "hrv")).getByTestId("row-mark")).toBeTruthy();
    expect(screen.getAllByTestId("row-mark")).toHaveLength(1);
    fireEvent.pointerEnter(row(container, "strain"), { pointerType: "mouse" });
    expect(groundOf(container)?.getAttribute("data-front")).toBe("strain");
    fireEvent.pointerLeave(row(container, "strain").parentElement as HTMLElement, { pointerType: "mouse" });
    expect(groundOf(container)?.getAttribute("data-front")).toBe("recovery");
    expect(screen.queryByTestId("row-mark")).toBeNull();
  });

  it("leaves the ground alone under a finger: on a phone a row is only a link", () => {
    const { container } = render(<TodayScreen data={data()} />);
    fireEvent.pointerEnter(row(container, "sleep"), { pointerType: "touch" });
    expect(groundOf(container)?.getAttribute("data-front")).toBe("recovery");
  });

  it("keeps every row a link whatever stands in front", () => {
    const { container } = render(<TodayScreen data={data()} />);
    fireEvent.pointerEnter(row(container, "sleep"), { pointerType: "mouse" });
    expect(within(row(container, "sleep")).getByRole("link").getAttribute("href")).toBe("/history/sleep");
  });

  it("a row with no series on the ground changes nothing", () => {
    const { container } = render(<TodayScreen data={data({ landform: ground(["recovery", "sleep"]) })} />);
    fireEvent.pointerEnter(row(container, "strain"), { pointerType: "mouse" });
    expect(groundOf(container)?.getAttribute("data-front")).toBe("recovery");
    expect(screen.queryByTestId("row-mark")).toBeNull();
  });

  it("with no recovery to draw, the first series that can be drawn leads and its row is marked", () => {
    const { container } = render(
      <TodayScreen data={data({ facts: { score: null, scoreDate: null }, landform: ground(["sleep", "hrv"]) })} />,
    );
    expect(groundOf(container)?.getAttribute("data-front")).toBe("sleep");
    expect(within(row(container, "sleep")).getByTestId("row-mark")).toBeTruthy();
  });
});
