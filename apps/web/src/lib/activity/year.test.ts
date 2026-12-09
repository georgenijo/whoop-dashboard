import { describe, expect, it } from "vitest";
import type { ActivityResponse, ActivityWeek } from "@/app/api/ios/activity/contract";
import { addDaysKey } from "./format";
import { buildYear, consistencyRows, sportsSentence } from "./year";

const MILE = 1609.344;

function session(id: string, date: string, strain: number, sport: string): ActivityWeek["sessions"][number] {
  return { id, date, start: null, sport, duration_sec: 3600, distance_m: null, strain, avg_hr: null, sources: [], has_route: false };
}
const FIRST_MONDAY = "2025-12-29"; // the Monday holding 2026-01-01

function week(start: string, sessions: number, over: Partial<ActivityWeek> = {}): ActivityWeek {
  return {
    start,
    end: addDaysKey(start, 6),
    is_current: false,
    sessions: [],
    totals: { sessions, duration_sec: sessions * 3600, run_distance_m: 0 },
    recovery_avg: null,
    sleep_avg_hours: null,
    steps: [],
    ...over,
  };
}

/** Every week from the first Monday through `count` weeks, newest first, `sessions` each. */
function weeks(count: number, sessions: (i: number) => number): ActivityWeek[] {
  return Array.from({ length: count }, (_, i) => week(addDaysKey(FIRST_MONDAY, i * 7), sessions(i)))
    .map((w, i, all) => ({ ...w, is_current: i === all.length - 1 }))
    .reverse();
}

const year: ActivityResponse["year"] = {
  year: 2026,
  sessions: 262,
  duration_sec: 400 * 3600,
  run_distance_m: 120 * MILE,
  sports: [
    { sport: "Walking", sessions: 129 },
    { sport: "Weightlifting", sessions: 39 },
    { sport: "Soccer", sessions: 34 },
    { sport: "Running", sessions: 22 },
  ],
} as ActivityResponse["year"];

const records: ActivityResponse["records"] = {
  longest_run: { workout_id: "w9", date: "2026-10-04", distance_m: 8.2 * MILE, previous_best_m: 7 * MILE },
  biggest_run_week: { start: "2026-09-28", distance_m: 21 * MILE, previous_best_m: null },
};

describe("buildYear", () => {
  const model = buildYear({
    year,
    records,
    weeks: [
      ...weeks(50, (i) => (i % 7 === 3 ? 0 : 4)).map((w) =>
        w.start === "2026-02-23"
          ? { ...w, sessions: [session("hard", "2026-03-01", 19.4, "Soccer"), session("easy", "2026-02-24", 6.1, "Walking")] }
          : w,
      ),
      // A harder session last year is not this year's record.
      week("2025-12-22", 1, { sessions: [session("old", "2025-12-23", 20.9, "Running")] }),
    ],
    unit: "mi",
    today: "2026-12-09",
  });

  it("makes sessions this year the hero", () => {
    expect(model.hero).toMatchObject({ figure: "262", lead: "Sessions in 2026.", rest: "400 hours, and 120.0 miles of running." });
    expect(model.hero.quiet).toBe("129 walks, 39 weightlifting sessions, 34 soccer sessions, 22 runs and 38 others.");
  });

  it("lists the records with their dates, the longest run opening its workout", () => {
    expect(model.records.map((r) => r.id)).toEqual(["longest-run", "biggest-week", "hardest"]);
    expect(model.records[0]).toMatchObject({ figure: "8.20", unit: "mi", note: "Sunday, October 4", href: "/workouts/w9" });
    expect(model.records[1]).toMatchObject({ figure: "21.0", note: "Sep 28 to Oct 4" });
    expect(model.records[1].href).toBeUndefined();
    expect(model.records[2]).toMatchObject({ figure: "19.4", label: "Hardest session, by strain", note: "Soccer, Sunday, March 1", href: "/workouts/hard" });
  });

  it("makes weekly sessions the ground from the week holding January 1, with the in-progress week excluded from the average", () => {
    expect(model.weeks).toBe(50);
    expect(model.samples).toHaveLength(50);
    expect(model.samples[0]).toEqual({ day: 0, value: 4 });
    expect(model.partialLast).toBe(true);
    // 49 finished weeks, 7 of them empty: (42 * 4) / 49 = 3.43.
    expect(model.average).toBeCloseTo(168 / 49, 5);
    expect(model.averageLabel).toBe("Average 3 a week");
    expect(model.readings.readings).toHaveLength(50);
  });

  it("marks each month that has begun, with a fractional week position", () => {
    expect(model.months.map((m) => m.letter).join("")).toBe("JFMAMJJASOND");
    expect(model.months[0].weekPosition).toBeCloseTo(3 / 7, 5); // Jan 1 is 3 days after the first Monday
    expect(model.months[1].weekPosition).toBeCloseTo(34 / 7, 5);
    const early = buildYear({ year, records, weeks: weeks(10, () => 2), unit: "mi", today: "2026-03-05" });
    expect(early.months.map((m) => m.letter).join("")).toBe("JFM");
  });

  it("has no vitals rows", () => {
    const labels = [...model.records, ...model.consistency].map((r) => r.label.toLowerCase());
    expect(labels.some((l) => /hrv|resting|heart rate/.test(l))).toBe(false);
  });

  it("copes with a year with nothing in it", () => {
    const empty = buildYear({
      year: { ...year, sessions: 0, duration_sec: 0, run_distance_m: 0, sports: [] },
      records: { longest_run: null, biggest_run_week: null },
      weeks: [],
            unit: "km",
      today: "2026-01-02",
    });
    expect(empty.hero).toMatchObject({ figure: "0", rest: "0 hours.", quiet: null });
    expect(empty.records).toEqual([]);
    expect(empty.average).toBeNull();
    expect(empty.months).toEqual([]);
  });
});

