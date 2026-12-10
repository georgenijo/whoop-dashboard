import "server-only";
import {
  type EstimateItem,
  type FuelEstimate,
  type Macros,
  getFuelEstimate,
  getFuelProfile,
  isMeal,
  itemTotals,
  logFood,
  saveFuelEstimate,
} from "@/lib/db/fuel";
import { loadFuelDay } from "@/lib/fuel/day";
import { FuelInferenceError, estimateFood } from "@/lib/fuel/estimate";
import { fuelClock, localTimeLabel, mealForTime, parseFuelDate } from "@/lib/fuel/request";
import { shiftDate } from "@/lib/range";
import type { ToolTurnState } from "./tool-turn-state";

// Coach's Fuel tools. Coach asks before it logs: estimate_food reads the meal
// and keeps the estimate without logging it, Coach shows it and asks, and
// log_food logs it only on a later turn. The server holds that line itself:
// log_food refuses an estimate made in the same turn.

export class FuelToolInputError extends Error {
  constructor(
    message: string,
    readonly details: { code: string; [key: string]: unknown },
  ) {
    super(message);
    this.name = "FuelToolInputError";
  }
}

const ESTIMATE_MAX_AGE_MS = 24 * 3_600_000;
const QUERY_MAX_DAYS = 31;
const ESTIMATE_ID_RE = /^[0-9a-f-]{36}$/;

function record(value: unknown): Record<string, unknown> {
  return value && typeof value === "object" && !Array.isArray(value) ? (value as Record<string, unknown>) : {};
}

function sumMacros(list: Macros[]): Macros {
  const r = (n: number) => Math.round(n * 10) / 10;
  return list.reduce<Macros>(
    (a, m) => ({
      kcal: r(a.kcal + m.kcal),
      protein_g: r(a.protein_g + m.protein_g),
      carbs_g: r(a.carbs_g + m.carbs_g),
      fat_g: r(a.fat_g + m.fat_g),
    }),
    { kcal: 0, protein_g: 0, carbs_g: 0, fat_g: 0 },
  );
}

function presentItems(items: EstimateItem[]) {
  return items.map((item, index) => ({
    index,
    name: item.name,
    quantity: item.quantity,
    unit: item.unit,
    per_unit: item.per_unit,
    total: itemTotals(item),
    source: item.source,
    source_title: item.source_title,
    confidence: item.confidence,
    note: item.note,
  }));
}

function dayEffect(userId: number, date: string, tz: string, items: EstimateItem[]) {
  const day = loadFuelDay(userId, date, tz, false);
  const adding = sumMacros(items.map(itemTotals));
  return {
    target: day.target
      ? { kcal: day.target.kcal, protein_g: day.target.protein_g, carbs_g: day.target.carbs_g, fat_g: day.target.fat_g }
      : null,
    day_before: day.totals,
    day_after: sumMacros([day.totals, adding]),
    fuel_set_up: day.profile != null,
  };
}

export async function handleEstimateFood(
  userId: number,
  turnState: ToolTurnState,
  input: unknown,
  signal?: AbortSignal,
) {
  const args = record(input);
  const description = typeof args.description === "string" ? args.description.trim().slice(0, 600) : "";
  const photos = args.use_photos === true ? turnState.photos ?? [] : [];
  if (!description && photos.length === 0) {
    throw new FuelToolInputError(
      "Nothing to estimate: ask the person to attach a photo of the food or say what they had.",
      { code: "nothing_to_estimate" },
    );
  }
  const { tz, today } = fuelClock({ id: userId });
  const date = args.date ? parseFuelDate(args.date, today) : today;
  if (!date) throw new FuelToolInputError("date must be YYYY-MM-DD within the last year.", { code: "invalid_date" });
  const now = new Date();
  const meal = isMeal(args.meal) ? args.meal : mealForTime(now, tz);

  let result;
  try {
    result = await estimateFood(
      userId,
      {
        photos: photos.map((p) => ({ bytes: p.bytes, mimeType: p.mimeType })),
        note: description || null,
        meal,
        localTime: date === today ? localTimeLabel(now, tz) : date,
      },
      undefined,
      signal,
    );
  } catch (err) {
    if (err instanceof FuelInferenceError) {
      throw new FuelToolInputError(err.message, { code: err.reason });
    }
    throw err;
  }
  const saved = saveFuelEstimate(userId, {
    origin: "coach",
    turn_id: turnState.turnId,
    date,
    meal,
    eaten_at: date === today ? now.toISOString() : null,
    place: result.place,
    note: description || null,
    items: result.items,
  });
  if (!saved) throw new FuelToolInputError("Fuel storage is unavailable.", { code: "unavailable" });
  return {
    estimate_id: saved.id,
    logged: false,
    place: saved.place,
    meal,
    date,
    items: presentItems(saved.items),
    meal_total: sumMacros(saved.items.map(itemTotals)),
    ...dayEffect(userId, date, tz, saved.items),
    next_step:
      "Nothing is logged yet. Show these items and the day's effect, then ask whether to log them. " +
      "Call log_food with this estimate_id only after the person agrees.",
  };
}

