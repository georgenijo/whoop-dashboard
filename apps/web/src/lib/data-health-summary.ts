import {
  DATA_HEALTH_FETCH_DAYS,
  buildDataHealth,
  shiftIsoDate,
  type DataHealthSummary,
  type DataHealthWindow,
} from "@/lib/analytics/dataHealth";
import { isRecoveryDriversEnabled } from "@/lib/analytics/recoveryDrivers";
import { isSleepPlanEnabled } from "@/lib/analytics/sleepPlan";
import {
  getNaps,
  getRecoveryRange,
  getSleepRangeRaw,
  getStrainRange,
  getSyncLogs,
  getUserSettings,
  getWorkoutRowsRange,
} from "@/lib/db";
import { isTrainingLoadEnabled } from "@/lib/training-load-flag";
import { isWeeklyReviewEnabled } from "@/lib/weekly-flag";
import { parseDate } from "@/lib/whoop/upsert";

/** Valid IANA zone or UTC. */
export function resolveTz(tz: string | null | undefined, now: Date): string {
  if (!tz) return "UTC";
  try {
    parseDate(now.toISOString(), tz);
    return tz;
  } catch {
    return "UTC";
  }
}

/**
 * Data-health summary for one user, shared by the web `/data-health` page and
 * `/api/ios/data-health` so both show the same numbers. Callers gate on
 * `isDataHealthEnabled()` and authenticate first; every read here is scoped to
 * `userId` (`forUser` / `WHERE user_id = ?`). "Today" is the user's own
 * calendar day in their saved timezone.
 */
export function loadDataHealthSummary(
  userId: number,
  window: DataHealthWindow,
  now: Date = new Date(),
): { summary: DataHealthSummary; tz: string } {
  const tz = resolveTz(getUserSettings(userId)?.tz, now);
  const today = parseDate(now.toISOString(), tz);
  const start = shiftIsoDate(today, -(DATA_HEALTH_FETCH_DAYS - 1));

  const summary = buildDataHealth({
    today,
    window,
    recovery: getRecoveryRange(userId, start, today),
    sleeps: getSleepRangeRaw(userId, start, today),
    naps: getNaps(userId, start, today),
    cycles: getStrainRange(userId, start, today),
    workouts: getWorkoutRowsRange(userId, start, today),
    syncLogs: getSyncLogs(userId),
    features: {
      trainingLoad: isTrainingLoadEnabled(),
      sleepPlan: isSleepPlanEnabled(),
      recoveryDrivers: isRecoveryDriversEnabled(),
      weeklyReview: isWeeklyReviewEnabled(),
    },
  });
  return { summary, tz };
}
