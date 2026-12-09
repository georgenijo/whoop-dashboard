import { describe, expect, it } from "vitest";
import type { WorkoutDetailResponse } from "@/lib/ios/workout-detail";
import {
  buildRunDetail,
  energyRow,
  heartRate,
  strainDayNote,
  timeOfDayPhrase,
  weekGround,
  zoneMaxHr,
  zoneRows,
  type RunContext,
} from "./run-detail";

const MILE = 1609.344;

const context = (over: Partial<RunContext> = {}): RunContext => ({
  unit: "mi",
  records: { longest_run: null, biggest_run_week: null },
  today: "2026-12-09",
  weeks: [],
  runDistanceByWeek: [],
  dayStrain: null,
  ...over,
});

function workout(over: Record<string, unknown> = {}): WorkoutDetailResponse {
  return {
    id: "w1",
    date: "2026-12-06",
    sport: "Running",
    source: "whoop",
    start_local: "2026-12-06T09:40:00",
    end_local: null,
    duration_sec: 5280,
    strain: 18.3,
    avg_hr: 150,
    max_hr: 182,
    kilojoule: null,
    distance_m: null,
    zones: null,
    hr_series: null,
    profile: { max_hr: 190, resting_hr: 50 },
    derived: null,
    ...over,
  } as WorkoutDetailResponse;
}

/** A Garmin run: a 3-mile line due north with a heart rate that climbs from zone 2 to zone 4. */
function garminRun(over: Record<string, unknown> = {}): WorkoutDetailResponse {
  const n = 120;
  const hr = Array.from({ length: n }, (_, i) => 125 + (i / (n - 1)) * 40); // 125 → 165
  const dist = Array.from({ length: n }, (_, i) => (i / (n - 1)) * 3 * MILE);
  const points = Array.from({ length: 60 }, (_, i) => [40 + i * 0.0008, -75]);
  return workout({
    garmin: {
      distance_m: 3 * MILE,
      avg_hr: 146,
      max_hr: 170,
      avg_pace_sec_per_km: 500,
      elevation_gain_m: 85.6,
      hr_zone_seconds: [0, 600, 900, 300, 0],
      route: { points },
      series: { step_sec: 5, hr, alt: hr.map((v) => v / 3), dist },
      laps: [
        { index: 1, start_sec: 0, duration_sec: 840, distance_m: MILE, avg_hr: null, max_hr: null, avg_speed_mps: null },
        { index: 2, start_sec: 840, duration_sec: 800, distance_m: MILE, avg_hr: null, max_hr: null, avg_speed_mps: null },
        { index: 3, start_sec: 1640, duration_sec: 860, distance_m: MILE, avg_hr: null, max_hr: null, avg_speed_mps: null },
      ],
      extras: { moving_duration_s: 2500 },
    },
    ...over,
  });
}

describe("buildRunDetail with a Garmin run", () => {
  const model = buildRunDetail(garminRun(), context());

  it("leads with distance and the time", () => {
    expect(model.title).toBe("Run");
    expect(model.dateLine).toBe("Sunday, December 6");
    expect(model.hero).toMatchObject({
      figure: "3.00",
      unit: "mi",
      lead: "In 42 min.",
      quiet: "Sunday at 9:40 in the morning.",
    });
    expect(model.askCoachTitle).toBe("Ask Coach about this run");
  });

  it("has pace with the fastest mile, heart rate and strain rows", () => {
    expect(model.rows.map((r) => r.id)).toEqual(["pace", "hr", "strain"]);
    expect(model.rows[0]).toMatchObject({ figure: "13:25", unit: null, label: "Average pace per mile", note: "Fastest mile 13:20" });
    expect(model.rows[1]).toMatchObject({ figure: "146", unit: "bpm", note: "Whoop read 150" });
    expect(model.rows[2]).toMatchObject({ figure: "18.3", note: "Whoop" });
  });

  it("draws the route colored by zone with a bead per mile", () => {
    expect(model.hasRoute).toBe(true);
    expect(model.hasHeartRate).toBe(true);
    expect(model.maxHr).toBe(190);
    expect(model.beads.map((b) => b.index)).toEqual([1, 2, 3]);
    const zones = model.segments.map((s) => s.zone);
    expect(zones[0]).toBeLessThan(zones[zones.length - 1]);
    expect(new Set(zones).size).toBeGreaterThan(1);
    expect(model.splitPaceLabels).toEqual(["14:00", "13:20", "14:20"]);
    expect(model.splitEdges).toHaveLength(3);
    expect(model.weekGround).toBeNull();
  });

  it("labels the average heart rate and the climb", () => {
    expect(model.averageHr).toBe(146);
    expect(model.averageHrLabel).toBe("Average 146 bpm, Garmin");
    expect(model.climbLabel).toBe("Climbed 281 ft");
  });

  it("lists Garmin's zone minutes, highest first, hiding empty zones", () => {
    expect(model.zones).toEqual([
      { zone: 4, minutes: 5, label: "Zone 4" },
      { zone: 3, minutes: 15, label: "Zone 3" },
      { zone: 2, minutes: 10, label: "Zone 2" },
    ]);
  });
});

