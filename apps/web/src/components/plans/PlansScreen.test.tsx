import { cleanup, render, screen, within } from "@testing-library/react";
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
    today: "2026-12-10",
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

/** The half marathon plan from Coach thread 216, saved the way the tool now takes it. */
const HALF: WorkoutPlan = {
  id: 2,
  title: "Sub-2:11 Half Marathon Build (Soccer Sundays)",
  tag: "Half Marathon",
  description: "Weekly template built around Sunday soccer.",
  created_by: "coach",
  is_active: true,
  plan: {
    goal: "Half marathon at 10:00/mi (2:11) in April.",
    end_date: "2027-04-11",
    days: [
      { name: "Monday – Rest", intensity: "rest", exercises: [{ name: "Walk or mobility", scheme: "1 × 20-30 min" }] },
      { name: "Tuesday – Easy + Strength", intensity: "reduced", exercises: [{ name: "Easy run", scheme: "1 × 3 mi", note: "13:00-14:00/mi" }] },
      { name: "Wednesday – Quality", intensity: "hard", exercises: [{ name: "Warm-up jog", scheme: "1 × 10 min" }] },
      { name: "Thursday – Easy", intensity: "reduced", exercises: [{ name: "Easy run", scheme: "1 × 3-4 mi" }] },
      { name: "Friday – Long Run", intensity: "moderate", exercises: [{ name: "Long run", scheme: "7 mi" }] },
      { name: "Saturday – Rest", intensity: "rest", exercises: [] },
      { name: "Sunday – Soccer", intensity: "hard", exercises: [{ name: "Soccer game", scheme: "1 game" }] },
    ],
    phases: [
      {
        name: "Base",
        start_date: "2026-12-14",
        sessions: [
          { day: "Wednesday – Quality", detail: "4 × 6 min @ 10:45–11:15/mi" },
          { day: "Friday", detail: "7 → 9 mi easy" },
        ],
      },
      { name: "Build", start_date: "2027-01-11", sessions: [{ day: "Wednesday – Quality", detail: "3 × 10 min @ 10:15–10:30/mi" }] },
      { name: "Race pace", start_date: "2027-02-22", sessions: [{ day: "Wednesday – Quality", detail: "2–3 × 2 mi @ 10:00/mi" }] },
    ],
    guidelines: [
      { title: "Weekly miles", detail: "18–20 now, up to 25–28 by March. Every 4th week, cut back about 25%." },
      { title: "Taper", detail: "Cut mileage 30–40% over the last 2 weeks." },
    ],
  },
  created_at: "2026-12-10T23:33:22Z",
  updated_at: "2026-12-10T23:33:22Z",
};