function applyChanges(estimate: FuelEstimate, changes: unknown): EstimateItem[] {
  const items = estimate.items.map((item) => ({ ...item }));
  if (!Array.isArray(changes)) return items;
  for (const raw of changes) {
    const change = record(raw);
    const index = change.item;
    const quantity = change.quantity;
    if (typeof index !== "number" || !Number.isInteger(index) || index < 0 || index >= items.length) {
      throw new FuelToolInputError(`No item ${String(index)} in that estimate.`, { code: "invalid_item" });
    }
    if (typeof quantity !== "number" || !Number.isFinite(quantity) || quantity < 0 || quantity > 50) {
      throw new FuelToolInputError("quantity must be 0-50.", { code: "invalid_quantity" });
    }
    items[index].quantity = Math.round(quantity * 100) / 100;
  }
  return items.filter((item) => item.quantity > 0);
}

export function handleLogFood(userId: number, turnState: ToolTurnState, input: unknown) {
  const args = record(input);
  const id = typeof args.estimate_id === "string" ? args.estimate_id.trim() : "";
  if (!ESTIMATE_ID_RE.test(id)) {
    throw new FuelToolInputError("estimate_id must be the id estimate_food returned.", { code: "invalid_estimate_id" });
  }
  const estimate = getFuelEstimate(userId, id);
  if (!estimate) throw new FuelToolInputError("No such estimate.", { code: "estimate_not_found" });
  if (estimate.turn_id === turnState.turnId) {
    throw new FuelToolInputError(
      "Not logged: ask first. Show the person this estimate and log it only after they say yes in their next message.",
      { code: "ask_first", estimate_id: id },
    );
  }
  if (Date.now() - Date.parse(estimate.created_at) > ESTIMATE_MAX_AGE_MS) {
    throw new FuelToolInputError("That estimate is more than a day old; estimate the food again.", {
      code: "estimate_expired",
    });
  }
  const items = applyChanges(estimate, args.changes);
  if (items.length === 0) {
    throw new FuelToolInputError("Every item was taken out; nothing to log.", { code: "nothing_to_log" });
  }
  const { tz, today } = fuelClock({ id: userId });
  const date = estimate.date ?? today;
  const result = logFood(userId, {
    date,
    meal: estimate.meal ?? mealForTime(new Date(), tz),
    eaten_at: estimate.eaten_at,
    place: estimate.place,
    estimate_id: estimate.id,
    origin: "coach",
    items,
  });
  if (!result) throw new FuelToolInputError("Fuel storage is unavailable.", { code: "unavailable" });
  const day = loadFuelDay(userId, date, tz, false);
  return {
    success: true,
    ...(result.deduped ? { deduped: true } : {}),
    logged: presentItems(items),
    meal: estimate.meal,
    date,
    day_totals: day.totals,
    target: day.target
      ? { kcal: day.target.kcal, protein_g: day.target.protein_g, carbs_g: day.target.carbs_g, fat_g: day.target.fat_g }
      : null,
  };
}

export function handleQueryFood(userId: number, startDate: string, endDate: string) {
  const days = Math.round((Date.parse(endDate) - Date.parse(startDate)) / 86_400_000) + 1;
  if (days > QUERY_MAX_DAYS) {
    throw new FuelToolInputError(`Query at most ${QUERY_MAX_DAYS} days of food at a time.`, {
      code: "food_range_too_large",
    });
  }
  const { tz } = fuelClock({ id: userId });
  const profile = getFuelProfile(userId);
  const out = [];
  for (let date = startDate; date <= endDate; date = shiftDate(date, 1)) {
    const day = loadFuelDay(userId, date, tz, false);
    if (day.meals.length === 0 && !profile) continue;
    out.push({
      date,
      target: day.target,
      totals: day.totals,
      meals: day.meals.map((m) => ({
        meal: m.meal,
        place: m.place,
        kcal: m.kcal,
        protein_g: m.protein_g,
        carbs_g: m.carbs_g,
        fat_g: m.fat_g,
        foods: m.entries.map((e) => ({
          name: e.name,
          quantity: e.quantity,
          unit: e.unit,
          kcal: e.kcal,
          protein_g: e.protein_g,
          carbs_g: e.carbs_g,
          fat_g: e.fat_g,
          source: e.source,
          eaten_at: e.eaten_at,
        })),
      })),
    });
  }
  return {
    profile: profile
      ? { goal: profile.goal, training_for: profile.training_for, base_kcal: profile.base_kcal, protein_g: profile.protein_g, fat_g: profile.fat_g }
      : null,
    days: out,
  };
}
