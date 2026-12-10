import { requireAuth } from "@/lib/auth";
import { deleteFoodEntriesForEstimate, getFuelEstimate, logFood } from "@/lib/db/fuel";
import { loadFuelDay } from "@/lib/fuel/day";
import {
  fuelClock,
  mealForTime,
  noStore,
  parseFuelDate,
  parseInstant,
  parseLoggedItems,
  parseMeal,
} from "@/lib/fuel/request";

export const dynamic = "force-dynamic";

const ESTIMATE_ID_RE = /^[0-9a-f-]{36}$/;

/**
 * POST /api/fuel/entries: log food. The person pressed Log on the sheet, so
 * this is the confirmation. Body: { date?, meal?, eaten_at?, place?,
 * estimate_id?, items: [{ name, quantity, unit, step, per_unit, source, ... }] }.
 * The same estimate logs once; a repeat returns the rows already written.
 * Returns { ids, deduped, day } with the refreshed day.
 */
export async function POST(req: Request) {
  try {
    const { user } = await requireAuth(req);
    let body: Record<string, unknown>;
    try {
      const parsed = await req.json();
      if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) throw new Error("not an object");
      body = parsed as Record<string, unknown>;
    } catch {
      return noStore({ error: "invalid_json" }, { status: 400 });
    }
    const { tz, today } = fuelClock(user);
    const items = parseLoggedItems(body.items);
    if (typeof items === "string") return noStore({ error: items }, { status: 400 });

    let estimateId: string | null = null;
    if (body.estimate_id != null) {
      if (typeof body.estimate_id !== "string" || !ESTIMATE_ID_RE.test(body.estimate_id)) {
        return noStore({ error: "invalid estimate_id" }, { status: 400 });
      }
      if (!getFuelEstimate(user.id, body.estimate_id)) {
        return noStore({ error: "estimate_not_found" }, { status: 404 });
      }
      estimateId = body.estimate_id;
    }

    const eatenAt = parseInstant(body.eaten_at) ?? new Date().toISOString();
    const date = body.date == null ? today : parseFuelDate(body.date, today);
    if (!date) return noStore({ error: "invalid_date" }, { status: 400 });
    const meal = parseMeal(body.meal) ?? mealForTime(new Date(eatenAt), tz);
    const place =
      typeof body.place === "string" && body.place.trim() ? body.place.trim().slice(0, 80) : null;

    const result = logFood(user.id, {
      date,
      meal,
      eaten_at: eatenAt,
      place,
      estimate_id: estimateId,
      origin: "sheet",
      items,
    });
    if (!result) return noStore({ error: "unavailable" }, { status: 503 });
    return noStore({ ...result, day: loadFuelDay(user.id, date, tz) }, { status: result.deduped ? 200 : 201 });
  } catch (err) {
    if (err instanceof Response) return err;
    throw err;
  }
}

/**
 * DELETE /api/fuel/entries?estimate_id=…: Undo. Removes everything logged
 * from one estimate. Returns { removed, day } for the day it was logged to.
 */
export async function DELETE(req: Request) {
  try {
    const { user } = await requireAuth(req);
    const estimateId = new URL(req.url).searchParams.get("estimate_id");
    if (!estimateId || !ESTIMATE_ID_RE.test(estimateId)) {
      return noStore({ error: "estimate_id is required" }, { status: 400 });
    }
    const estimate = getFuelEstimate(user.id, estimateId);
    if (!estimate) return noStore({ error: "estimate_not_found" }, { status: 404 });
    const removed = deleteFoodEntriesForEstimate(user.id, estimateId);
    const { tz, today } = fuelClock(user);
    return noStore({ removed, day: loadFuelDay(user.id, estimate.date ?? today, tz) });
  } catch (err) {
    if (err instanceof Response) return err;
    throw err;
  }
}
