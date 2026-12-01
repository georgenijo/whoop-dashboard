// Loads one user's Year in Review: resolves "today" and the current year in
// the user's timezone, validates the requested year, reads the year's scoped
// rows and hands them to the pure `buildYearReview`. Shared by the web page
// (`/year`) and the iOS route (`/api/ios/year`) so both read the same window.

import {
  getRecoveryRange,
  getSleepRange,
  getStrainRange,
  getUserSettings,
  getWorkoutRowsRange,
} from "@/lib/db";
import { parseDate } from "@/lib/whoop/upsert";
import { buildYearReview, parseReviewYear, yearBounds, type YearReview } from "./yearReview";

export function loadYearReview(
  userId: number,
  rawYear: string | string[] | undefined,
  now: Date = new Date(),
): { review: YearReview; currentYear: number } {
  const tz = getUserSettings(userId)?.tz ?? "UTC";
  const today = parseDate(now.toISOString(), tz);
  const currentYear = Number(today.slice(0, 4));
  const year = parseReviewYear(rawYear, currentYear);
  const { start, end } = yearBounds(year, today);

  const review = buildYearReview(year, today, {
    recovery: getRecoveryRange(userId, start, end),
    sleep: getSleepRange(userId, start, end),
    cycles: getStrainRange(userId, start, end),
    workouts: getWorkoutRowsRange(userId, start, end),
  });
  return { review, currentYear };
}
