import { describe, expect, it } from "vitest";
import type { ActivityResponse, ActivitySession, ActivityWeek } from "@/app/api/ios/activity/contract";
import { buildLog, collapse, stepRows, stepTotals, heroLead, parseLens, recoveryLine, rowFor, whenPhrase, type LogInput } from "./log";

const MILE = 1609.344;
const TODAY = "2026-12-09"; // a Wednesday; the week starts 2026-12-07

let seq = 0;
function session(over: Partial<ActivitySession> & { date: string }): ActivitySession {
  seq += 1;
  return {
    id: `w${seq}`,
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

function week(start: string, sessions: ActivitySession[], over: Partial<ActivityWeek> = {}): ActivityWeek {
  const [y, m, d] = start.split("-").map(Number);
  const end = new Date(Date.UTC(y, m - 1, d + 6)).toISOString().slice(0, 10);
  return {
    start,
    end,
    is_current: start === "2026-12-07",
    sessions,
    totals: {
      sessions: sessions.length,
      duration_sec: sessions.reduce((n, s) => n + s.duration_sec, 0),
      run_distance_m: sessions.filter((s) => /run/i.test(s.sport)).reduce((n, s) => n + (s.distance_m ?? 0), 0),
    },
    recovery_avg: null,
    sleep_avg_hours: null,
    steps: [],
    ...over,
  };
}

const noRecords: ActivityResponse["records"] = { longest_run: null, biggest_run_week: null };

function input(weeks: ActivityWeek[], over: Partial<LogInput> = {}): LogInput {
  return {
    weeks,
    runDistanceByWeek: [],
    records: noRecords,
    today: TODAY,
    lens: "all",
    unit: "mi",
    ...over,
  };
}

describe("parseLens", () => {
  it("knows the four lenses and falls back to all", () => {
    expect(parseLens("runs")).toBe("runs");
    expect(parseLens("steps")).toBe("steps");
    expect(parseLens(["steps", "runs"])).toBe("steps");
    expect(parseLens("walks")).toBe("steps"); // the lens Steps replaced
    expect(parseLens("other")).toBe("other");
    expect(parseLens("nonsense")).toBe("all");
    expect(parseLens(undefined)).toBe("all");
  });
});

describe("week phrases", () => {
  it("says this week, last week or the week of", () => {
    expect(whenPhrase("2026-12-07", TODAY)).toBe("this week");
    expect(whenPhrase("2026-11-30", TODAY)).toBe("last week");
    expect(whenPhrase("2026-11-23", TODAY)).toBe("the week of November 23");
    expect(heroLead("2026-12-07", TODAY)).toBe("This week.");
    expect(heroLead("2026-11-30", TODAY)).toBe("Last week.");
    expect(heroLead("2026-11-23", TODAY)).toBe("The week of Nov 23.");
  });
});

describe("hero", () => {
  it("leads with running distance when the week has runs", () => {
    const runs = [
      session({ date: "2026-12-07", distance_m: 5 * MILE, duration_sec: 3000 }),
      session({ date: "2026-12-08", sport: "Weightlifting", distance_m: null, duration_sec: 3000 }),
    ];
    const { hero } = buildLog(input([week("2026-12-07", runs)]));
    expect(hero).toMatchObject({ figure: "5.0", unit: "mi", lead: "This week.", rest: "2 sessions, 1h 40m." });
  });

  it("leads with training time when the week has no runs", () => {
    const lift = session({ date: "2026-12-07", sport: "Weightlifting", distance_m: null, duration_sec: 4800 });
    const { hero } = buildLog(input([week("2026-12-07", [lift])]));
    expect(hero.figure).toBe("1.3");
    expect(hero.unit).toBe("h");
    expect(hero.rest).toBe("1 session.");
  });

  it("shows last week when this week is empty", () => {
    const last = week("2026-11-30", [session({ date: "2026-12-02", distance_m: 4 * MILE })]);
    const model = buildLog(input([week("2026-12-07", []), last]));
    expect(model.heroIsPastWeek).toBe(true);
    expect(model.hero.lead).toBe("Last week.");
    expect(model.hero.figure).toBe("4.0");
    expect(model.heroRows[0]).toMatchObject({ quiet: true, label: "Nothing yet this week" });
    expect(model.heroRows).toHaveLength(2);
    expect(model.history).toEqual([]);
  });

  it("notes the biggest running week", () => {
    const w = week("2026-12-07", [session({ date: "2026-12-07", distance_m: 10 * MILE })]);
    const records = { longest_run: null, biggest_run_week: { start: "2026-12-07", distance_m: 10 * MILE, previous_best_m: 8 * MILE } };
    expect(buildLog(input([w], { records })).hero.quiet).toBe("Your biggest running week this year.");
    expect(buildLog(input([w])).hero.quiet).toBeNull();
  });

  it("has a plain hero with no weeks", () => {
    expect(buildLog(input([])).hero).toMatchObject({ figure: "0", unit: "min", lead: "Nothing logged yet." });
  });
});

describe("rows", () => {
  it("collapses same-sport sessions on one day and keeps the longest one's link", () => {
    const a = session({ date: "2026-12-08", distance_m: 2 * MILE, duration_sec: 1200, strain: 6 });
    const b = session({ date: "2026-12-08", distance_m: 5 * MILE, duration_sec: 2400, strain: 12.3 });
    const lift = session({ date: "2026-12-08", sport: "Weightlifting", distance_m: null, duration_sec: 2700, strain: null });
    expect(collapse([a, b, lift]).map((g) => g.length)).toEqual([2, 1]);

    const { heroRows } = buildLog(input([week("2026-12-07", [a, b, lift])]));
    expect(heroRows).toHaveLength(2);
    expect(heroRows[0]).toMatchObject({
      label: "Two runs, 7.00 mi",
      note: "1h",
      trailing: "strain up to 12.3",
      emphasized: true,
      tone: "run",
      href: `/workouts/${b.id}`,
      figure: { date: "Dec 8" },
    });
    // The second row of a day carries no date.
    expect(heroRows[1]).toMatchObject({ label: "Weightlifting", figure: { blank: true }, trailing: null, emphasized: false, tone: undefined });
  });

  it("bolds a row only at strain 10 and up, and orders the log newest first", () => {
    const easy = session({ date: "2026-12-07", strain: 9.9 });
    const hard = session({ date: "2026-12-09", strain: 10 });
    const { heroRows } = buildLog(input([week("2026-12-07", [hard, easy])]));
    expect(heroRows.map((r) => r.emphasized)).toEqual([true, false]);
    expect(heroRows[0].figure).toEqual({ date: "Dec 9" });
  });

  it("notes the longest run", () => {
    const run = session({ date: "2026-12-07", distance_m: 8 * MILE });
    const records = { longest_run: { workout_id: run.id, date: run.date, distance_m: run.distance_m!, previous_best_m: null }, biggest_run_week: null };
    expect(rowFor([run], records, "all", "mi").note).toBe("30m, your longest run yet");
  });

  it("names a walk, and in the Runs lens a run reads as its distance", () => {
    const walk = session({ date: "2026-12-07", sport: "Walking", distance_m: 2 * MILE, strain: null });
    expect(rowFor([walk], noRecords, "all", "mi").label).toBe("Walk, 2.00 mi");
    const run = session({ date: "2026-12-07", distance_m: 6.8 * MILE });
    const row = rowFor([run], noRecords, "runs", "mi");
    expect(row.label).toBe("6.80 mi");
    expect(row.tone).toBeUndefined();
  });

  it("filters by lens", () => {
    const w = week("2026-12-07", [
      session({ date: "2026-12-07" }),
      session({ date: "2026-12-08", sport: "Walking" }),
      session({ date: "2026-12-09", sport: "Cycling" }),
    ]);
    expect(buildLog(input([w], { lens: "runs" })).heroRows).toHaveLength(1);
    // Recorded walks sit under Other, with everything that is not a run.
    const other = buildLog(input([w], { lens: "other" })).heroRows;
    expect(other.map((r) => r.label.split(",")[0])).toEqual(["Walk", "Cycling"]);
  });
});

describe("history", () => {
  const weeks = [
    week("2026-12-07", [session({ date: "2026-12-07" })]),
    week("2026-11-30", [session({ date: "2026-12-01" }), session({ date: "2026-12-03", sport: "Weightlifting", distance_m: null })], {
      recovery_avg: 58.4,
      sleep_avg_hours: 7.2,
    }),
    week("2026-11-23", []),
  ];

  it("follows the hero with one heading per week", () => {
    const { history } = buildLog(input(weeks));
    expect(history.map((w) => w.title)).toEqual(["November 30 to December 6", "November 23 to 29"]);
    expect(history[0]).toMatchObject({
      lead: "2 sessions, 1h.",
      rest: "3.0 mi of it running.",
      quiet: "Recovery averaged 58%, sleep 7h 12m a night.",
    });
    expect(history[1].rows[0]).toMatchObject({ quiet: true, label: "No sessions" });
    expect(history[1].lead).toBeUndefined();
  });

  it("drops empty weeks under a lens and words the totals for it", () => {
    const { history } = buildLog(input(weeks, { lens: "runs" }));
    expect(history).toHaveLength(1);
    expect(history[0]).toMatchObject({ lead: "1 run, 3.0 mi.", rest: "30m running.", quiet: undefined });
  });

  it("writes the recovery line only from what the week has", () => {
    expect(recoveryLine(week("2026-11-30", [], { recovery_avg: 61 }))).toBe("Recovery averaged 61%.");
    expect(recoveryLine(week("2026-11-30", [], { sleep_avg_hours: 7.5 }))).toBe("Sleep 7h 30m a night.");
    expect(recoveryLine(week("2026-11-30", []))).toBeUndefined();
  });
});

describe("landform", () => {
  const series = Array.from({ length: 12 }, (_, i) => {
    const d = new Date(Date.UTC(2026, 9, 5 + i * 7)).toISOString().slice(0, 10); // Mondays from Oct 5
    return { start: d, distance_m: (i % 4) * 4000 + 1000 };
  });
  const lastStart = series[11].start;

  it("is a 12-week ridge with a previous-best line and a partial last week", () => {
    const w = week(lastStart, [session({ date: lastStart })]);
    const records = { longest_run: null, biggest_run_week: { start: lastStart, distance_m: 20_000, previous_best_m: 15_000 } };
    const model = buildLog({ ...input([w], { records }), today: lastStart, runDistanceByWeek: series });
    expect(model.landform).toMatchObject({
      days: 12,
      average: 15_000,
      averageLabel: "Previous best 9.3 mi",
      endLabel: "This week",
      partialLast: true,
      startLabel: "Oct 5",
    });
    expect(model.landform?.samples).toHaveLength(12);
    expect(model.landform?.readings.readings[0]).toMatchObject({ unitText: "mi", title: "Oct 5 to 11" });
  });

  it("draws the best week as the line when the hero is another week, and drops the empty current week", () => {
    const records = { longest_run: null, biggest_run_week: { start: series[3].start, distance_m: 13_000, previous_best_m: null } };
    const empty = week(lastStart, []);
    const last = week("2026-12-30", [session({ date: "2026-12-31" })]);
    const model = buildLog({ ...input([empty, last], { records }), today: lastStart, runDistanceByWeek: series });
    expect(model.landform?.days).toBe(11);
    expect(model.landform?.partialLast).toBe(false);
    expect(model.landform?.endLabel).toBe("Last week");
    expect(model.landform?.averageLabel).toBe("Best week 8.1 mi");
  });

  it("has none without running, or under the Other lens", () => {
    const flat = series.map((s) => ({ ...s, distance_m: 0 }));
    const w = week(lastStart, [session({ date: lastStart })]);
    expect(buildLog({ ...input([w]), today: lastStart, runDistanceByWeek: flat }).landform).toBeNull();
    expect(buildLog({ ...input([w], { lens: "other" }), today: lastStart, runDistanceByWeek: series }).landform).toBeNull();
    expect(buildLog({ ...input([w], { lens: "runs" }), today: lastStart, runDistanceByWeek: series }).landform).not.toBeNull();
  });
});

describe("Steps lens", () => {
  const day = (date: string, steps: number, distance_m: number | null = null) => ({ date, steps, distance_m });
  const stepsSeries = Array.from({ length: 12 }, (_, i) => ({
    start: new Date(Date.UTC(2026, 8, 21 + i * 7)).toISOString().slice(0, 10),
    avg_steps: i === 0 ? null : 6000 + i * 100,
  }));
  const stepsInput = (weeks: ActivityWeek[], over: Partial<LogInput> = {}) =>
    input(weeks, { lens: "steps", stepsByWeek: stepsSeries, ...over });

  it("is the daily average with the week's steps and distance, a row per day newest first, 10,000 bold", () => {
    const w = week("2026-12-07", [], { steps: [day("2026-12-07", 10_000, 7200), day("2026-12-08", 4_000)] });
    const model = buildLog(stepsInput([w]));
    expect(model.hero).toEqual({ figure: "7,000", unit: null, lead: "Steps a day, this week.", rest: "14,000 steps, 4.5 mi.", quiet: null });
    expect(model.heroRows.map((r) => [r.id, r.figure, r.label, r.note, r.emphasized, r.href])).toEqual([
      ["steps-2026-12-08", { date: "Dec 8" }, "4,000 steps", null, false, null],
      ["steps-2026-12-07", { date: "Dec 7" }, "10,000 steps", "4.5 mi", true, null],
    ]);
  });

  it("names the unit in the caption and leaves out a distance nobody sent", () => {
    const w = week("2026-12-07", [], { steps: [day("2026-12-07", 8_412)] });
    const { hero } = buildLog(stepsInput([w]));
    expect(hero.figure).toBe("8,412");
    expect(hero.rest).toBe("8,412 steps.");
  });

  it("falls back to last week until today has a count, and says so", () => {
    const model = buildLog(stepsInput([week("2026-12-07", []), week("2026-11-30", [], { steps: [day("2026-12-01", 9_000)] })]));
    expect(model.heroIsPastWeek).toBe(true);
    expect(model.hero.lead).toBe("Steps a day, last week.");
    expect(model.heroRows[0]).toMatchObject({ quiet: true, label: "No steps yet this week" });
    expect(model.heroRows[1].label).toBe("9,000 steps");
    expect(model.history).toEqual([]);
  });

  it("says when there is no step data at all", () => {
    const model = buildLog(stepsInput([week("2026-12-07", [])], { stepsByWeek: [] }));
    expect(model.hero.figure).toBe("0");
    expect(model.heroRows).toHaveLength(1);
    expect(model.heroRows[0]).toMatchObject({ quiet: true, label: "No step data yet. Connect Apple Health in Settings." });
    expect(model.landform).toBeNull();
  });

  it("headings average the week's days, open Steps history, and skip weeks without steps", () => {
    const model = buildLog(
      stepsInput([
        week("2026-12-07", [], { steps: [day("2026-12-07", 5_000)] }),
        week("2026-11-30", [], { steps: [day("2026-12-01", 8_000, 6000), day("2026-12-02", 10_000, 8000)] }),
        week("2026-11-23", []),
      ]),
    );
    expect(model.history).toHaveLength(1);
    expect(model.history[0]).toMatchObject({
      title: "November 30 to December 6",
      lead: "Averaged 9,000 steps a day.",
      rest: "8.7 mi on foot.",
      href: "/history/steps",
    });
    expect(model.history[0].rows.map((r) => r.label)).toEqual(["10,000 steps", "8,000 steps"]);
  });

  it("grounds on the 12 weeks of daily averages, skipping the weeks with none", () => {
    const w = week("2026-12-07", [], { steps: [day("2026-12-07", 5_000)] });
    const ground = buildLog(stepsInput([w])).landform;
    expect(ground?.days).toBe(12);
    expect(ground?.samples).toHaveLength(11);
    expect(ground?.averageLabel).toBe("12-week avg 6,600 a day");
    expect(ground?.endLabel).toBe("This week");
    expect(ground?.partialLast).toBe(true);
    expect(ground?.readings.readings[0]).toMatchObject({ figure: "6,100", unitText: "a day", title: "Sep 28 to Oct 4" });
  });

  it("drops the empty current week from the ground when the hero is last week", () => {
    const model = buildLog(stepsInput([week("2026-12-07", []), week("2026-11-30", [], { steps: [day("2026-12-01", 9_000)] })]));
    expect(model.landform?.days).toBe(11);
    expect(model.landform?.endLabel).toBe("Last week");
    expect(model.landform?.partialLast).toBe(false);
  });

  it("shows no sessions, only days", () => {
    const w = week("2026-12-07", [session({ date: "2026-12-07" })], { steps: [day("2026-12-07", 5_000)] });
    expect(buildLog(stepsInput([w])).heroRows.map((r) => r.label)).toEqual(["5,000 steps"]);
  });

  it("totals steps, the mean and distance", () => {
    expect(stepTotals([])).toEqual({ steps: 0, average: 0, meters: null });
    expect(stepTotals([day("2026-12-07", 3), day("2026-12-08", 4)])).toEqual({ steps: 7, average: 4, meters: null });
    expect(stepRows([], "mi")).toEqual([]);
  });
});
