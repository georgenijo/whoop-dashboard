import { describe, expect, it } from "vitest";
import {
  arrangeGround,
  averageLabel,
  comparison,
  dateLine,
  distanceText,
  drivers,
  groundSeries,
  hardestNote,
  hero,
  hoursMinutes,
  hoursText,
  hrvRow,
  landformEnd,
  landformSamples,
  landformStart,
  recoveryBand,
  recoveryFill,
  rhrRow,
  sleepRow,
  sportName,
  stepsRow,
  strainRow,
  thirtyDayAverage,
  workoutPhrase,
  workoutRow,
  type TodayFacts,
} from "./today-copy";

const TODAY = "2026-12-09"; // a Wednesday

const facts = (over: Partial<TodayFacts> = {}): TodayFacts => ({
  today: TODAY,
  score: 52,
  scoreDate: TODAY,
  isFallback: false,
  recoveryAverage: 61,
  sleepHours: 6.1,
  sleepNeedHours: 8.2,
  hrv: 48.4,
  hrvChange: -3.2,
  hrvAverage: 55.4,
  rhr: 58,
  rhrChange: 2,
  rhrAverage: 54,
  strain: 12.34,
  strainDay: "2026-12-08",
  hardest: { kind: "unknown" },
  stepsToday: 4210,
  stepsYesterday: 9876,
  yesterdayWorkouts: [],
  yesterday: "2026-12-08",
  ...over,
});

describe("recovery bands", () => {
  it("split at 34 and 67", () => {
    expect([33, 34, 66, 67].map(recoveryBand)).toEqual(["Low", "Moderate", "Moderate", "High"]);
    expect([null, 20, 50, 90].map(recoveryFill)).toEqual(["ground", "low", "moderate", "high"]);
  });
});

describe("hero", () => {
  it("says there is no reading, with no figure, when none exists", () => {
    const h = hero(facts({ score: null, scoreDate: null }));
    expect(h).toMatchObject({ figure: "—", hasReading: false, quiet: null });
    expect(h.lead).toBe("No reading yet.");
  });

  it("states the band, what drove it, and the comparison with the 30-day average", () => {
    const h = hero(facts());
    expect(h.figure).toBe("52");
    expect(h.lead).toBe("Moderate recovery.");
    expect(h.rest).toBe("No workouts on Tuesday, then 6.1 hours of sleep.");
    expect(h.quiet).toBe("9 below your 30-day average.");
    expect(h.hasReading).toBe(true);
  });

  it("owns up to a fallback day instead of presenting it as today's", () => {
    const h = hero(facts({ isFallback: true, scoreDate: "2026-12-07", score: 71 }));
    expect(h.lead).toBe("Today’s reading hasn’t arrived.");
    expect(h.rest).toBe("This is Monday’s: high recovery.");
    expect(h.figure).toBe("71");
  });

  it("leaves out the comparison without a baseline", () => {
    expect(hero(facts({ recoveryAverage: null })).quiet).toBeNull();
    expect(comparison(60, 60)).toBe("In line with your 30-day average.");
    expect(comparison(70, 61)).toBe("9 above your 30-day average.");
  });

  describe("Garmin as the main device", () => {
    const garmin = {
      vitalsHero: true,
      vitalsNote: "Coach’s recovery score appears after a few days of Garmin data.",
      scoreNote: "Calculated by Coach from Garmin.",
    };

    it("reads as recovery, in the same bands as every device, with the note that Coach calculated it", () => {
      const h = hero(facts({ ...garmin, score: 72 }));
      expect(h).toMatchObject({ figure: "72", lead: "High recovery.", hasReading: true, note: "Calculated by Coach from Garmin." });
      expect(h.unit).toBeUndefined();
      expect(JSON.stringify(h)).not.toContain("Body Battery");
    });

    it("owns up to a fallback day", () => {
      const h = hero(facts({ ...garmin, score: 64, isFallback: true, scoreDate: "2026-12-07" }));
      expect(h.lead).toBe("Today’s reading hasn’t arrived.");
      expect(h.rest).toBe("This is Monday’s: moderate recovery.");
      expect(h.note).toBe("Calculated by Coach from Garmin.");
    });

    it("before the baseline has formed leads with HRV and names Garmin, not the Apple Watch", () => {
      const h = hero(facts({ ...garmin, score: null, scoreDate: null }));
      expect(h).toMatchObject({ figure: "48", lead: "HRV 48 ms.", isVitals: true, unit: "ms" });
      expect(h.rest).toBe("Resting heart rate 58 bpm. Coach’s recovery score appears after a few days of Garmin data.");
      expect(h.rest).not.toContain("Apple");
    });
  });
});

