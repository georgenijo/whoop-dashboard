import {
  CHART_DAYS,
  CHRONIC_DAYS,
  buildLoadSummary,
  shiftDay,
  type LoadSummary,
} from "@/lib/analytics/acwr";
import { getStrainRange, getUserSettings } from "@/lib/db";
import { parseDate } from "@/lib/whoop/upsert";

/**
 * Server-side loader for the Training Load page (`/load`) and its iOS twin
 * (`/api/ios/load`): one read of the user's strain window, dated in the
 * user's zone, run through the pure ACWR module. Callers gate on
 * `isTrainingLoadEnabled()` and authenticate first.
 */

/** Today's calendar date in the user's zone; falls back to UTC on a bad tz. */
export function userToday(tz: string | null | undefined, now: Date): string {
  try {
    return parseDate(now.toISOString(), tz || "UTC");
  } catch {
    return parseDate(now.toISOString(), "UTC");
  }
}

export function loadSummaryForUser(userId: number, now: Date = new Date()): LoadSummary {
  const today = userToday(getUserSettings(userId)?.tz, now);
  // The oldest chart day needs a full 28-day chronic window behind it.
  const start = shiftDay(today, -(CHART_DAYS - 1) - (CHRONIC_DAYS - 1));
  const rows = getStrainRange(userId, start, today);
  return buildLoadSummary(
    rows.map((r) => ({ date: r.date, strain: r.strain })),
    today,
  );
}
