import { requireAuth } from "@/lib/auth";
import { getUserSettings } from "@/lib/db";
import { todayInTz } from "@/lib/analytics/calendarDate";
import { buildDayResponse, isRealDay } from "@/lib/ios/past-day";

export const dynamic = "force-dynamic";

// One past day's own figures for the iOS Today date navigation. Read-only and
// additive: the dashboard response is untouched. Every read goes through the
// same main-device accessors the dashboard uses, bounded to `date`.
export async function GET(req: Request) {
  try {
    const { user } = await requireAuth(req);
    const date = new URL(req.url).searchParams.get("date");
    if (!isRealDay(date)) {
      return Response.json({ error: "Invalid date. Expected a real day as yyyy-MM-dd" }, { status: 400 });
    }
    // The user's own calendar day (their saved tz), as the dashboard dates today.
    const today = todayInTz(new Date(), getUserSettings(user.id)?.tz ?? "UTC");
    if (date > today) {
      return Response.json({ error: "Invalid date. It is after today" }, { status: 400 });
    }
    return Response.json(buildDayResponse(user.id, date));
  } catch (err) {
    if (err instanceof Response) return err;
    throw err;
  }
}
