import "server-only";
import { getUserSettings } from "@/lib/db";
import {
  CONFIDENCES,
  FOOD_SOURCES,
  type Confidence,
  type EstimateItem,
  type FoodSource,
  type Meal,
  isMeal,
} from "@/lib/db/fuel";
import { dateInTz } from "@/lib/ios/activity";
import { shiftDate } from "@/lib/range";

// Small request helpers shared by the /api/fuel routes and Coach's tools.

export type FuelViewer = { id: number; timezone?: string | null };

/** The person's tz (saved setting, then the account's, then UTC) and their today. */
export function fuelClock(viewer: FuelViewer, now = new Date()): { tz: string; today: string } {
  const settings = getUserSettings(viewer.id);
  const tz = settings?.tz ?? settings?.timezone ?? viewer.timezone ?? "UTC";
  return { tz, today: dateInTz(now, tz) };
}

const DATE_RE = /^\d{4}-\d{2}-\d{2}$/;

/** A YYYY-MM-DD within a year back and a day ahead of `today`, else null. */
export function parseFuelDate(value: unknown, today: string): string | null {
  if (typeof value !== "string" || !DATE_RE.test(value)) return null;
  if (Number.isNaN(Date.parse(`${value}T00:00:00Z`))) return null;
  if (value < shiftDate(today, -366) || value > shiftDate(today, 1)) return null;
  return value;
}

/** An ISO instant within the last year and not more than a day ahead, else null. */
export function parseInstant(value: unknown, now = new Date()): string | null {
  if (typeof value !== "string" || value.length > 40) return null;
  const t = Date.parse(value);
  if (Number.isNaN(t)) return null;
  if (t < now.getTime() - 366 * 86_400_000 || t > now.getTime() + 86_400_000) return null;
  return new Date(t).toISOString();
}

function localHour(instant: Date, tz: string): number {
  try {
    const parts = new Intl.DateTimeFormat("en-US", { timeZone: tz, hour: "numeric", minute: "numeric", hourCycle: "h23" })
      .formatToParts(instant);
    const h = Number(parts.find((p) => p.type === "hour")?.value ?? 0);
    const m = Number(parts.find((p) => p.type === "minute")?.value ?? 0);
    return h + m / 60;
  } catch {
    return instant.getUTCHours();
  }
}

/** The meal a local time most likely is: the sheet's starting choice. */
export function mealForTime(instant: Date, tz: string): Meal {
  const h = localHour(instant, tz);
  if (h >= 4 && h < 10.5) return "breakfast";
  if (h >= 10.5 && h < 15) return "lunch";
  if (h >= 15 && h < 17) return "snack";
  if (h >= 17 && h < 22) return "dinner";
  return "snack";
}

/** "Wed, Dec 10, 7:42 PM" in the person's tz, for the estimator's context. */
export function localTimeLabel(instant: Date, tz: string): string {
  try {
    return new Intl.DateTimeFormat("en-US", {
      timeZone: tz,
      weekday: "short",
      month: "short",
      day: "numeric",
      hour: "numeric",
      minute: "2-digit",
    }).format(instant);
  } catch {
    return instant.toISOString();
  }
}

export function parseMeal(value: unknown): Meal | null {
  return isMeal(value) ? value : null;
}

const MAX_LOGGED_ITEMS = 20;
const round1 = (n: number) => Math.round(n * 10) / 10;

function text(value: unknown, max: number): string | null {
  if (typeof value !== "string") return null;
  const t = value.trim().replace(/\s+/g, " ");
  return t ? t.slice(0, max) : null;
}

function bounded(value: unknown, lo: number, hi: number): number | null {
  return typeof value === "number" && Number.isFinite(value) && value >= lo && value <= hi ? value : null;
}

function httpsUrl(value: unknown): string | null {
  const raw = text(value, 500);
  if (!raw) return null;
  try {
    const url = new URL(raw);
    return url.protocol === "https:" ? url.toString() : null;
  } catch {
    return null;
  }
}

/**
 * Items a client logs: the estimate's per-unit figures with the person's
 * final quantities. Quantity 0 means the person took the item out. Returns a
 * reason string when the list doesn't hold.
 */
export function parseLoggedItems(value: unknown): EstimateItem[] | string {
  if (!Array.isArray(value) || value.length === 0) return "items must be a non-empty array";
  if (value.length > MAX_LOGGED_ITEMS) return `at most ${MAX_LOGGED_ITEMS} items`;
  const items: EstimateItem[] = [];
  for (const raw of value) {
    if (!raw || typeof raw !== "object") return "each item must be an object";
    const it = raw as Record<string, unknown>;
    const per = (it.per_unit ?? {}) as Record<string, unknown>;
    const name = text(it.name, 80);
    const quantity = bounded(it.quantity, 0, 50);
    const kcal = bounded(per.kcal, 0, 5000);
    const protein = bounded(per.protein_g, 0, 1000);
    const carbs = bounded(per.carbs_g, 0, 1000);
    const fat = bounded(per.fat_g, 0, 1000);
    if (!name) return "item name is required";
    if (quantity == null) return "item quantity must be 0-50";
    if (kcal == null || protein == null || carbs == null || fat == null) {
      return "item per_unit needs kcal, protein_g, carbs_g and fat_g";
    }
    if (quantity === 0) continue;
    const step = it.step === 0.25 || it.step === 0.5 ? it.step : 1;
    items.push({
      name,
      quantity: Math.round(quantity * 100) / 100,
      unit: text(it.unit, 30),
      step,
      per_unit: { kcal: round1(kcal), protein_g: round1(protein), carbs_g: round1(carbs), fat_g: round1(fat) },
      source: (FOOD_SOURCES as readonly unknown[]).includes(it.source) ? (it.source as FoodSource) : "typed",
      source_title: text(it.source_title, 160),
      source_url: httpsUrl(it.source_url),
      confidence: (CONFIDENCES as readonly unknown[]).includes(it.confidence) ? (it.confidence as Confidence) : null,
      note: text(it.note, 200),
    });
  }
  if (items.length === 0) return "every item was removed";
  return items;
}

export function noStore(body: unknown, init: ResponseInit = {}): Response {
  return Response.json(body, { ...init, headers: { ...init.headers, "Cache-Control": "no-store" } });
}
