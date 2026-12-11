import { describe, expect, it } from "vitest";
import type { TodayFacts } from "@/lib/coach-ds/today-copy";
import type { PlanDay, WorkoutPlan } from "@/lib/db/plans";
import {
  buildOnRows,
  buildWeeks,
  dayLine,
  dayNote,
  exerciseRow,
  guidanceSentence,
  isRunningPlan,
  planBand,
  planLoad,
  planRamp,
  planTimeline,
  sessionDayIndex,
  sessionWeekday,
  todayDayIndex,
  weekdayOf,
  plansHero,
  provenance,
  reasonText,
  savedNote,
  sessionCount,
  sessionNumbers,
  sessionSummary,
  splitScheme,
  type PlanBuildContext,
} from "./guidance";

function facts(over: Partial<TodayFacts> = {}): TodayFacts {
  return {
    today: "2026-12-09",
    score: 52,
    scoreDate: "2026-12-09",
    isFallback: false,
    recoveryAverage: 61,
    sleepHours: 8,
    sleepNeedHours: 8.4,
    hrv: null,
    hrvChange: null,
    hrvAverage: null,
    rhr: null,
    rhrChange: null,
    rhrAverage: null,
    strain: 9,
    strainDay: "2026-12-08",
    hardest: { kind: "unknown" },
    stepsToday: null,
    stepsYesterday: null,
    yesterdayWorkouts: null,
    yesterday: "2026-12-08",
    ...over,
  };
}

describe("guidance", () => {
  it("bands recovery at 34 and 67", () => {
    expect([33, 34, 66, 67].map(planBand)).toEqual(["low", "mid", "mid", "high"]);
  });

  it("weighs yesterday's strain and last night's sleep, not just the band", () => {
    // The 52 that followed a 17.2-strain day and 6.1 hours against a need of 8.4.
    const tired = facts({ strain: 17.2, sleepHours: 6.1, sleepNeedHours: 8.4, hardest: { kind: "since", date: "2026-03-09" }, strainDay: "2026-12-06" });
    expect(planLoad(tired)).toEqual({ strain: "heavy", sleep: "short" });
    expect(guidanceSentence("mid", planLoad(tired))).toBe("Keep it easy.");
    expect(guidanceSentence("mid", planLoad(facts()))).toBe("A steady session is a good call.");
    expect(guidanceSentence("mid", planLoad(facts({ strain: 15 })))).toBe("Keep it light today.");
    expect(guidanceSentence("high", planLoad(facts()))).toBe("Green light for a hard session.");
    expect(guidanceSentence("high", planLoad(facts({ strain: 15 })))).toBe("Recovered, so a steady session is a good call.");
    expect(guidanceSentence("low", planLoad(facts()))).toBe("Keep it to mobility or rest.");
    expect(guidanceSentence("low", planLoad(facts({ sleepHours: 5 })))).toBe("Rest today.");
  });

  it("calls a night short against the need, or under six hours without one", () => {
    expect(planLoad(facts({ sleepHours: 7, sleepNeedHours: 8.4 })).sleep).toBe("enough");
    expect(planLoad(facts({ sleepHours: 6.9, sleepNeedHours: 8.4 })).sleep).toBe("short");
    expect(planLoad(facts({ sleepHours: 5.9, sleepNeedHours: null })).sleep).toBe("short");
    expect(planLoad(facts({ sleepHours: null })).sleep).toBe("unknown");
    expect(planLoad(null)).toEqual({ strain: "unknown", sleep: "unknown" });
  });

  it("says what drove the guidance", () => {
    const tired = facts({ strain: 17.2, sleepHours: 6.1, sleepNeedHours: 8.4, hardest: { kind: "since", date: "2026-03-09" }, strainDay: "2026-12-06" });
    expect(reasonText(tired, planLoad(tired))).toBe(
      "Sunday was your hardest day since Mar 9 and you slept 6.1 of a needed 8.4 hours.",
    );
    const record = facts({ strain: 19, hardest: { kind: "record" } });
    expect(reasonText(record, planLoad(record))).toBe("Tuesday was your hardest day on record.");
    const unknown = facts({ strain: 15.25, hardest: { kind: "unknown" } });
    expect(reasonText(unknown, planLoad(unknown))).toBe("Tuesday’s strain was 15.3.");
    expect(reasonText(facts(), planLoad(facts()))).toBeNull();
  });

  it("builds the hero from the band, the load and the reading's own comparison", () => {
    const tired = facts({ strain: 17.2, sleepHours: 6.1, sleepNeedHours: 8.4, hardest: { kind: "since", date: "2026-03-09" }, strainDay: "2026-12-06" });
    expect(plansHero(52, tired)).toEqual({
      sentence: "Keep it easy.",
      lead: "Moderate recovery.",
      rest: "Sunday was your hardest day since Mar 9 and you slept 6.1 of a needed 8.4 hours.",
    });
    // Nothing weighs on today: the caption compares with the average instead.
    expect(plansHero(52, facts())).toEqual({
      sentence: "A steady session is a good call.",
      lead: "Moderate recovery.",
      rest: "Today’s 52% is 9 below your 30-day average.",
    });
    expect(plansHero(80, null)).toEqual({ sentence: "Green light for a hard session.", lead: "High recovery.", rest: null });
  });

  it("says the reading is missing rather than guessing", () => {
    expect(plansHero(null, facts())).toEqual({
      sentence: "Plans follow your recovery.",
      lead: "No reading yet.",
      rest: "Today’s reading hasn’t arrived.",
    });
  });

  it("dates a stale reading and withholds training guidance", () => {
    expect(plansHero(82, facts(), "2026-12-07")).toEqual({
      sentence: "Plans follow your recovery.",
      lead: "Last reading: 82% on Dec 7.",
      rest: "Today’s reading hasn’t arrived.",
    });
  });
});