describe("consistencyRows", () => {
  it("counts weeks with training and the longest unbroken run", () => {
    const oldestFirst = [3, 2, 0, 1, 1, 1, 0].map((n, i) => week(addDaysKey(FIRST_MONDAY, i * 7), n));
    const rows = consistencyRows(oldestFirst, 2026, FIRST_MONDAY, "2026-02-10");
    expect(rows.find((r) => r.id === "active-weeks")).toMatchObject({ figure: "5", unit: "of 7", note: "So far this year" });
    expect(rows.find((r) => r.id === "streak")).toMatchObject({ figure: "3", unit: "wk", note: "Jan 19 to Feb 8" });
  });

  it("stops a range at today when it runs into the week in progress", () => {
    const oldestFirst = [1, 1, 1].map((n, i) => week(addDaysKey(FIRST_MONDAY, i * 7), n));
    // Today is Wednesday Jan 14; the third week (Jan 12 to 18) is still going.
    const streak = consistencyRows(oldestFirst, 2026, FIRST_MONDAY, "2026-01-14").find((r) => r.id === "streak");
    expect(streak?.note).toBe("Dec 29 to Jan 14");
  });

  it("names the best recovery week", () => {
    const oldestFirst = [50, 71.6, 64].map((r, i) => week(addDaysKey(FIRST_MONDAY, i * 7), 1, { recovery_avg: r }));
    const best = consistencyRows(oldestFirst, 2026, FIRST_MONDAY, "2026-02-10").find((r) => r.id === "best-recovery");
    expect(best).toMatchObject({ figure: "72", unit: "%", note: "Jan 5 to 11" });
  });

  it("says In 2025 for a finished year and counts nothing when the weeks do not start at January 1", () => {
    const oldestFirst = [1, 1].map((n, i) => week(addDaysKey(FIRST_MONDAY, i * 7), n));
    expect(consistencyRows(oldestFirst, 2025, FIRST_MONDAY, "2026-02-10")[0].note).toBe("In 2025");
    expect(consistencyRows(oldestFirst.slice(1), 2026, FIRST_MONDAY, "2026-02-10")).toEqual([]);
    expect(consistencyRows([], 2026, FIRST_MONDAY, "2026-02-10")).toEqual([]);
  });
});

describe("sportsSentence", () => {
  it("lists the top sports and the rest as others", () => {
    expect(sportsSentence([{ sport: "Running", sessions: 1 }], 1)).toBe("1 run.");
    expect(sportsSentence([{ sport: "Walking", sessions: 3 }, { sport: "Running", sessions: 2 }], 5)).toBe("3 walks and 2 runs.");
    expect(sportsSentence([{ sport: "Yoga", sessions: 4 }], 5)).toBe("4 yoga sessions and 1 other.");
    expect(sportsSentence([], 0)).toBeNull();
  });
});
