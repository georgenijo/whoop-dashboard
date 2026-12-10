import "server-only";
import { randomUUID } from "node:crypto";
import { openWrite } from "./connection";
import { forDaily } from "./daily-source";
import { forUser } from "./scoped";
import { MEALS, type Meal } from "@/lib/fuel/meals";

// ---------------------------------------------------------------------------
// Fuel: food logging (docs/design/food-logging/CONTRACT.md).
//
// Three tenant tables, all scoped by user_id:
//   fuel_profiles   one row per person, from the first-run questions
//   fuel_estimates  what Claude read from a photo or a sentence; nothing is
//                   logged until the person says so
//   food_entries    the food that was logged, one row per item, totals with
//                   the quantity already applied
// Reads go through forUser(); writes bind user_id on the write connection.
// ---------------------------------------------------------------------------

export { MEALS, type Meal } from "@/lib/fuel/meals";
export const FOOD_SOURCES = ["published", "label", "photo_estimate", "typed"] as const;
export type FoodSource = (typeof FOOD_SOURCES)[number];
export const CONFIDENCES = ["high", "medium", "low"] as const;
export type Confidence = (typeof CONFIDENCES)[number];
export const FUEL_GOALS = ["train", "lose", "gain", "track"] as const;
export type FuelGoal = (typeof FUEL_GOALS)[number];
export type FuelOrigin = "sheet" | "coach";

export type Macros = { kcal: number; protein_g: number; carbs_g: number; fat_g: number };

/** One food as Claude read it: per-unit figures and the quantity eaten. */
export type EstimateItem = {
  name: string;
  quantity: number;
  unit: string | null;
  /** Stepper increment: 1 for countable things, 0.5 for sides. */
  step: number;
  per_unit: Macros;
  source: FoodSource;
  source_title: string | null;
  source_url: string | null;
  /** Always set on an estimate; null on a typed item logged without one. */
  confidence: Confidence | null;
  note: string | null;
};

export type FuelEstimate = {
  id: string;
  origin: FuelOrigin;
  turn_id: string | null;
  date: string | null;
  meal: Meal | null;
  eaten_at: string | null;
  place: string | null;
  note: string | null;
  items: EstimateItem[];
  created_at: string;
  logged_at: string | null;
};

export type FoodEntry = {
  id: number;
  date: string;
  eaten_at: string | null;
  meal: Meal;
  name: string;
  quantity: number;
  unit: string | null;
  kcal: number;
  protein_g: number;
  carbs_g: number;
  fat_g: number;
  source: FoodSource;
  source_title: string | null;
  source_url: string | null;
  confidence: Confidence | null;
  place: string | null;
  estimate_id: string | null;
  origin: FuelOrigin;
  created_at: string;
};

export type FuelProfile = {
  goal: FuelGoal;
  weight_kg: number | null;
  training_for: string | null;
  base_kcal: number;
  base_source: string | null;
  protein_g: number;
  fat_g: number;
  created_at: string;
  updated_at: string;
};

export function isMeal(value: unknown): value is Meal {
  return typeof value === "string" && (MEALS as readonly string[]).includes(value);
}

export function isFuelGoal(value: unknown): value is FuelGoal {
  return typeof value === "string" && (FUEL_GOALS as readonly string[]).includes(value);
}

const ENTRY_COLUMNS =
  "id, date, eaten_at, meal, name, quantity, unit, kcal, protein_g, carbs_g, fat_g, source, source_title, source_url, confidence, place, estimate_id, origin, created_at";

const ESTIMATE_COLUMNS =
  "id, origin, turn_id, date, meal, eaten_at, place, note, items_json, created_at, logged_at";

type EstimateRow = Omit<FuelEstimate, "items"> & { items_json: string };

function rowToEstimate(row: EstimateRow): FuelEstimate {
  let items: EstimateItem[] = [];
  try {
    const parsed = JSON.parse(row.items_json);
    if (Array.isArray(parsed)) items = parsed as EstimateItem[];
  } catch (err) {
    console.error("[fuel] corrupt items_json", { id: row.id, err });
  }
  const { items_json: _json, ...rest } = row;
  void _json;
  return { ...rest, items };
}

const round1 = (n: number) => Math.round(n * 10) / 10;