const context: PlanBuildContext = {
  weeks: [
    { start: "2026-12-07", isCurrent: true, runDistanceM: 3000 },
    { start: "2026-11-30", isCurrent: false, runDistanceM: 32_186.9 },
  ],
  runDistanceByWeek: [
    { start: "2026-11-02", distanceM: 0 },
    { start: "2026-11-09", distanceM: 16_093.4 },
    { start: "2026-11-16", distanceM: 24_140.1 },
    { start: "2026-11-23", distanceM: 28_000 },
    { start: "2026-11-30", distanceM: 32_186.9 },
    { start: "2026-12-07", distanceM: 3000 },
  ],
  records: {
    longestRun: { date: "2026-11-28T09:00:00Z", distanceM: 16_093.4 },
    biggestRunWeek: { start: "2026-11-30", distanceM: 32_186.9 },
  },
};

describe("what a plan would build on", () => {
  it("lists last week, the longest run and the build, in miles", () => {
    expect(buildOnRows(context, "mi")).toEqual([
      { id: "last-week", figure: { value: "20", unit: "mi" }, label: "Running last week", note: "Biggest running week this year" },
      { id: "longest", figure: { value: "10", unit: "mi" }, label: "Longest run yet", note: "Nov 28, 3.1 mi short of a half" },
      { id: "build", figure: { value: "4", unit: "weeks" }, label: "Building", note: "10, 15, 17.4, 20 mi" },
    ]);
  });

  it("starts the build at the first week with running and leaves out the current week", () => {
    expect(buildWeeks(context)).toEqual([16_093.4, 24_140.1, 28_000, 32_186.9]);
  });

  it("leaves out a row without data, and says 'Weekly running' when it is not rising", () => {
    expect(buildOnRows({ weeks: [], runDistanceByWeek: [], records: { longestRun: null, biggestRunWeek: null } }, "km")).toEqual([]);
    const uneven = { ...context, runDistanceByWeek: [{ start: "a", distanceM: 20_000 }, { start: "b", distanceM: 10_000 }, { start: "c", distanceM: 3000 }] };
    expect(buildOnRows(uneven, "km").find((r) => r.id === "build")?.label).toBe("Weekly running");
  });
});

function plan(over: Partial<WorkoutPlan> = {}): WorkoutPlan {
  const days: PlanDay[] = [
    { name: "Intervals", focus: "speed", intensity: "hard", exercises: [{ name: "6 × 800 m", scheme: "6x800 m" }] },
    { name: "Rest", intensity: "rest", exercises: [] },
    { name: "Long run", intensity: "moderate", exercises: [{ name: "Easy miles", scheme: "90 min" }] },
  ];
  return {
    id: 1,
    title: "Half marathon build",
    tag: "Running",
    created_by: "coach",
    is_active: true,
    plan: { days },
    created_at: "2026-11-02T10:00:00Z",
    updated_at: "2026-11-09T10:00:00Z",
    ...over,
  };
}

