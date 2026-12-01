import { requireAuth } from "@/lib/auth";
import { getUserSettings } from "@/lib/db";
import { todayInTz, validateDayParam } from "@/lib/analytics/dayDetail";
import { loadDayDetail } from "@/lib/day-detail";
import { isDayDetailEnabled } from "@/lib/day-detail-flag";

export const dynamic = "force-dynamic";

/**
 * GET /api/ios/day?date=YYYY-MM-DD — the Day detail page model
 * (`/day/[date]`) for the iOS app. The body is `DayDetail` from
 * `lib/analytics/dayDetail.ts` unchanged, built by the same loader the web
 * page uses, so both clients show the same numbers.
 *
 * - DAY_DETAIL off → 404 before auth or any DB read, like the web page. The
 *   app treats this 404 as "feature off" and hides its entry point.
 * - `date` omitted → today in the user's tz.
 * - Malformed or future `date` → 400, not 404, so a bad date can never be
 *   mistaken for the feature being off.
 */
export async function GET(req: Request) {
  if (!isDayDetailEnabled()) return new Response("Not Found", { status: 404 });

  try {
    const { user } = await requireAuth(req);
    const tz = getUserSettings(user.id)?.tz ?? "UTC";
    const today = todayInTz(new Date(), tz);
    const raw = new URL(req.url).searchParams.get("date");
    const checked = validateDayParam(raw ?? today, today);
    if (!checked.ok) {
      return Response.json(
        { error: checked.reason === "future" ? "Date is in the future." : "Invalid date. Expected YYYY-MM-DD." },
        { status: 400 },
      );
    }
    return Response.json(loadDayDetail(user.id, checked.date, today, tz));
  } catch (err) {
    if (err instanceof Response) return err;
    throw err;
  }
}