/** Figures for `quantity` units of an item, rounded to one decimal. */
export function itemTotals(item: Pick<EstimateItem, "quantity" | "per_unit">): Macros {
  return {
    kcal: round1(item.per_unit.kcal * item.quantity),
    protein_g: round1(item.per_unit.protein_g * item.quantity),
    carbs_g: round1(item.per_unit.carbs_g * item.quantity),
    fat_g: round1(item.per_unit.fat_g * item.quantity),
  };
}

/** The main device's measured daily energy (kJ) for finished days, for the first-run suggestion. */
export function getDailyEnergyKj(
  userId: number,
  startDate: string,
  endDate: string,
): { date: string; kilojoule: number | null }[] {
  return forDaily(userId).all<{ date: string; kilojoule: number | null }>(
    "SELECT date, kilojoule FROM cycles WHERE date >= ? AND date <= ? AND user_id = ?",
    startDate,
    endDate,
  );
}

// --- profile ----------------------------------------------------------------

export function getFuelProfile(userId: number): FuelProfile | null {
  return (
    forUser(userId).get<FuelProfile>(
      `SELECT goal, weight_kg, training_for, base_kcal, base_source, protein_g, fat_g, created_at, updated_at
         FROM fuel_profiles WHERE user_id = ?`,
    ) ?? null
  );
}

export type SaveFuelProfileInput = Omit<FuelProfile, "created_at" | "updated_at">;

/** Insert or replace the person's answers. Returns null only when the DB is absent. */
export function saveFuelProfile(userId: number, input: SaveFuelProfileInput): FuelProfile | null {
  const db = openWrite();
  if (!db) return null;
  try {
    const now = new Date().toISOString();
    db.prepare(
      `INSERT INTO fuel_profiles
         (user_id, goal, weight_kg, training_for, base_kcal, base_source, protein_g, fat_g, created_at, updated_at)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
       ON CONFLICT(user_id) DO UPDATE SET
         goal = excluded.goal,
         weight_kg = excluded.weight_kg,
         training_for = excluded.training_for,
         base_kcal = excluded.base_kcal,
         base_source = excluded.base_source,
         protein_g = excluded.protein_g,
         fat_g = excluded.fat_g,
         updated_at = excluded.updated_at`,
    ).run(
      userId,
      input.goal,
      input.weight_kg,
      input.training_for,
      input.base_kcal,
      input.base_source,
      input.protein_g,
      input.fat_g,
      now,
      now,
    );
    const row = db
      .prepare(
        `SELECT goal, weight_kg, training_for, base_kcal, base_source, protein_g, fat_g, created_at, updated_at
           FROM fuel_profiles WHERE user_id = ?`,
      )
      .get(userId) as FuelProfile | undefined;
    return row ?? null;
  } finally {
    db.close();
  }
}

// --- estimates --------------------------------------------------------------

export type SaveEstimateInput = {
  origin: FuelOrigin;
  turn_id?: string | null;
  date?: string | null;
  meal?: Meal | null;
  eaten_at?: string | null;
  place?: string | null;
  note?: string | null;
  items: EstimateItem[];
};