describe("saved plans", () => {
  it("counts sessions and numbers them, leaving rest days unnumbered", () => {
    expect(sessionCount(plan())).toBe(2);
    expect(sessionNumbers(plan().plan.days)).toEqual([1, null, 2]);
    expect(sessionSummary(plan().plan.days[2], 2, 2)).toBe("Session 2 of 2. Moderate intensity.");
    expect(dayNote(plan().plan.days[0])).toBe("Hard, Speed");
    expect(dayNote(plan().plan.days[1])).toBeNull();
  });

  it("marks who made a plan, in words", () => {
    expect(savedNote(plan())).toBe("By Coach, active, updated Nov 9");
    expect(savedNote(plan({ created_by: "user", is_active: false }))).toBe("By you, updated Nov 9");
    expect(provenance(plan())).toBe("Made by Coach on Nov 2, updated Nov 9");
    expect(provenance(plan({ created_by: "user", updated_at: "2026-11-02T12:00:00Z" }))).toBe("Made by you on Nov 2");
  });

  it("puts the weekly miles under a running plan only", () => {
    expect(isRunningPlan(plan())).toBe(true);
    expect(isRunningPlan(plan({ tag: "Strength", title: "Upper body" }))).toBe(false);
    const ramp = planRamp(plan(), context, "mi");
    expect(ramp?.caption).toBe("Miles a week, the last four weeks");
    expect(ramp?.labels).toEqual(["10", "15", "17.4", "20"]);
    expect(planRamp(plan({ tag: "Strength", title: "Upper body" }), context, "mi")).toBeNull();
    expect(planRamp(plan(), null, "mi")).toBeNull();
  });
});

describe("an exercise's scheme", () => {
  it("splits a short figure from what follows", () => {
    expect(splitScheme("5x5 @ 80%")).toEqual({ figure: "5 × 5", unit: null, rest: "@ 80%" });
    expect(splitScheme("30 min")).toEqual({ figure: "30", unit: "min", rest: null });
    expect(splitScheme("1 × 3 mi")).toEqual({ figure: "3", unit: "mi", rest: null });
    expect(splitScheme("1 × 20-30 min")).toEqual({ figure: "20-30", unit: "min", rest: null });
    expect(splitScheme("1x10, easy")).toEqual({ figure: "10", unit: null, rest: "easy" });
    expect(splitScheme("1 game")).toEqual({ figure: null, unit: null, rest: "1 game" });
    expect(splitScheme("1 mi")).toEqual({ figure: "1", unit: "mi", rest: null });
    expect(splitScheme("3x12/leg")).toEqual({ figure: "3 × 12", unit: null, rest: "per leg" });
    expect(splitScheme("3x8-10, slow tempo")).toEqual({ figure: "3 × 8-10", unit: null, rest: "slow tempo" });
  });

  it("wraps a scheme with no short figure into the note", () => {
    expect(splitScheme("Until the heart rate settles")).toEqual({ figure: null, unit: null, rest: "Until the heart rate settles" });
    expect(splitScheme("100x100-120 reps")).toEqual({ figure: null, unit: null, rest: "100x100-120 reps" });
    expect(splitScheme("")).toEqual({ figure: null, unit: null, rest: null });
  });

  it("makes a margin row of an exercise", () => {
    expect(exerciseRow({ name: "Back squat", scheme: "5x5 @ 80%", note: "Belt on" })).toEqual({
      figure: { value: "5 × 5", unit: undefined },
      label: "Back squat",
      note: "@ 80%. Belt on",
    });
    expect(exerciseRow({ name: "Cooldown", scheme: "Easy" })).toEqual({ figure: { value: "" }, label: "Cooldown", note: "Easy" });
  });
});

