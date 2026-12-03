// @vitest-environment node
import { describe, expect, it } from "vitest";
import {
  garminSportName,
  garminStartToIso,
  MIN_OVERLAP_RATIO,
  normalizeGarminActivity,
  overlapRatio,
} from "./match";
import { isGenericSport, sportsCompatible } from "@/lib/healthkit/match";

const iv = (start: string, minutes: number) => {
  const startMs = Date.parse(start);
  return { startMs, endMs: startMs + minutes * 60_000 };
};

describe("overlapRatio", () => {
  it("matches the motivating run: Whoop 22:49:00 / 137 min vs Garmin 22:51:40 / 128 min", () => {
    const whoop = iv("2026-11-30T22:49:00.550Z", 137);
    const garmin = {
      startMs: Date.parse("2026-11-30T22:51:40.000Z"),
      endMs: Date.parse("2026-11-30T22:51:40.000Z") + 7670.09521484375 * 1000,
    };
    // The old ±60 s start match misses this pair (160 s apart)…
    expect(Math.abs(whoop.startMs - garmin.startMs)).toBeGreaterThan(60_000);
    // …but the sessions overlap almost completely.
    expect(overlapRatio(whoop, garmin)).toBeGreaterThan(0.99);
    expect(overlapRatio(whoop, garmin)).toBeGreaterThanOrEqual(MIN_OVERLAP_RATIO);
  });

  it("is symmetric and measured against the shorter session", () => {
    const long = iv("2026-11-30T10:00:00Z", 120);
    const short = iv("2026-11-30T10:30:00Z", 30); // fully inside the long one
    expect(overlapRatio(long, short)).toBe(1);
    expect(overlapRatio(short, long)).toBe(1);
  });

  it("is partial for a half overlap and zero for disjoint or touching sessions", () => {
    expect(overlapRatio(iv("2026-11-30T10:00:00Z", 60), iv("2026-11-30T10:30:00Z", 60))).toBeCloseTo(0.5);
    expect(overlapRatio(iv("2026-11-30T10:00:00Z", 60), iv("2026-11-30T11:00:00Z", 60))).toBe(0);
    expect(overlapRatio(iv("2026-11-30T10:00:00Z", 30), iv("2026-11-30T15:00:00Z", 30))).toBe(0);
  });

  it("is 0 for zero or negative length intervals", () => {
    expect(overlapRatio({ startMs: 5, endMs: 5 }, iv("2026-11-30T10:00:00Z", 60))).toBe(0);
    expect(overlapRatio({ startMs: 9, endMs: 3 }, iv("2026-11-30T10:00:00Z", 60))).toBe(0);
  });
});

describe("garminStartToIso", () => {
  it("reads startTimeGMT as UTC", () => {
    expect(garminStartToIso("2026-11-30 22:51:40")).toBe("2026-11-30T22:51:40.000Z");
  });
  it("rejects garbage", () => {
    expect(garminStartToIso("yesterday")).toBeNull();
    expect(garminStartToIso("")).toBeNull();
  });
});

describe("garminSportName", () => {
  it("names known and unknown keys, and refuses to name generic ones", () => {
    // Same lowercase vocabulary as Whoop/HealthKit rows, so stats don't split.
    expect(garminSportName("running")).toBe("running");
    expect(garminSportName("trail_running")).toBe("running");
    expect(garminSportName("indoor_cycling")).toBe("cycling");
    expect(garminSportName("strength_training")).toBe("weightlifting");
    expect(garminSportName("lap_swimming")).toBe("swimming");
    expect(garminSportName("stand_up_paddleboarding")).toBe("stand-up-paddleboarding");
    expect(garminSportName("other")).toBeNull();
    expect(garminSportName(null)).toBeNull();
  });
});

describe("normalizeGarminActivity", () => {
  const item = {
    activityId: 25251408343,
    activityName: "Norwood Running",
    startTimeGMT: "2026-11-30 22:51:40",
    duration: 7670.09521484375,
    distance: 13063.3896484375,
    averageHR: 144,
    maxHR: 168,
    averageSpeed: 1.7029999494552612,
    averageRunningCadenceInStepsPerMinute: 157.15625,
    elevationGain: 117.43255805969238,
    calories: 1291,
    hrTimeInZone_1: 94.996,
    hrTimeInZone_2: 1200,
    activityType: { typeKey: "running" },
  };

  it("maps the Personal API fields we use", () => {
    const n = normalizeGarminActivity(item)!;
    expect(n).toMatchObject({
      activity_id: "25251408343",
      start_utc: "2026-11-30T22:51:40.000Z",
      type_key: "running",
      sport: "running",
      distance_m: 13063.3896484375,
      avg_hr: 144,
      avg_cadence_spm: 157.15625,
      elevation_gain_m: 117.43255805969238,
    });
    expect(n.end_utc).toBe(new Date(Date.parse("2026-11-30T22:51:40Z") + 7670095.21484375).toISOString());
    expect(n.hr_zones).toEqual([94.996, 1200, 0, 0, 0]);
  });

  it("drops rows it cannot place in time", () => {
    expect(normalizeGarminActivity({ ...item, activityId: undefined })).toBeNull();
    expect(normalizeGarminActivity({ ...item, startTimeGMT: "nope" })).toBeNull();
    expect(normalizeGarminActivity({ ...item, duration: 0 })).toBeNull();
  });

  it("treats a zero distance as absent", () => {
    expect(normalizeGarminActivity({ ...item, distance: 0 })!.distance_m).toBeNull();
  });
});

describe("generic sport compatibility (HealthKit <-> Whoop dedup)", () => {
  it("lets Whoop 'activity' and HealthKit 'workout' match, which the strict check refused", () => {
    expect(isGenericSport("activity")).toBe(true);
    expect(isGenericSport("Workout")).toBe(true);
    expect(sportsCompatible("activity", "workout")).toBe(true);
  });
  it("lets a generic label match a named sport, but not two different named sports", () => {
    expect(sportsCompatible("Activity", "Running")).toBe(true);
    expect(sportsCompatible("workout", "soccer")).toBe(true);
    expect(sportsCompatible("Running", "Soccer")).toBe(false);
    expect(sportsCompatible("Running", "run")).toBe(true);
  });
  it("still refuses empty labels", () => {
    expect(sportsCompatible("", "workout")).toBe(false);
    expect(sportsCompatible(null, null)).toBe(false);
  });
});