describe("the strain row", () => {
  const strainNote = (dayStrain: number | null) =>
    buildRunDetail(garminRun(), context({ dayStrain })).rows.find((r) => r.id === "strain")?.note;

  it("names the day's strain when it is at least the session's", () => {
    expect(strainNote(19.1)).toBe("Whoop, on a 19.1 day");
    expect(strainNote(null)).toBe("Whoop");
  });

  it("does not quote a day that is easier than the session", () => {
    expect(strainNote(5.2)).toBe("Whoop");
  });
});

describe("buildRunDetail without a route", () => {
  it("collapses the plate and leads with the session's time", () => {
    const lift = workout({ sport: "Weightlifting", duration_sec: 2700, avg_hr: 110, strain: 6.2, kilojoule: 1200 });
    const model = buildRunDetail(lift, context());
    expect(model.hasRoute).toBe(false);
    expect(model.title).toBe("Weightlifting");
    expect(model.hero).toMatchObject({ figure: "45", unit: "min", lead: "45 min of weightlifting." });
    expect(model.rows.map((r) => r.id)).toEqual(["hr", "strain", "energy"]);
    expect(model.askCoachTitle).toBe("Ask Coach about this session");
  });

  it("falls back to the week's sport on the ground when there is no heart-rate series", () => {
    const week = {
      start: "2026-12-07",
      end: "2026-12-13",
      is_current: true,
      sessions: [{ id: "x", date: "2026-12-08", start: null, sport: "Weightlifting", duration_sec: 3000, distance_m: null, strain: null, avg_hr: null, sources: [], has_route: false }],
      totals: { sessions: 1, duration_sec: 3000, run_distance_m: 0 },
      recovery_avg: null,
      sleep_avg_hours: null,
      steps: [],
    };
    const model = buildRunDetail(workout({ sport: "Weightlifting", date: "2026-12-08" }), context({ weeks: [week] }));
    expect(model.weekGround?.isRun).toBe(false);
    expect(model.weekGround?.days).toBe(12);
    expect(model.weekGround?.markUnit).toBe(11);
    expect(model.weekGround?.readings[11]).toMatchObject({ figure: "50", unitText: "min" });
  });
});

describe("hero sentences", () => {
  it("celebrates the longest run with the gain over the previous one", () => {
    const records = {
      longest_run: { workout_id: "w1", date: "2026-12-06", distance_m: 3 * MILE, previous_best_m: 2 * MILE },
      biggest_run_week: null,
    };
    const model = buildRunDetail(garminRun(), context({ records }));
    expect(model.hero.lead).toBe("Your longest run yet.");
    expect(model.hero.rest).toBe("1.0 mi farther than your previous longest, in 42 min.");
  });

  it("notes the biggest running week", () => {
    const records = { longest_run: null, biggest_run_week: { start: "2026-11-30", distance_m: 3 * MILE, previous_best_m: null } };
    const model = buildRunDetail(garminRun(), context({ records }));
    expect(model.hero.rest).toBe("It made last week your biggest running week this year.");
  });
});

