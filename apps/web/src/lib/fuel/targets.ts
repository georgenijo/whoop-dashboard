// Fuel targets. Pure: no DB access, so the rules are testable with plain rows.
//
// The day's calorie target is the person's base (the answer to "how much do
// you eat on a day without training") plus the energy of the day's workouts.
// Protein and fat are fixed grams from the first-run answers; carbs take what
// is left: (kcal - 4 x protein - 9 x fat) / 4.

import type { FuelGoal, FuelProfile } from "@/lib/db/fuel";
import { DUPLICATE_OVERLAP, MIN_SESSION_SEC, dateInTz } from "@/lib/ios/activity";

export const KJ_PER_KCAL = 4.184;

export type WorkoutEnergyRow = {
  id: string;
  date: string;
  sport: string | null;
  duration_sec: number | null;
  kilojoule: number | null;
  distance_m: number | null;
  start_utc: string | null;
};

export type WorkoutEnergy = {
  id: string;
  sport: string;
  kcal: number;
  distance_m: number | null;
  start: string | null;
};

function span(row: WorkoutEnergyRow): [number, number] | null {
  if (!row.start_utc || row.duration_sec == null) return null;
  const t = Date.parse(row.start_utc);
  return Number.isNaN(t) ? null : [t, t + row.duration_sec * 1000];
}

/**
 * The workouts that count toward `date` in `tz`: the same selection the
 * Activity log shows (at least three minutes, local start date, a HealthKit-
 * only copy of another source's session dropped), with recorded energy.
 */
export function workoutsForDay(
  rows: WorkoutEnergyRow[],
  healthKitOnlyIds: ReadonlySet<string>,
  date: string,
  tz: string,
): WorkoutEnergy[] {
  const onDay = rows.filter((row) => {
    if (row.duration_sec == null || !(row.duration_sec >= MIN_SESSION_SEC)) return false;
    if (row.start_utc) {
      const t = new Date(row.start_utc);
      if (!Number.isNaN(t.getTime())) return dateInTz(t, tz) === date;
    }
    return row.date === date;
  });
  const others = onDay
    .filter((row) => !healthKitOnlyIds.has(row.id))
    .map(span)
    .filter((s): s is [number, number] => s != null);
  const kept = onDay.filter((row) => {
    if (!healthKitOnlyIds.has(row.id)) return true;
    const a = span(row);
    if (!a) return true;
    return !others.some((b) => {
      const overlap = Math.min(a[1], b[1]) - Math.max(a[0], b[0]);
      return overlap > 0 && overlap >= DUPLICATE_OVERLAP * Math.min(a[1] - a[0], b[1] - b[0]);
    });
  });
  return kept
    .filter((row) => row.kilojoule != null && row.kilojoule > 0)
    .map((row) => ({
      id: row.id,
      sport: row.sport ?? "Workout",
      kcal: Math.round((row.kilojoule as number) / KJ_PER_KCAL),
      distance_m: row.distance_m != null && row.distance_m > 0 ? row.distance_m : null,
      start: row.start_utc,
    }))
    .sort((a, b) => ((a.start ?? "") < (b.start ?? "") ? -1 : 1));
}

export type DayTarget = {
  kcal: number;
  base_kcal: number;
  workout_kcal: number;
  workouts: WorkoutEnergy[];
  protein_g: number;
  carbs_g: number;
  fat_g: number;
};

export function carbsFor(kcal: number, proteinG: number, fatG: number): number {
  return Math.max(0, Math.round((kcal - 4 * proteinG - 9 * fatG) / 4));
}

export function dayTarget(
  profile: Pick<FuelProfile, "base_kcal" | "protein_g" | "fat_g">,
  workouts: WorkoutEnergy[],
): DayTarget {
  const workoutKcal = workouts.reduce((sum, w) => sum + w.kcal, 0);
  const kcal = profile.base_kcal + workoutKcal;
  return {
    kcal,
    base_kcal: profile.base_kcal,
    workout_kcal: workoutKcal,
    workouts,
    protein_g: profile.protein_g,
    carbs_g: carbsFor(kcal, profile.protein_g, profile.fat_g),
    fat_g: profile.fat_g,
  };
}