describe("drivers", () => {
  it("names yesterday's sessions and the night", () => {
    const f = facts({
      yesterdayWorkouts: [
        { sport: "soccer", distanceM: null, durationSec: 3600 },
        { sport: "running", distanceM: 6840, durationSec: 2400 },
      ],
    });
    expect(drivers(f, { distanceUnit: "mi", tz: "UTC" })).toBe("Soccer and a 4.25-mile run on Tuesday, then 6.1 hours of sleep.");
  });

  it("works from whichever half is known, and is null with neither", () => {
    expect(drivers(facts({ yesterdayWorkouts: null }))).toBe("6.1 hours of sleep.");
    expect(drivers(facts({ sleepHours: null }))).toBe("No workouts on Tuesday.");
    expect(drivers(facts({ yesterdayWorkouts: null, sleepHours: null }))).toBeNull();
  });
});

describe("workout phrases", () => {
  it("words a sport as a word and groups repeat sessions", () => {
    expect(sportName("weightlifting_msk")).toBe("Weightlifting Msk");
    expect(sportName(null)).toBe("Workout");
    expect(workoutPhrase([{ sport: "yoga", distanceM: null, durationSec: 1 }, { sport: "yoga", distanceM: null, durationSec: 1 }])).toBe(
      "2 yoga sessions",
    );
    expect(
      workoutPhrase([
        { sport: "running", distanceM: 5000, durationSec: 1 },
        { sport: "running", distanceM: 5000, durationSec: 1 },
      ]),
    ).toBe("2 runs, 10 km");
  });

  it("formats distance per the user's unit", () => {
    expect(distanceText(1609.344, { distanceUnit: "mi", tz: "UTC" }).phrase).toBe("1 mile");
    expect(distanceText(5000, { distanceUnit: "km", tz: "UTC" }).adjective).toBe("5-km");
  });

  it("formats durations", () => {
    expect(hoursText(1)).toBe("1 hour");
    expect(hoursText(7.25)).toBe("7.3 hours");
    expect(hoursMinutes(65 * 60)).toBe("1h 05m");
    expect(hoursMinutes(45 * 60)).toBe("45m");
    expect(hoursMinutes(2 * 3600)).toBe("2h");
  });
});

describe("rows", () => {
  it("sleep: the figure, and the need when known", () => {
    expect(sleepRow(facts())).toMatchObject({ figure: { value: "6.1", unit: "h" }, note: "Against a need of 8.2 h" });
    expect(sleepRow(facts({ sleepNeedHours: null })).note).toBe("Last night");
    expect(sleepRow(facts({ sleepHours: null }))).toMatchObject({ figure: { value: "—" }, note: "Not recorded yet" });
  });

  it("HRV and resting heart rate: change since yesterday and the average, said only when known", () => {
    expect(hrvRow(facts())).toMatchObject({ figure: { value: "48", unit: "ms" }, note: "Down 3. Your average is 55." });
    expect(rhrRow(facts())).toMatchObject({ figure: { value: "58", unit: "bpm" }, note: "Up 2. Your average is 54." });
    expect(hrvRow(facts({ hrvChange: null, hrvAverage: null })).note).toBeNull();
    expect(hrvRow(facts({ hrvChange: 0 })).note).toContain("Same as yesterday.");
    expect(hrvRow(facts({ hrvChange: 0.2 })).note).toContain("Barely changed.");
    expect(rhrRow(facts({ rhr: null }))).toMatchObject({ figure: { value: "—" }, note: "No reading yet" });
  });

  it("strain: yesterday's, named by its weekday, with a note only for a day that stands out", () => {
    const row = strainRow(facts());
    expect(row.figure.value).toBe("12.3");
    expect(row.label).toBe("Strain on Tuesday");
    expect(row.note).toBeNull();
    expect(strainRow(facts({ strain: null })).note).toBe("Not recorded");
  });

  it("hardest day: a record, or the last day at least as hard when that was two weeks ago or more", () => {
    expect(hardestNote(facts({ hardest: { kind: "record" } }))).toBe("Hardest day on record");
    expect(hardestNote(facts({ hardest: { kind: "since", date: "2026-10-03" } }))).toBe("Hardest day since Oct 3");
    expect(hardestNote(facts({ hardest: { kind: "since", date: "2025-10-03" } }))).toBe("Hardest day since Oct 3, 2025");
    expect(hardestNote(facts({ hardest: { kind: "since", date: "2026-12-01" } }))).toBeNull();
  });

  it("steps: today's count, yesterday's as the note", () => {
    expect(stepsRow(facts())).toMatchObject({ figure: { value: "4,210" }, label: "Steps so far today", note: "9,876 yesterday" });
    expect(stepsRow(facts({ stepsToday: null, stepsYesterday: null }))).toMatchObject({ figure: { value: "—" }, note: null });
  });

  it("a workout: distance as the figure when it has one, else minutes, else hours", () => {
    const ctx = { distanceUnit: "mi" as const, tz: "UTC" };
    const run = workoutRow(
      { id: "a", sport: "running", startTimeIso: "2026-12-09T07:05:00.000Z", durationSec: 2400, distanceM: 6840, avgHr: 151.4, strain: 11 },
      ctx,
    );
    expect(run.row).toMatchObject({ label: "Running", figure: { value: "4.25", unit: "mi" }, note: "7:05 AM, 40m, 151 bpm" });
    expect(run.hard).toBe(true);
    expect(workoutRow({ id: "b", sport: "yoga", startTimeIso: null, durationSec: 1800, distanceM: null, avgHr: null, strain: 4 }, ctx)).toMatchObject({
      row: { figure: { value: "30", unit: "min" }, note: null },
      hard: false,
    });
    expect(workoutRow({ id: "c", sport: "hiking", startTimeIso: null, durationSec: 9000, distanceM: null, avgHr: null, strain: null }, ctx).row.figure).toEqual({
      value: "2.5",
      unit: "h",
    });
  });

  it("a workout's start time is read in the user's zone", () => {
    const { row } = workoutRow(
      { id: "a", sport: "running", startTimeIso: "2026-12-09T07:05:00.000Z", durationSec: null, distanceM: null, avgHr: null, strain: null },
      { distanceUnit: "km", tz: "America/Los_Angeles" },
    );
    expect(row.note).toBe("11:05 PM");
  });
});

