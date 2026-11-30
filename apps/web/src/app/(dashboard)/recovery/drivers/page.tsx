import { headers } from "next/headers";
import { notFound } from "next/navigation";
import RecoveryDriversView from "@/components/recovery/RecoveryDriversView";
import { requireAuthOrSignin } from "@/lib/auth";
import {
  getJournalRange,
  getStepsRange,
  getUserSettings,
  getWorkoutRowsRange,
} from "@/lib/db";
import {
  getCycleBoundsRange,
  getRecoveryLinksRange,
  getSleepSessionsRange,
} from "@/lib/db/recovery-drivers";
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
  // Gate first: with RECOVERY_DRIVERS_PAGE unset this page does no auth or DB
  // work of its own and 404s. (The proxy's cookie check and the dashboard
  // layout's sign-in check still apply, and the layout schedules its usual
  // route log, as for every dashboard page.)
  if (!isRecoveryDriversPageEnabled()) notFound();

  const headerList = await headers();
  const { user } = await requireAuthOrSignin(
    new Request("http://localhost", { headers: headerList }),
  );
  const windowDays = parseDriverWindow((await searchParams).window);
  const today = userToday(getUserSettings(user.id)?.tz, new Date());
  // Two days before the window, so the first recovery can reach its prior
  // Whoop cycle (keyed by local start day) and its previous calendar day.
  const start = driversReadStart(today, windowDays);
  // User-scoped reads: recovery/sleep/cycles with their Whoop ids (so a
  // recovery pairs with its own sleep session and the cycle before it; cycle
  // boundaries also come from the id-keyed whoop_cycle_steps),
  // workouts, one resolved steps source, and the user_id-filtered journal
  // (which is [] when the optional journal table is absent).
  const result = computeRecoveryDriversView(
    {
      recovery: getRecoveryLinksRange(user.id, start, today),
      sleep: getSleepSessionsRange(user.id, start, today),
      cycles: getCycleBoundsRange(user.id, start, today),
      workouts: getWorkoutRowsRange(user.id, start, today),
      steps: getStepsRange(user.id, start, today),
      journal: getJournalRange(user.id, start, today),
    },
    today,
    windowDays,
  );
  return <RecoveryDriversView result={result} />;
}
