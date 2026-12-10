import { cleanup, fireEvent, render, screen, within } from "@testing-library/react";
import { afterEach, describe, expect, it } from "vitest";
import type { WorkoutPlan } from "@/lib/db/plans";
import { plansHero, type PlanBuildContext } from "@/lib/plans/guidance";
import type { PlansPageData } from "@/lib/plans/page-data";
import PlanDetailScreen from "./PlanDetailScreen";
import PlansScreen from "./PlansScreen";

afterEach(cleanup);

const PLAN: WorkoutPlan = {
  id: 7,
  title: "Half marathon build",
  tag: "running",
  created_by: "coach",
  is_active: true,
  plan: {
    days: [
      {
        name: "Tuesday intervals",
        focus: "intervals",
        intensity: "hard",
        exercises: [
          { name: "Warm up", scheme: "15 min", note: "Easy jog" },
          { name: "Repeats", scheme: "5x5 @ 80%" },
        ],
      },
      { name: "Wednesday", intensity: "rest", exercises: [] },
      { name: "Saturday long run", intensity: "moderate", exercises: [{ name: "Long run", scheme: "16 km" }] },
    ],
    why: "Three runs a week, one long.",
  },
  created_at: "2026-11-02T08:00:00Z",
  updated_at: "2026-11-09T08:00:00Z",
};

const BUILD: PlanBuildContext = {
  weeks: [
    { start: "2026-11-30", isCurrent: false, runDistanceM: 32_000 },
    { start: "2026-12-07", isCurrent: true, runDistanceM: 5_000 },
  ],
  runDistanceByWeek: [
    { start: "2026-11-09", distanceM: 20_000 },
    { start: "2026-11-16", distanceM: 24_000 },
    { start: "2026-11-23", distanceM: 28_000 },
    { start: "2026-11-30", distanceM: 32_000 },
    { start: "2026-12-07", distanceM: 5_000 },
  ],
  records: { longestRun: { date: "2026-11-29", distanceM: 16_000 }, biggestRunWeek: null },
};

function data(over: Partial<PlansPageData> = {}): PlansPageData {
  return {
    hero: plansHero(52, null),
    score: 52,
    plans: [],
    distanceUnit: "km",
    buildContext: BUILD,
    week: null,
    ...over,
  };
}

describe("PlansScreen", () => {
  it("leads with the guidance sentence and what it stands on", () => {
    render(<PlansScreen data={data({ hero: { sentence: "Keep it easy.", lead: "Moderate recovery.", rest: "Sunday was your hardest day." } })} />);
    expect(screen.getByRole("heading", { level: 1 }).textContent).toBe("Plans");
    expect(screen.getByTestId("plans-sentence").textContent).toBe("Keep it easy.");
    expect(screen.getByTestId("plans-caption").textContent).toBe("Moderate recovery. Sunday was your hardest day.");
  });

  it("marks saved plans By Coach or By you, and links each to its page", () => {
    const mine: WorkoutPlan = { ...PLAN, id: 8, title: "Strength", created_by: "user", is_active: false };
    render(<PlansScreen data={data({ plans: [PLAN, mine] })} />);
    const rows = screen.getAllByRole("link").filter((a) => a.getAttribute("href")?.startsWith("/plans?plan="));
    expect(rows.map((a) => a.getAttribute("href"))).toEqual(["/plans?plan=7", "/plans?plan=8"]);
    expect(rows[0].textContent).toContain("2sessionsHalf marathon buildBy Coach, active, updated Nov 9");
    expect(rows[1].textContent).toContain("By you, updated Nov 9");
  });

  it("with no plan says what one would build on", () => {
    render(<PlansScreen data={data()} />);
    expect(screen.getByText("No plans yet")).toBeTruthy();
    const region = screen.getByRole("region", { name: "What a plan would build on" });
    expect(within(region).getByText("Running last week")).toBeTruthy();
    expect(within(region).getByText("Longest run yet")).toBeTruthy();
    expect(within(region).getByText("Building")).toBeTruthy();
  });

  it("with no plan and no running history says only that it will show up", () => {
    render(<PlansScreen data={data({ buildContext: null })} />);
    expect(screen.getByText(/It will show up here/)).toBeTruthy();
  });

  it("lists the Garmin workouts Coach scheduled, with honest delivery notes", () => {
    render(
      <PlansScreen
        data={data({
          plans: [PLAN],
          scheduledWorkouts: [
            { id: 1, dateLabel: "Dec 12", name: "Tempo 3 x 1 mi", note: "Sent to your watch. It shows up on its next sync.", tone: "ok" },
            { id: 2, dateLabel: "Dec 20", name: "Long run", note: "On your Garmin calendar. Sent to the watch once it is within a week.", tone: "pending" },
          ],
        })}
      />,
    );
    const list = screen.getByTestId("plans-scheduled");
    expect(within(list).getByText("On your watch")).toBeTruthy();
    expect(within(list).getByText("Tempo 3 x 1 mi")).toBeTruthy();
    expect(within(list).getByText(/shows up on its next sync/)).toBeTruthy();
    expect(within(list).getByText(/within a week/)).toBeTruthy();
  });

  it("shows no watch list when nothing is scheduled", () => {
    render(<PlansScreen data={data({ plans: [PLAN], scheduledWorkouts: [] })} />);
    expect(screen.queryByTestId("plans-scheduled")).toBeNull();
  });

  it("has one primary action and no card, pill or chip", () => {
    const { container } = render(<PlansScreen data={data({ plans: [PLAN] })} />);
    expect(screen.getAllByRole("link", { name: "Adjust with Coach" })).toHaveLength(1);
    expect(container.querySelector(".card, .pill, .chip")).toBeNull();
  });
});