// --- first-run suggestion ---------------------------------------------------

/** A finished day's measured energy: the whole day, and the part spent training. */
export type DayEnergy = { date: string; total_kcal: number; workout_kcal: number };

export type FuelSuggestion = {
  goal: FuelGoal;
  /** What a day without a workout burns, before the goal adjusts it. */
  rest_day_kcal: number;
  base_kcal: number;
  base_source: string;
  weight_kg: number | null;
  protein_g: number;
  fat_g: number;
};

const MIN_MEASURED_DAYS = 5;
const GOAL_ADJUST: Record<FuelGoal, number> = { train: 0, track: 0, lose: -400, gain: 300 };
const PROTEIN_PER_KG: Record<FuelGoal, number> = { train: 1.8, track: 1.6, lose: 2.0, gain: 1.8 };
const FAT_SHARE = 0.27;
const MIN_BASE_KCAL = 1200;
const MAX_BASE_KCAL = 6000;

const roundTo = (n: number, step: number) => Math.round(n / step) * step;

function median(values: number[]): number {
  const sorted = [...values].sort((a, b) => a - b);
  const mid = Math.floor(sorted.length / 2);
  return sorted.length % 2 ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2;
}

/**
 * What a day without a workout burns: the median of measured days with the
 * workout energy taken out. Null when the device has fewer than five days.
 */
export function measuredRestDayKcal(days: DayEnergy[]): number | null {
  const values = days
    .filter((d) => d.total_kcal > 0)
    .map((d) => d.total_kcal - Math.max(0, d.workout_kcal))
    .filter((v) => v >= MIN_BASE_KCAL && v <= MAX_BASE_KCAL);
  return values.length >= MIN_MEASURED_DAYS ? median(values) : null;
}

/**
 * Starting numbers for the first-run questions. The device's measured burn
 * wins; with none, body weight gives a rough figure; with neither, 2,200.
 * Every number is shown to the person, who can change it before saving.
 */
export function suggestFuel(input: {
  goal: FuelGoal;
  weightKg: number | null;
  measuredRestKcal: number | null;
  deviceName: string | null;
}): FuelSuggestion {
  const weight = input.weightKg != null && input.weightKg > 25 && input.weightKg < 350 ? input.weightKg : null;
  let rest: number;
  let source: string;
  if (input.measuredRestKcal != null) {
    rest = input.measuredRestKcal;
    source = `${input.deviceName ?? "Your device"} measured`;
  } else if (weight != null) {
    rest = weight * 31;
    source = "Estimated from your weight";
  } else {
    rest = 2200;
    source = "A starting point";
  }
  rest = roundTo(rest, 50);
  const base = Math.min(MAX_BASE_KCAL, Math.max(MIN_BASE_KCAL + 300, rest + GOAL_ADJUST[input.goal]));
  const protein = weight != null ? roundTo(weight * PROTEIN_PER_KG[input.goal], 5) : 130;
  const fat = roundTo((base * FAT_SHARE) / 9, 5);
  return {
    goal: input.goal,
    rest_day_kcal: rest,
    base_kcal: roundTo(base, 50),
    base_source: source,
    weight_kg: weight != null ? Math.round(weight * 10) / 10 : null,
    protein_g: protein,
    fat_g: fat,
  };
}

/** Validates the answers a client sends; returns a reason when they don't hold. */
export function validateProfileNumbers(input: Record<string, unknown>): string | null {
  const isInt = (v: unknown, lo: number, hi: number) =>
    typeof v === "number" && Number.isFinite(v) && v >= lo && v <= hi;
  if (!isInt(input.base_kcal, MIN_BASE_KCAL, MAX_BASE_KCAL)) return "base_kcal must be 1200-6000";
  if (!isInt(input.protein_g, 20, 400)) return "protein_g must be 20-400";
  if (!isInt(input.fat_g, 10, 300)) return "fat_g must be 10-300";
  if (input.weight_kg != null && !isInt(input.weight_kg, 25, 350)) return "weight_kg must be 25-350";
  const kcal = input.base_kcal as number;
  if (4 * (input.protein_g as number) + 9 * (input.fat_g as number) > kcal) {
    return "protein and fat leave no room for carbs";
  }
  return null;
}
