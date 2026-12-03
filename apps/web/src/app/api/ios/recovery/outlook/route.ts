import { requireAuth } from "@/lib/auth";
import { getRecoveryRange, getSleepRange, getStrainRange } from "@/lib/db";
import { localToday } from "@/lib/date";
import { shiftDate } from "@/lib/range";
import {
  RECOVERY_OUTLOOK_LOOKBACK_DAYS,
  computeRecoveryOutlook,
  isRecoveryOutlookEnabled,
  type RecoveryOutlook,
} from "@/lib/analytics/recoveryOutlook";

export const dynamic = "force-dynamic";

// Tomorrow's recovery outlook for the iOS Recovery screen. Mirrors the web
// /recovery page: same flag (RECOVERY_OUTLOOK=1), same fixed 90-day lookback
// independent of the range picker, same analytics module. Flag off answers
// `{ enabled: false, outlook: null }` without reading any domain table, so the
// app hides the card exactly as the web page omits it.

type OutlookResponse = {
  enabled: boolean;
  outlook: RecoveryOutlook | null;
};

export async function GET(req: Request) {
  try {
    const { user } = await requireAuth(req);
    if (!isRecoveryOutlookEnabled()) {
      return Response.json({ enabled: false, outlook: null } satisfies OutlookResponse);
    }
    const today = localToday();
    const start = shiftDate(today, -(RECOVERY_OUTLOOK_LOOKBACK_DAYS - 1));
    const outlook = computeRecoveryOutlook({
      today,
      recovery: getRecoveryRange(user.id, start, today),
      sleep: getSleepRange(user.id, start, today),
      // One extra day so the earliest recovery can pair with its prior-day strain.
      cycles: getStrainRange(user.id, shiftDate(start, -1), today),
    });
    return Response.json({ enabled: true, outlook } satisfies OutlookResponse);
  } catch (err) {
    if (err instanceof Response) return err;
    throw err;
  }
}