describe("landform data", () => {
  const trend = (n: number, start = 0) =>
    Array.from({ length: n }, (_, i) => {
      const d = new Date(Date.UTC(2026, 11, 9 - (n - 1 - i) - start));
      return { date: d.toISOString().slice(0, 10), recovery_score: 50 + i };
    });

  it("places samples by calendar day, 29 being today, and drops older, future and unscored days", () => {
    const samples = landformSamples(
      [
        { date: "2026-12-09", recovery_score: 70 },
        { date: "2026-12-01", recovery_score: 60 },
        { date: "2026-11-10", recovery_score: 40 }, // 29 days ago: day 0
        { date: "2026-11-09", recovery_score: 30 }, // 30 days ago: outside
        { date: "2026-12-10", recovery_score: 99 }, // future
        { date: "2026-12-05", recovery_score: null },
      ],
      TODAY,
    );
    expect(samples).toEqual([
      { day: 29, value: 70 },
      { day: 21, value: 60 },
      { day: 0, value: 40 },
    ]);
  });

  it("averages the window, and says nothing with fewer than 7 readings", () => {
    expect(thirtyDayAverage(trend(6), TODAY)).toBeNull();
    expect(thirtyDayAverage(trend(7), TODAY)).toBe(53); // 50..56
    expect(averageLabel(null)).toBeNull();
    expect(averageLabel(52.5)).toBe("Average 53");
  });

  it("labels its ends", () => {
    expect(landformStart(TODAY)).toBe("Nov 10");
    expect(landformEnd(facts())).toBe("Today");
    expect(landformEnd(facts({ isFallback: true, scoreDate: "2026-12-07" }))).toBe("Monday");
    expect(dateLine(TODAY)).toBe("Wednesday, December 9");
  });
});