/** Keep what Claude read so it can be logged later, as shown. Never logs. */
export function saveFuelEstimate(userId: number, input: SaveEstimateInput): FuelEstimate | null {
  const db = openWrite();
  if (!db) return null;
  try {
    const id = randomUUID();
    const now = new Date().toISOString();
    db.prepare(
      `INSERT INTO fuel_estimates
         (id, user_id, origin, turn_id, date, meal, eaten_at, place, note, items_json, created_at)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
    ).run(
      id,
      userId,
      input.origin,
      input.turn_id ?? null,
      input.date ?? null,
      input.meal ?? null,
      input.eaten_at ?? null,
      input.place ?? null,
      input.note ?? null,
      JSON.stringify(input.items),
      now,
    );
    return {
      id,
      origin: input.origin,
      turn_id: input.turn_id ?? null,
      date: input.date ?? null,
      meal: input.meal ?? null,
      eaten_at: input.eaten_at ?? null,
      place: input.place ?? null,
      note: input.note ?? null,
      items: input.items,
      created_at: now,
      logged_at: null,
    };
  } finally {
    db.close();
  }
}

export function getFuelEstimate(userId: number, id: string): FuelEstimate | null {
  const row = forUser(userId).get<EstimateRow>(
    `SELECT ${ESTIMATE_COLUMNS} FROM fuel_estimates WHERE id = ? AND user_id = ?`,
    id,
  );
  return row ? rowToEstimate(row) : null;
}

// --- entries ----------------------------------------------------------------

export type LogFoodInput = {
  date: string;
  meal: Meal;
  eaten_at: string | null;
  place: string | null;
  estimate_id: string | null;
  origin: FuelOrigin;
  items: EstimateItem[];
};

export type LogFoodResult = { ids: number[]; deduped: boolean };

/**
 * Log every item in one transaction. An estimate logs at most once: a second
 * save of the same estimate (a double tap, a repeated tool call) returns the
 * rows already written instead of writing them again.
 */
export function logFood(userId: number, input: LogFoodInput): LogFoodResult | null {
  const db = openWrite();
  if (!db) return null;
  try {
    const now = new Date().toISOString();
    const existing = db.prepare(
      "SELECT id FROM food_entries WHERE estimate_id = ? AND user_id = ? ORDER BY id",
    );
    const insert = db.prepare(
      `INSERT INTO food_entries
         (user_id, date, eaten_at, meal, name, quantity, unit, kcal, protein_g, carbs_g, fat_g,
          source, source_title, source_url, confidence, place, estimate_id, origin, created_at)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
    );
    const markLogged = db.prepare(
      "UPDATE fuel_estimates SET logged_at = ? WHERE id = ? AND user_id = ?",
    );
    const write = db.transaction((): LogFoodResult => {
      if (input.estimate_id) {
        const prior = existing.all(input.estimate_id, userId) as { id: number }[];
        if (prior.length > 0) return { ids: prior.map((r) => r.id), deduped: true };
      }
      const ids: number[] = [];
      for (const item of input.items) {
        if (!(item.quantity > 0)) continue;
        const totals = itemTotals(item);
        const result = insert.run(
          userId,
          input.date,
          input.eaten_at,
          input.meal,
          item.name,
          item.quantity,
          item.unit,
          totals.kcal,
          totals.protein_g,
          totals.carbs_g,
          totals.fat_g,
          item.source,
          item.source_title,
          item.source_url,
          item.confidence,
          input.place,
          input.estimate_id,
          input.origin,
          now,
        );
        ids.push(Number(result.lastInsertRowid));
      }
      if (input.estimate_id) markLogged.run(now, input.estimate_id, userId);
      return { ids, deduped: false };
    });
    return write();
  } finally {
    db.close();
  }
}

export function getFoodEntries(userId: number, startDate: string, endDate: string): FoodEntry[] {
  return forUser(userId).all<FoodEntry>(
    `SELECT ${ENTRY_COLUMNS} FROM food_entries
       WHERE date >= ? AND date <= ? AND user_id = ?
       ORDER BY date DESC, COALESCE(eaten_at, created_at) DESC, id DESC`,
    startDate,
    endDate,
  );
}

/** Day totals for the days that have anything logged, oldest first. */
export function getDailyFuelTotals(
  userId: number,
  startDate: string,
  endDate: string,
): (Macros & { date: string })[] {
  return forUser(userId).all<Macros & { date: string }>(
    `SELECT date,
            ROUND(SUM(kcal), 1) AS kcal,
            ROUND(SUM(protein_g), 1) AS protein_g,
            ROUND(SUM(carbs_g), 1) AS carbs_g,
            ROUND(SUM(fat_g), 1) AS fat_g
       FROM food_entries
       WHERE date >= ? AND date <= ? AND user_id = ?
       GROUP BY date
       ORDER BY date`,
    startDate,
    endDate,
  );
}

/** Delete one logged food. Returns false when it isn't this person's. */
export function deleteFoodEntry(userId: number, id: number): boolean {
  const db = openWrite();
  if (!db) return false;
  try {
    return db.prepare("DELETE FROM food_entries WHERE id = ? AND user_id = ?").run(id, userId).changes > 0;
  } finally {
    db.close();
  }
}

/**
 * Undo: delete everything logged from one estimate and mark the estimate
 * unlogged again, so it can be logged a second time if the person changes
 * their mind. Returns how many rows went.
 */
export function deleteFoodEntriesForEstimate(userId: number, estimateId: string): number {
  const db = openWrite();
  if (!db) return 0;
  try {
    const run = db.transaction((): number => {
      const removed = db
        .prepare("DELETE FROM food_entries WHERE estimate_id = ? AND user_id = ?")
        .run(estimateId, userId).changes;
      db.prepare("UPDATE fuel_estimates SET logged_at = NULL WHERE id = ? AND user_id = ?").run(
        estimateId,
        userId,
      );
      return removed;
    });
    return run();
  } finally {
    db.close();
  }
}
