import "server-only";
import { getBodyMeasurements } from "@/lib/db/body";
import { getDailySource } from "@/lib/db/daily-source";
import {
  type FoodEntry,
  type FuelGoal,
  type FuelProfile,
  type Macros,
  type Meal,
  getDailyEnergyKj,
  getDailyFuelTotals,
  getFoodEntries,
  getFuelProfile,
} from "@/lib/db/fuel";
import { getWorkoutRowsRange, getWorkoutSourceMarkers } from "@/lib/db/workouts";
import { shiftDate } from "@/lib/range";
import {
  type DayEnergy,
  type DayTarget,
  type FuelSuggestion,
  KJ_PER_KCAL,
  dayTarget,
  measuredRestDayKcal,
  suggestFuel,
  workoutsForDay,
} from "./targets";

// The reads behind GET /api/fuel and Coach's query_food. Every read is scoped
// to `userId`; "today" is the person's own calendar day in `tz`.

export const HISTORY_DAYS = 14;

export type FuelMeal = Macros & {
  meal: Meal;
  first_eaten_at: string | null;
  place: string | null;
  entries: FoodEntry[];
};

export type FuelDay = {
  date: string;
  profile: FuelProfile | null;
  /** Only before the first-run questions are answered. */
  suggestion?: FuelSuggestion;
  target: DayTarget | null;
  totals: Macros;
  /** Newest meal first. */
  meals: FuelMeal[];
  /** The last finished days with anything logged, oldest first. */
  history: { date: string; kcal: number }[];
};

const DEVICE_NAMES: Record<string, string> = {
  whoop: "Whoop",
  apple_health: "Apple Watch",
  garmin: "Garmin",
};

const round1 = (n: number) => Math.round(n * 10) / 10;

function sum(entries: Pick<FoodEntry, "kcal" | "protein_g" | "carbs_g" | "fat_g">[]): Macros {
  return entries.reduce<Macros>(
    (acc, e) => ({
      kcal: round1(acc.kcal + e.kcal),
      protein_g: round1(acc.protein_g + e.protein_g),
      carbs_g: round1(acc.carbs_g + e.carbs_g),
      fat_g: round1(acc.fat_g + e.fat_g),
    }),
    { kcal: 0, protein_g: 0, carbs_g: 0, fat_g: 0 },
  );
}

function eatenKey(e: FoodEntry): string {
  return e.eaten_at ?? e.created_at;
}

/** Group a day's entries into meals, newest meal first, foods in eaten order. */
export function groupMeals(entries: FoodEntry[]): FuelMeal[] {
  const byMeal = new Map<Meal, FoodEntry[]>();
  for (const e of entries) {
    const list = byMeal.get(e.meal) ?? [];
    list.push(e);
    byMeal.set(e.meal, list);
  }
  const meals: FuelMeal[] = [];
  for (const [meal, list] of byMeal) {
    list.sort((a, b) => (eatenKey(a) < eatenKey(b) ? -1 : eatenKey(a) > eatenKey(b) ? 1 : a.id - b.id));
    const places = list.map((e) => e.place).filter((p): p is string => !!p);
    const place =
      places.length > 0 && places.every((p) => p === places[0]) ? places[0] : null;
    meals.push({
      meal,
      ...sum(list),
      first_eaten_at: list[0] ? eatenKey(list[0]) : null,
      place,
      entries: list,
    });
  }
  const last = (m: FuelMeal) => eatenKey(m.entries[m.entries.length - 1]);
  return meals.sort((a, b) => (last(a) < last(b) ? 1 : -1));
}

function healthKitOnly(userId: number, start: string, end: string): Set<string> {
  const ids = new Set<string>();
  for (const [id, m] of getWorkoutSourceMarkers(userId, start, end)) {
    if (m.source === "healthkit") ids.add(id);
  }
  return ids;
}

/** Target for one day: base plus that day's workouts. */
export function targetForDay(
  userId: number,
  profile: FuelProfile,
  date: string,
  tz: string,
): DayTarget {
  const start = shiftDate(date, -1);
  const end = shiftDate(date, 1);
  const rows = getWorkoutRowsRange(userId, start, end);
  return dayTarget(profile, workoutsForDay(rows, healthKitOnly(userId, start, end), date, tz));
}

/** The last four finished weeks of measured burn, per day. */
function measuredDays(userId: number, today: string, tz: string): DayEnergy[] {
  const start = shiftDate(today, -28);
  const end = shiftDate(today, -1);
  const daily = getDailyEnergyKj(userId, start, end);
  if (daily.length === 0) return [];
  const rows = getWorkoutRowsRange(userId, shiftDate(start, -1), today);
  const hk = healthKitOnly(userId, shiftDate(start, -1), today);
  return daily
    .filter((d) => d.kilojoule != null && d.kilojoule > 0)
    .map((d) => ({
      date: d.date,
      total_kcal: (d.kilojoule as number) / KJ_PER_KCAL,
      workout_kcal: workoutsForDay(rows, hk, d.date, tz).reduce((s, w) => s + w.kcal, 0),
    }));
}

/** Starting numbers for the first-run questions, for `goal`. */
export function loadSuggestion(userId: number, today: string, tz: string, goal: FuelGoal): FuelSuggestion {
  const weight = getBodyMeasurements(userId)?.weight_kilogram ?? null;
  const source = getDailySource(userId);
  return suggestFuel({
    goal,
    weightKg: weight,
    measuredRestKcal: measuredRestDayKcal(measuredDays(userId, today, tz)),
    deviceName: source ? DEVICE_NAMES[source] ?? null : null,
  });
}

/** `page` adds what only the Fuel page shows: the history and, before set-up, a suggestion. */
export function loadFuelDay(userId: number, date: string, tz: string, page = true): FuelDay {
  const profile = getFuelProfile(userId);
  const entries = getFoodEntries(userId, date, date);
  const history = page
    ? getDailyFuelTotals(userId, shiftDate(date, -HISTORY_DAYS), shiftDate(date, -1)).map((d) => ({
        date: d.date,
        kcal: Math.round(d.kcal),
      }))
    : [];
  return {
    date,
    profile,
    ...(profile || !page ? {} : { suggestion: loadSuggestion(userId, date, tz, "train") }),
    target: profile ? targetForDay(userId, profile, date, tz) : null,
    totals: sum(entries),
    meals: groupMeals(entries),
    history,
  };
}