describe("the range", () => {
  const days = (n: number, value: (i: number) => number | null, end = TODAY) =>
    Array.from({ length: n }, (_, i) => {
      const d = new Date(Date.parse(`${end}T00:00:00Z`) - (n - 1 - i) * 86_400_000);
      return { date: d.toISOString().slice(0, 10), value: value(i) };
    });

  it("places a row's readings by calendar day and reads each as the row writes it", () => {
    const sleep = groundSeries({
      id: "sleep",
      name: "Sleep",
      points: [...days(10, (i) => 6 + i * 0.25), { date: "2026-11-09", value: 9 }, { date: "2026-12-10", value: 9 }],
      today: TODAY,
      unit: "h",
      digits: 1,
    });
    // 30 days back and tomorrow are outside the window.
    expect(sleep.samples).toHaveLength(10);
    expect(sleep.samples[9]).toEqual({ day: 29, value: 8.25 });
    expect(sleep.readings.readings[9]).toMatchObject({ unit: 29, figure: "8.3", unitText: "h", title: "Wed, Dec 9" });
    expect(sleep.average).toBeCloseTo(7.125, 6);
    expect(sleep.averageLabel).toBe("Average 7.1 h");
    expect(sleep.endLabel).toBe("Today");
  });

  it("says nothing of an average with fewer than 7 readings, and drops missing values", () => {
    const hrv = groundSeries({ id: "hrv", name: "Heart rate variability", points: days(8, (i) => (i < 2 ? null : 50 + i)), today: TODAY, unit: "ms" });
    expect(hrv.samples).toHaveLength(6);
    expect(hrv.average).toBeNull();
    expect(hrv.averageLabel).toBeNull();
  });

  it("uses the average its row already states, so the two agree", () => {
    const rhr = groundSeries({ id: "rhr", name: "Resting heart rate", points: days(3, () => 60), today: TODAY, unit: "bpm", average: 54.4 });
    expect(rhr.averageLabel).toBe("Average 54 bpm");
    expect(groundSeries({ id: "rhr", name: "Resting heart rate", points: days(9, () => 60), today: TODAY, unit: "bpm", average: null }).averageLabel).toBeNull();
  });

  it("ends on the weekday of its latest reading when that is not today", () => {
    const strain = groundSeries({ id: "strain", name: "Strain", points: days(9, (i) => 8 + i, "2026-12-08"), today: TODAY, unit: null, digits: 1 });
    expect(strain.endLabel).toBe("Tuesday");
    expect(strain.averageLabel).toBe("Average 12.0");
    expect(strain.partialLast).toBeUndefined();
  });

  it("holds a day still in progress out of the average and marks it so", () => {
    const steps = groundSeries({ id: "steps", name: "Steps", points: days(9, (i) => (i === 8 ? 400 : 10_000)), today: TODAY, unit: null, partialToday: true });
    expect(steps.partialLast).toBe(true);
    expect(steps.averageLabel).toBe("Average 10,000");
    // With no reading today nothing is in progress.
    expect(groundSeries({ id: "steps", name: "Steps", points: days(9, () => 10_000, "2026-12-08"), today: TODAY, unit: null, partialToday: true }).partialLast).toBeUndefined();
  });

  const series = (id: "recovery" | "sleep" | "strain" | "hrv" | "rhr" | "steps", n = 9) =>
    groundSeries({ id, name: id, points: days(n, (i) => 40 + i), today: TODAY, unit: null });
  const all = [series("recovery"), series("sleep"), series("strain"), series("hrv"), series("rhr"), series("steps")];
  const ids = (a: ReturnType<typeof arrangeGround>) => (a ? [a.front.id, ...a.behind.map((s) => s.id)] : null);

  it("stands recovery in front with sleep and strain behind it", () => {
    expect(ids(arrangeGround(all, null))).toEqual(["recovery", "sleep", "strain"]);
  });

  it("brings an asked-for series forward with recovery directly behind it", () => {
    expect(ids(arrangeGround(all, "sleep"))).toEqual(["sleep", "recovery", "strain"]);
    expect(ids(arrangeGround(all, "strain"))).toEqual(["strain", "recovery", "sleep"]);
    expect(ids(arrangeGround(all, "hrv"))).toEqual(["hrv", "recovery", "sleep"]);
  });

  it("works with whatever the device has: a missing series is left out, and the first that can be drawn leads", () => {
    // No strain (a Garmin main device today): recovery in front of sleep and HRV.
    const noStrain = all.filter((s) => s.id !== "strain");
    expect(ids(arrangeGround(noStrain, null))).toEqual(["recovery", "sleep", "hrv"]);
    // Too few recovery readings to draw (an Apple Watch still forming its baseline): sleep leads.
    const calibrating = [series("recovery", 2), ...all.slice(1)];
    expect(ids(arrangeGround(calibrating, null))).toEqual(["sleep", "strain", "hrv"]);
    // Asking for a series that cannot be drawn changes nothing.
    expect(ids(arrangeGround(calibrating, "recovery"))).toEqual(["sleep", "strain", "hrv"]);
    expect(arrangeGround([series("recovery", 2)], null)).toBeNull();
    expect(arrangeGround([], "sleep")).toBeNull();
  });
});