describe("a plan over time", () => {
  const day = (name: string, intensity: PlanDay["intensity"] = "moderate"): PlanDay => ({
    name,
    intensity,
    exercises: intensity === "rest" ? [] : [{ name: "Run", scheme: "30 min" }],
  });
  const WEEK = ["Monday – Rest", "Tuesday – Easy", "Wednesday – Quality", "Thursday – Easy", "Friday – Long Run", "Sat", "Sunday – Soccer"].map(
    (name) => day(name),
  );
  const PHASED = {
    days: WEEK,
    end_date: "2027-04-11",
    phases: [
      { name: "Base", start_date: "2026-12-14", sessions: [{ day: "Wednesday – Quality", detail: "4 × 6 min" }] },
      { name: "Build", start_date: "2027-01-11", sessions: [] },
      { name: "Race pace", start_date: "2027-02-22", sessions: [] },
    ],
  };

  it("reads a weekday from the start of a day's name, and nothing else", () => {
    expect(weekdayOf("Wednesday – Quality")).toBe(3);
    expect(weekdayOf("Thu Dec 10 – Tempo")).toBe(4);
    expect(weekdayOf("Tues. easy")).toBe(2);
    expect(weekdayOf("Sat")).toBe(6);
    expect(weekdayOf("Sunrise run")).toBeNull();
    expect(weekdayOf("Push")).toBeNull();
  });

  it("finds today's day by weekday, and a dated day only on its date", () => {
    expect(todayDayIndex(WEEK, "2026-12-10")).toBe(3);
    expect(todayDayIndex(WEEK, "2026-12-12")).toBe(5);
    const block = [day("Thu Dec 10 – Tempo"), day("Fri Dec 11 – Easy")];
    expect(todayDayIndex(block, "2026-12-10")).toBe(0);
    expect(todayDayIndex(block, "2026-12-17")).toBeNull();
    expect(todayDayIndex([day("Push"), day("Pull")], "2026-12-10")).toBeNull();
  });

  it("matches a phase session to its day by exact name, or by the one name it starts", () => {
    expect(sessionDayIndex(WEEK, { day: "wednesday – quality", detail: "" })).toBe(2);
    expect(sessionDayIndex(WEEK, { day: "Friday", detail: "" })).toBe(4);
    expect(sessionDayIndex(WEEK, { day: "Easy", detail: "" })).toBeNull();
    expect(sessionWeekday(WEEK, { day: "Friday", detail: "" })).toBe("Fri");
    expect(sessionWeekday([day("Push")], { day: "Push", detail: "" })).toBeNull();
  });

  it("says when a plan starts, where today falls in it, and when it ended", () => {
    expect(planTimeline({ days: WEEK }, "2026-12-10")).toBeNull();

    const before = planTimeline(PHASED, "2026-12-10")!;
    expect(before.status).toBe("Starts Monday, Dec 14, with Base.");
    expect(before.phases.map((p) => p.state)).toEqual(["next", "later", "later"]);
    expect(before.phases.map((p) => p.dates)).toEqual([
      "Dec 14 to Jan 10, 4 weeks",
      "Jan 11 to Feb 21, 6 weeks",
      "Feb 22 to Apr 11, 7 weeks",
    ]);
    expect(planTimeline(PHASED, "2026-11-20")!.status).toBe("Starts Dec 14, with Base.");

    const build = planTimeline(PHASED, "2027-01-20")!;
    expect(build.status).toBe("Build, week 2 of 6. Race pace starts Feb 22.");
    expect(build.current?.phase.name).toBe("Build");
    expect(build.phases.map((p) => p.state)).toEqual(["done", "now", "later"]);

    expect(planTimeline(PHASED, "2027-04-11")!.status).toBe("Race pace, week 7 of 7. Ends Apr 11.");
    const after = planTimeline(PHASED, "2027-04-12")!;
    expect(after.status).toBe("Ended Apr 11.");
    expect(after.current).toBeNull();
    expect(after.phases.every((p) => p.state === "done")).toBe(true);

    const open = planTimeline({ ...PHASED, end_date: undefined }, "2027-03-01")!;
    expect(open.status).toBe("Race pace, week 2.");
    expect(open.phases[2].dates).toBe("From Feb 22");
  });

  it("says what a day is under its name", () => {
    expect(dayLine({ ...day("Wed", "hard"), focus: "intervals" }, 2, 5)).toBe("Session 2 of 5. Hard intensity. Intervals.");
    expect(dayLine(day("Mon", "rest"), null, 5)).toBe("Rest day.");
  });
});
