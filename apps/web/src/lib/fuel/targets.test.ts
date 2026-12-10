import { describe, expect, it } from "vitest";
import {
  carbsFor,
  dayTarget,
  measuredRestDayKcal,
  suggestFuel,
  validateProfileNumbers,
  workoutsForDay,
  type WorkoutEnergyRow,
} from "./targets";

const row = (over: Partial<WorkoutEnergyRow>): WorkoutEnergyRow => ({
  id: "w1",
  date: "2026-12-09",
  sport: "running",
  duration_sec: 3000,
  kilojoule: 2720,
  distance_m: 9656,
  start_utc: "2026-12-09T13:00:00Z",
  ...over,
});

describe("dayTarget", () => {
  it("adds the day's workout energy to the base and splits carbs from what is left", () => {
    // The reference tracker's day: 2,150 base + 650 for a 6 mi run = 2,800,
    // 130 g protein, 65 g fat, so (2800 - 520 - 585) / 4 = 424 g carbs.
    const target = dayTarget(
      { base_kcal: 2150, protein_g: 130, fat_g: 65 },
      [{ id: "run", sport: "running", kcal: 650, distance_m: 9656, start: null }],
    );
    expect(target).toMatchObject({ kcal: 2800, base_kcal: 2150, workout_kcal: 650, protein_g: 130, carbs_g: 424, fat_g: 65 });
  });

  it("never asks for negative carbs", () => {
    expect(carbsFor(1500, 250, 100)).toBe(0);
  });
});

describe("workoutsForDay", () => {
  it("counts sessions by their local start date, not the stored UTC date", () => {
    // 01:30 UTC on Dec 10 is still Dec 9 in New York.
    const late = row({ id: "late", date: "2026-12-10", start_utc: "2026-12-10T01:30:00Z" });
    expect(workoutsForDay([late], new Set(), "2026-12-09", "America/New_York").map((w) => w.id)).toEqual(["late"]);
    expect(workoutsForDay([late], new Set(), "2026-12-10", "America/New_York")).toEqual([]);
  });

  it("drops sessions under three minutes and sessions without recorded energy", () => {
    const blip = row({ id: "blip", duration_sec: 90 });
    const noEnergy = row({ id: "none", kilojoule: null, start_utc: "2026-12-09T18:00:00Z" });
    expect(workoutsForDay([blip, noEnergy], new Set(), "2026-12-09", "UTC")).toEqual([]);
  });

  it("drops a HealthKit-only copy of a session another source already has", () => {
    const whoop = row({ id: "whoop" });
    const copy = row({ id: "hk:1", start_utc: "2026-12-09T13:01:00Z", duration_sec: 2950 });
    const other = row({ id: "hk:2", start_utc: "2026-12-09T19:00:00Z", duration_sec: 1200, kilojoule: 418.4 });
    const kept = workoutsForDay([whoop, copy, other], new Set(["hk:1", "hk:2"]), "2026-12-09", "UTC");
    expect(kept.map((w) => w.id)).toEqual(["whoop", "hk:2"]);
    expect(kept.map((w) => w.kcal)).toEqual([650, 100]);
  });
});

describe("suggestFuel", () => {
  it("prefers the device's measured rest-day burn", () => {
    const s = suggestFuel({ goal: "train", weightKg: 72, measuredRestKcal: 2163, deviceName: "Whoop" });
    expect(s).toMatchObject({ rest_day_kcal: 2150, base_kcal: 2150, base_source: "Whoop measured", protein_g: 130 });
    expect(s.fat_g).toBe(65);
  });

  it("adjusts the base for the goal", () => {
    expect(suggestFuel({ goal: "lose", weightKg: null, measuredRestKcal: 2400, deviceName: null }).base_kcal).toBe(2000);
    expect(suggestFuel({ goal: "gain", weightKg: null, measuredRestKcal: 2400, deviceName: null }).base_kcal).toBe(2700);
  });

  it("falls back to weight, then to a plain starting point", () => {
    expect(suggestFuel({ goal: "track", weightKg: 80, measuredRestKcal: null, deviceName: null })).toMatchObject({
      base_kcal: 2500,
      base_source: "Estimated from your weight",
      protein_g: 130,
    });
    expect(suggestFuel({ goal: "train", weightKg: null, measuredRestKcal: null, deviceName: null })).toMatchObject({
      base_kcal: 2200,
      base_source: "A starting point",
      weight_kg: null,
    });
  });
});

describe("measuredRestDayKcal", () => {
  it("takes the median of days with the workouts taken out, and needs five days", () => {
    const days = [2100, 2200, 2150, 2900, 2120].map((total, i) => ({
      date: `2026-12-0${i + 1}`,
      total_kcal: total,
      workout_kcal: total > 2500 ? 750 : 0,
    }));
    expect(measuredRestDayKcal(days)).toBe(2150);
    expect(measuredRestDayKcal(days.slice(0, 4))).toBeNull();
  });
});

describe("validateProfileNumbers", () => {
  it("accepts sensible answers and names what's wrong otherwise", () => {
    expect(validateProfileNumbers({ base_kcal: 2150, protein_g: 130, fat_g: 65 })).toBeNull();
    expect(validateProfileNumbers({ base_kcal: 900, protein_g: 130, fat_g: 65 })).toMatch(/base_kcal/);
    expect(validateProfileNumbers({ base_kcal: 1500, protein_g: 300, fat_g: 100 })).toMatch(/no room for carbs/);
    expect(validateProfileNumbers({ base_kcal: 2150, protein_g: 130, fat_g: 65, weight_kg: 5 })).toMatch(/weight_kg/);
  });
});
