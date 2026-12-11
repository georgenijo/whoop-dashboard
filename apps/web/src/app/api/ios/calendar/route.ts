import { requireAuth } from "@/lib/auth";
import { getRecoveryScoreDays, getUserSettings } from "@/lib/db";
import { todayInTz } from "@/lib/analytics/calendarDate";

export const dynamic = "force-dynamic";

// Recovery for the iOS day picker: every day with a score from the main
// device, oldest first. Days without one are left out; the client draws them.
export async function GET(req: Request) {
  try {
    const { user } = await requireAuth(req);
    const today = todayInTz(new Date(), getUserSettings(user.id)?.tz ?? "UTC");
    const days = getRecoveryScoreDays(user.id)
      .filter((r) => r.date <= today)
      .map((r) => ({ date: r.date, recovery: r.recovery_score }));
    return Response.json({ today, days });
  } catch (err) {
    if (err instanceof Response) return err;
    throw err;
  }
}
