import { cleanup, render, screen, within } from "@testing-library/react";
import { afterEach, describe, expect, it } from "vitest";
import type { TodayFacts } from "@/lib/coach-ds/today-copy";
import { landformReadings, landformSamples } from "@/lib/coach-ds/today-copy";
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

function data(over: Partial<Omit<TodayPageData, "facts">> & { facts?: Partial<TodayFacts> } = {}): TodayPageData {
  const samples = landformSamples(TREND, TODAY);
  return {
    today: TODAY,
    tz: "UTC",
    distanceUnit: "km",
    context: { distanceUnit: "km", tz: "UTC" },
    landform: { samples, readings: landformReadings(samples, TODAY) },
    workouts: [],
    ...over,
    facts: { ...FACTS, ...over.facts },
  };
}

describe("TodayScreen", () => {
  it("is the one page: title, date, the figure, and a caption that says what the figure is", () => {
    render(<TodayScreen data={data()} dayDetailEnabled={false} />);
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
    render(<TodayScreen data={data()} dayDetailEnabled={false} />);
    const rows = within(screen.getByRole("region", { name: "Today in numbers" }));
    const hrefs = rows.getAllByRole("link").map((a) => a.getAttribute("href"));
    expect(hrefs).toEqual(["/history/sleep", "/history/hrv", "/history/rhr", "/history/strain", "/history/steps", "/coach"]);
    expect(rows.getByText("Heart rate variability")).toBeTruthy();
    expect(rows.getByText("Resting heart rate")).toBeTruthy();
    expect(rows.getByText("Strain on Tuesday")).toBeTruthy();
    expect(rows.getByText("9,876 yesterday")).toBeTruthy();
  });

  it("says plainly when there are no workouts, and lists today's when there are", () => {
    const { unmount } = render(<TodayScreen data={data()} dayDetailEnabled={false} />);
    expect(screen.getByText("No workouts yet today")).toBeTruthy();
    unmount();
    render(
      <TodayScreen
        data={data({
          workouts: [
            { id: "w/1", sport: "running", startTimeIso: "2026-12-09T07:05:00.000Z", durationSec: 2400, distanceM: 5000, avgHr: 150, strain: 11 },
          ],
        })}
        dayDetailEnabled={false}
      />,
    );
    expect(screen.queryByText("No workouts yet today")).toBeNull();
    const link = screen.getByRole("link", { name: /Running/ });
    expect(link.getAttribute("href")).toBe("/workouts/w%2F1");
    expect(link.textContent).toContain("7:05 AM, 40m, 150 bpm");
  });

  it("links to earlier days only when the day view exists", () => {
    const { unmount } = render(<TodayScreen data={data()} dayDetailEnabled={false} />);
    expect(screen.queryByText(/Yesterday and earlier days/)).toBeNull();
    unmount();
    render(<TodayScreen data={data()} dayDetailEnabled />);
    expect(screen.getByRole("link", { name: /Yesterday and earlier days/ }).getAttribute("href")).toBe("/day");
  });

  it("offers one capsule: Review with Coach", () => {
    render(<TodayScreen data={data()} dayDetailEnabled={false} />);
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
      landform: { samples: [], readings: { days: 30, readings: [] } },
    });
    const { container } = render(<TodayScreen data={empty} dayDetailEnabled={false} />);
    expect(screen.queryByRole("link", { name: /Recovery, \d+ percent/ })).toBeNull();
    expect(screen.getByLabelText("Recovery, no reading yet")).toBeTruthy();
    expect(screen.getByTestId("hero-caption").textContent).toContain("No reading yet.");
    expect(container.querySelector("svg")).toBeNull();
    expect(screen.getByText("Not recorded yet")).toBeTruthy();
    // Heart rate variability and resting heart rate each say so, in their own row.
    expect(screen.getAllByText("No reading yet")).toHaveLength(2);
  });

  it("owns up to a fallback day", () => {
    render(<TodayScreen data={data({ facts: { isFallback: true, scoreDate: "2026-12-07", score: 71 } })} dayDetailEnabled={false} />);
    expect(screen.getByTestId("hero-caption").textContent).toContain("Today’s reading hasn’t arrived.");
    expect(screen.getByTestId("hero-caption").textContent).toContain("This is Monday’s");
  });

  it("draws the nudge under the date when one is given", () => {
    render(
      <TodayScreen
        data={data()}
        dayDetailEnabled={false}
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

describe("TodayScreen with MULTI_DEVICE", () => {
  it("Apple Health main device with no score leads with HRV, then resting heart rate", () => {
    render(
      <TodayScreen
        data={data({ facts: { score: null, scoreDate: null, hrv: 48.4, rhr: 55, vitalsHero: true } })}
        dayDetailEnabled={false}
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
        dayDetailEnabled={false}
      />,
    );
    expect(screen.getByRole("link", { name: /Recovery, 62 percent/ })).toBeTruthy();
    expect(screen.getByTestId("hero-note").textContent).toBe("Calculated by Coach from Apple Health.");
  });

  it("a Whoop score carries no note", () => {
    render(<TodayScreen data={data({ facts: { score: 62 } })} dayDetailEnabled={false} />);
    expect(screen.queryByTestId("hero-note")).toBeNull();
  });

  it("without the flag a missing score keeps today's empty state", () => {
    render(
      <TodayScreen
        data={data({ facts: { score: null, scoreDate: null, hrv: 48, rhr: 55 } })}
        dayDetailEnabled={false}
      />,
    );
    expect(screen.getByLabelText("Recovery, no reading yet")).toBeTruthy();
    expect(screen.getByTestId("hero-caption").textContent).toContain("No reading yet.");
  });

  it("a score still wins over vitals", () => {
    render(<TodayScreen data={data({ facts: { vitalsHero: true } })} dayDetailEnabled={false} />);
    expect(screen.getByRole("link", { name: /Recovery, 52 percent/ })).toBeTruthy();
  });

  it("no main device shows the choose-device prompt linking to Settings → Devices, with no recovery content", () => {
    render(<TodayScreen data={data({ needsMainDevice: true })} dayDetailEnabled={false} />);
    expect(screen.getByTestId("today-choose-device")).toBeTruthy();
    expect(screen.getByText("Choose your main device.")).toBeTruthy();
    expect(screen.getByRole("link", { name: /Choose your device/ }).getAttribute("href")).toBe("/settings#devices");
    expect(screen.queryByTestId("hero-caption")).toBeNull();
    expect(screen.queryByText("No workouts yet today")).toBeNull();
  });
});
