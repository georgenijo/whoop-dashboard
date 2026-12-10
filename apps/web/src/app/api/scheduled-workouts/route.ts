import { NextResponse } from "next/server";
import { requireAuth } from "@/lib/auth";
import { getUserSettings } from "@/lib/db";
import { localDate, resolveCoachTimeZone } from "@/lib/coach/local-time";
import { listScheduledWorkouts } from "@/lib/garmin/workout-delivery";
import { shiftDate } from "@/lib/range";

export const dynamic = "force-dynamic";

const DATE_RE = /^\d{4}-\d{2}-\d{2}$/;
const MAX_SPAN_DAYS = 366;

/**
 * GET /api/scheduled-workouts?from=YYYY-MM-DD&to=YYYY-MM-DD: the signed-in
 * user's Garmin-scheduled workouts with delivery state. Defaults to today
 * through the next 28 days. Session cookie or bearer token.
 */
export async function GET(req: Request) {
  const auth = await requireAuth(req);
  const userId = auth.user.id;
  const url = new URL(req.url);
  const today = localDate(new Date(), resolveCoachTimeZone(getUserSettings(userId)?.tz));
  const from = url.searchParams.get("from") ?? today;
  const to = url.searchParams.get("to") ?? shiftDate(from, 28);
  if (!DATE_RE.test(from) || !DATE_RE.test(to) || from > to) {
    return NextResponse.json({ error: "invalid_range" }, { status: 400 });
  }
  if ((Date.parse(to) - Date.parse(from)) / 86_400_000 > MAX_SPAN_DAYS) {
    return NextResponse.json({ error: "range_too_large" }, { status: 400 });
  }
  const rows = listScheduledWorkouts(userId, from, to).map((r) => ({
    id: r.id,
    date: r.date,
    name: r.name,
    sport: r.sport,
    plan_id: r.plan_id,
    delivery_state: r.delivery_state,
    sent_to_device: r.sent_at != null,
    sent_at: r.sent_at,
    last_error: r.last_error,
    workout: r.workout,
  }));
  return NextResponse.json({ from, to, rows }, { headers: { "Cache-Control": "no-store" } });
}