describe("heart rate", () => {
  it("prefers Garmin and names Whoop when they differ by 3 bpm or more", () => {
    expect(heartRate(146, 150)).toMatchObject({ value: 146, source: "Garmin", note: "Whoop read 150" });
    expect(heartRate(146, 148)).toMatchObject({ note: "Garmin and Whoop agree" });
    expect(heartRate(146, 149)).toMatchObject({ note: "Whoop read 149" });
    expect(heartRate(146, null)).toMatchObject({ source: "Garmin", note: "Garmin" });
    expect(heartRate(null, 150)).toMatchObject({ value: 150, source: "Whoop", note: "Whoop" });
    expect(heartRate(null, null)).toBeNull();
  });

  it("measures zones against the profile's max, else the highest seen", () => {
    expect(zoneMaxHr(workout())).toBe(190);
    expect(zoneMaxHr(workout({ profile: { max_hr: null, resting_hr: null }, max_hr: 182 }))).toBe(182);
    expect(zoneMaxHr(workout({ profile: { max_hr: null, resting_hr: null }, max_hr: null }))).toBeNull();
  });
});

describe("zones and words", () => {
  it("uses Whoop's zone milliseconds without Garmin's", () => {
    const rows = zoneRows(workout({ zones: { z1_ms: 0, z2_ms: 120_000, z3_ms: 600_000, z4_ms: 0, z5_ms: 0 } }));
    expect(rows).toEqual([
      { zone: 3, minutes: 10, label: "Zone 3" },
      { zone: 2, minutes: 2, label: "Zone 2" },
    ]);
    expect(zoneRows(workout())).toEqual([]);
  });

  it("writes the strain note with the right article", () => {
    expect(strainDayNote(17.6)).toBe("Whoop, on a 17.6 day");
    expect(strainDayNote(8.2)).toBe("Whoop, on an 8.2 day");
    expect(strainDayNote(11)).toBe("Whoop, on an 11.0 day");
    expect(strainDayNote(18.4)).toBe("Whoop, on an 18.4 day");
  });

  it("converts energy to kcal", () => {
    expect(energyRow(2400)).toMatchObject({ figure: "574", unit: "kcal" });
    expect(energyRow(null)).toBeNull();
    expect(energyRow(0)).toBeNull();
  });

  it("describes the time of day", () => {
    expect(timeOfDayPhrase("2026-12-06T09:40:00", "2026-12-06")).toBe("Sunday at 9:40 in the morning.");
    expect(timeOfDayPhrase("2026-12-06T00:05:00", "2026-12-06")).toBe("Sunday at 12:05 at night.");
    expect(timeOfDayPhrase("2026-12-06T18:30:00", "2026-12-06")).toBe("Sunday at 6:30 in the evening.");
    expect(timeOfDayPhrase(null, "2026-12-06")).toBeNull();
  });
});

describe("weekGround", () => {
  it("is the server's running series for a run, marking this session's week", () => {
    const runDistanceByWeek = [
      { start: "2026-11-30", distance_m: 8000 },
      { start: "2026-12-07", distance_m: 3000 },
    ];
    const ground = weekGround("Running", "2026-12-02", context({ runDistanceByWeek }))!;
    expect(ground.isRun).toBe(true);
    expect(ground.markUnit).toBe(10);
    expect(ground.samples[10].value).toBe(8000);
    expect(ground.samples[0].value).toBe(0);
    expect(ground.partialLast).toBe(true);
  });

  it("is null without any weeks loaded or any time in the sport", () => {
    expect(weekGround("Running", "2026-12-02", context())).toBeNull();
    expect(weekGround("Weightlifting", "2026-12-02", context())).toBeNull();
    expect(weekGround("Running", "2026-12-02", context({ today: null }))).toBeNull();
  });
});
