import { headers } from "next/headers";
import { notFound } from "next/navigation";
import RecoveryDriversView from "@/components/recovery/RecoveryDriversView";
import { requireAuthOrSignin } from "@/lib/auth";
import {
  getJournalRange,
  getRecoveryRange,
  getSleepRange,
  getStrainRange,
  getUserSettings,
  getWorkoutRowsRange,
} from "@/lib/db";
import {
  computeRecoveryDriversView,
  driversReadStart,
  parseDriverWindow,
} from "@/lib/analytics/recoveryDriversView";
import { isRecoveryDriversPageEnabled } from "@/lib/recovery-drivers-page-flag";
import { parseDate } from "@/lib/whoop/upsert";

export const dynamic = "force-dynamic";

/** Today's calendar date in the user's zone; falls back to UTC on a bad tz. */
function userToday(tz: string | null | undefined, now: Date): string {
  try {
    return parseDate(now.toISOString(), tz || "UTC");
  } catch {
    return parseDate(now.toISOString(), "UTC");
  }
}

export default async function RecoveryDriversPage({
  searchParams,
}: {
  searchParams: Promise<{ window?: string }>;
}) {
  // Gate first: with RECOVERY_DRIVERS_PAGE unset this route does no auth or DB work.
  if (!isRecoveryDriversPageEnabled()) notFound();

  const headerList = await headers();
  const { user } = await requireAuthOrSignin(
    new Request("http://localhost", { headers: headerList }),
  );
  const windowDays = parseDriverWindow((await searchParams).window);
  const today = userToday(getUserSettings(user.id)?.tz, new Date());
  // One day before the window so the first recovery pairs with its prior day.
  const start = driversReadStart(today, windowDays);
  // Five user-scoped reads: four forUser() domain readers (sleep is non-nap,
  // one row per wake day via SLEEP_DEDUP_WHERE) plus the user_id-filtered
  // journal read, which is [] when the optional journal table is absent.
  const result = computeRecoveryDriversView(
    {
      recovery: getRecoveryRange(user.id, start, today),
      sleep: getSleepRange(user.id, start, today),
      cycles: getStrainRange(user.id, start, today),
      workouts: getWorkoutRowsRange(user.id, start, today),
      journal: getJournalRange(user.id, start, today),
    },
    today,
    windowDays,
  );
  return <RecoveryDriversView result={result} />;
}