describe("PlanDetailScreen", () => {
  it("shows the first day's exercises on the right and switches with the day", () => {
    render(<PlanDetailScreen plan={PLAN} buildContext={null} distanceUnit="km" />);
    expect(screen.getByRole("heading", { level: 1 }).textContent).toBe("Half marathon build");
    const exercises = screen.getByRole("region", { name: "Tuesday intervals, exercises" });
    expect(within(exercises).getByText("Repeats")).toBeTruthy();
    expect(within(exercises).getByText("Session 1 of 2. Hard intensity.")).toBeTruthy();

    fireEvent.click(screen.getByRole("button", { name: /Saturday long run/ }));
    const second = screen.getByRole("region", { name: "Saturday long run, exercises" });
    expect(within(second).getByText("Long run")).toBeTruthy();
  });

  it("numbers sessions, leaves rest days unnumbered and not clickable", () => {
    render(<PlanDetailScreen plan={PLAN} buildContext={null} distanceUnit="km" />);
    const days = screen.getByRole("region", { name: "Days" });
    expect(within(days).queryByRole("button", { name: /Wednesday/ })).toBeNull();
    expect(within(days).getByText("Wednesday")).toBeTruthy();
    expect(within(days).getAllByRole("button")).toHaveLength(2);
    expect(within(days).getByRole("button", { name: /Tuesday intervals/ }).getAttribute("aria-current")).toBe("true");
  });

  it("says who made it and why, and goes back to Plans", () => {
    render(<PlanDetailScreen plan={PLAN} buildContext={null} distanceUnit="km" />);
    expect(screen.getByText("Made by Coach on Nov 2, updated Nov 9")).toBeTruthy();
    expect(screen.getByText(/Three runs a week, one long\./)).toBeTruthy();
    expect(screen.getByRole("link", { name: /Plans/ }).getAttribute("href")).toBe("/plans");
  });

  it("captions the weekly distance under a running plan", () => {
    render(<PlanDetailScreen plan={PLAN} buildContext={BUILD} distanceUnit="km" />);
    expect(screen.getByText("Kilometers a week, the last four weeks")).toBeTruthy();
  });

  it("has no weekly distance under a plan that is not about running", () => {
    render(<PlanDetailScreen plan={{ ...PLAN, tag: "strength", title: "Lifting" }} buildContext={BUILD} distanceUnit="km" />);
    expect(screen.queryByText(/a week, the last/)).toBeNull();
  });
});