describe("PlanDetailScreen", () => {
  it("shows every day with its exercises at once, not one selected day", () => {
    render(<PlanDetailScreen plan={PLAN} buildContext={null} distanceUnit="km" today="2026-12-10" />);
    expect(screen.getByRole("heading", { level: 1 }).textContent).toBe("Half marathon build");
    const tuesday = screen.getByRole("region", { name: "Tuesday intervals" });
    expect(within(tuesday).getByText("Repeats")).toBeTruthy();
    expect(within(tuesday).getByText("Session 1 of 2. Hard intensity. Intervals.")).toBeTruthy();
    const saturday = screen.getByRole("region", { name: "Saturday long run" });
    expect(within(saturday).getByText("Long run")).toBeTruthy();
    expect(within(screen.getByRole("region", { name: "Wednesday" })).getByText("Rest day.")).toBeTruthy();
    expect(screen.queryAllByRole("button")).toHaveLength(0);
  });

  it("marks today's day on the plan being followed", () => {
    render(<PlanDetailScreen plan={PLAN} buildContext={null} distanceUnit="km" today="2026-12-08" />);
    const tuesday = screen.getByRole("region", { name: "Tuesday intervals" });
    expect(tuesday.getAttribute("aria-current")).toBe("date");
    expect(within(tuesday).getByText("Today")).toBeTruthy();
    expect(screen.getByTestId("plan-now").textContent).toBe("Today, Tuesday intervals.");
  });

  it("marks no day today on a plan that is not active", () => {
    render(<PlanDetailScreen plan={{ ...PLAN, is_active: false }} buildContext={null} distanceUnit="km" today="2026-12-08" />);
    expect(screen.queryByText("Today")).toBeNull();
    expect(screen.queryByTestId("plan-now")).toBeNull();
  });

  it("says who made it and why, and goes back to Plans", () => {
    render(<PlanDetailScreen plan={PLAN} buildContext={null} distanceUnit="km" today="2026-12-10" />);
    expect(screen.getByText("Made by Coach on Nov 2, updated Nov 9")).toBeTruthy();
    expect(screen.getByText(/Three runs a week, one long\./)).toBeTruthy();
    expect(screen.getByRole("link", { name: /Plans/ }).getAttribute("href")).toBe("/plans");
  });

  it("leads with the goal and says when a phased plan starts", () => {
    render(<PlanDetailScreen plan={HALF} buildContext={null} distanceUnit="mi" today="2026-12-10" />);
    expect(screen.getByTestId("plan-goal").textContent).toBe("Goal. Half marathon at 10:00/mi (2:11) in April.");
    expect(screen.getByTestId("plan-now").textContent).toBe("Today, Thursday – Easy. Starts Monday, Dec 14, with Base.");
    const phases = screen.getByTestId("plan-phases");
    expect(within(phases).getByText("How it builds")).toBeTruthy();
    expect(within(phases).getByText("Next")).toBeTruthy();
    expect(within(phases).getByText("Dec 14 to Jan 10, 4 weeks")).toBeTruthy();
    expect(within(phases).getByText("Feb 22 to Apr 11, 7 weeks")).toBeTruthy();
  });

  it("puts the current phase's version of a day under that day, and the whole build on the right", () => {
    render(<PlanDetailScreen plan={HALF} buildContext={null} distanceUnit="mi" today="2026-12-16" />);
    expect(screen.getByTestId("plan-now").textContent).toBe("Today, Wednesday – Quality. Base, week 1 of 4. Build starts Jan 11.");
    const wednesday = screen.getByRole("region", { name: "Wednesday – Quality" });
    expect(within(wednesday).getByText("4 × 6 min @ 10:45–11:15/mi").textContent).toBe("Base: 4 × 6 min @ 10:45–11:15/mi");
    expect(within(screen.getByRole("region", { name: "Friday – Long Run" })).getByText(/7 → 9 mi easy/)).toBeTruthy();
    const phases = screen.getByTestId("plan-phases");
    expect(within(phases).getByText("Now")).toBeTruthy();
    expect(within(phases).getByText("3 × 10 min @ 10:15–10:30/mi")).toBeTruthy();
    expect(within(phases).getAllByText("Wed")).toHaveLength(3);
    const rules = screen.getByTestId("plan-guidelines");
    expect(within(rules).getByText(/18–20 now, up to 25–28 by March/)).toBeTruthy();
    expect(within(rules).getByText(/Cut mileage 30–40%/)).toBeTruthy();
  });

  it("drops the single set from a scheme's figure", () => {
    render(<PlanDetailScreen plan={HALF} buildContext={null} distanceUnit="mi" today="2026-12-10" />);
    const tuesday = screen.getByRole("region", { name: "Tuesday – Easy + Strength" });
    expect(within(tuesday).getByText("Easy run").closest("div")?.parentElement?.textContent).toContain("3mi");
    expect(within(tuesday).queryByText(/1 ×/)).toBeNull();
  });

  it("captions the weekly distance under a running plan", () => {
    render(<PlanDetailScreen plan={PLAN} buildContext={BUILD} distanceUnit="km" today="2026-12-10" />);
    expect(screen.getByText("Kilometers a week, the last four weeks")).toBeTruthy();
  });

  it("has no weekly distance under a plan that is not about running", () => {
    render(<PlanDetailScreen plan={{ ...PLAN, tag: "strength", title: "Lifting" }} buildContext={BUILD} distanceUnit="km" today="2026-12-10" />);
    expect(screen.queryByText(/a week, the last/)).toBeNull();
  });

  it("has one primary action and no card, pill or chip", () => {
    const { container } = render(<PlanDetailScreen plan={HALF} buildContext={null} distanceUnit="mi" today="2026-12-16" />);
    expect(screen.getAllByRole("link", { name: "Adjust with Coach" })).toHaveLength(1);
    expect(container.querySelector(".card, .pill, .chip")).toBeNull();
  });
});
