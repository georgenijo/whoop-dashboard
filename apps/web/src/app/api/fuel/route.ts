import { requireAuth } from "@/lib/auth";
import { loadFuelDay } from "@/lib/fuel/day";
import { fuelClock, noStore, parseFuelDate } from "@/lib/fuel/request";

export const dynamic = "force-dynamic";

/**
 * GET /api/fuel?date=YYYY-MM-DD: one day of Fuel. The profile (null until the
 * first-run questions are answered, with a suggestion to start them from), the
 * day's target, totals, meals, and the last 14 days with anything logged.
 * `summary=1` (Today's row) leaves out the history and the suggestion.
 */
export async function GET(req: Request) {
  try {
    const { user } = await requireAuth(req);
    const { tz, today } = fuelClock(user);
    const params = new URL(req.url).searchParams;
    const raw = params.get("date");
    const date = raw == null ? today : parseFuelDate(raw, today);
    if (!date) return noStore({ error: "invalid_date" }, { status: 400 });
    return noStore(loadFuelDay(user.id, date, tz, params.get("summary") !== "1"));
  } catch (err) {
    if (err instanceof Response) return err;
    throw err;
  }
}
