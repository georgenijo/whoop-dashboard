import type { ActivityResponse } from "@/app/api/ios/activity/contract";
import { asleepHours } from "@/lib/analytics/weekly";
import {
  getDailyMovementRange,
  getRecoveryRange,
  getSleepRange,
  getWorkoutRowsRange,
  getWorkoutSourceMarkers,
} from "@/lib/db";
import { getGarminLinkedWorkoutIds, getGarminRouteWorkoutIds } from "@/lib/db/garmin";
import { isGarminEnabled } from "@/lib/garmin-flag";
import { RUN_SERIES_WEEKS, buildActivity, dateInTz, newestWeekStart } from "@/lib/ios/activity";
import { shiftDate } from "@/lib/range";
import { buildWorkoutSourceMap } from "@/lib/workout-sources";

/**
 * The reads behind `GET /api/ios/activity`, shared with the web Activity pages
 * so the log says the same thing on the phone and in the browser. Every read is
 * scoped to `userId`; "today" is the user's own calendar day in `tz`.
 *
 * `weeks` is not clamped here (the route clamps it to the API's maximum); the
 * Year page asks for every week since January 1.
 */
export function loadActivity(
  userId: number,
  tz: string,
  options: { weeks: number; before?: string | null; now?: Date },
): ActivityResponse {
  const now = options.now ?? new Date();
  const before = options.before ?? null;
  const today = dateInTz(now, tz);

  // The same session selection as /api/ios/workouts (getWorkoutRowsRange:
  // Whoop rows are SCORED-only at write time, HealthKit and Garmin rows are
  // merged into them). The whole history is one read: records need all of it.
  // Pad the end a day: a row's stored date and its local start can differ.
  const horizon = shiftDate(today, 1);
  const rows = getWorkoutRowsRange(userId, "0000-01-01", horizon);

  // The weeks on this page, padded a day each side (stored vs local dates).
  const newest = newestWeekStart(today, before);
  const pageStart = shiftDate(newest, -7 * (options.weeks - 1) - 1);
  const pageEnd = shiftDate(newest, 7);
  const pageIds = rows.filter((r) => r.date >= pageStart && r.date <= pageEnd).map((r) => r.id);

  const garmin = isGarminEnabled();
  const sources = buildWorkoutSourceMap(
    pageIds,
    getWorkoutSourceMarkers(userId, pageStart, pageEnd),
    garmin ? getGarminLinkedWorkoutIds(userId) : new Set<string>(),
  );
  const routeIds = garmin ? getGarminRouteWorkoutIds(userId, pageIds) : new Set<string>();

  // Row origins over all history: records and the year need them too.
  const healthKitOnlyIds = new Set<string>();
  for (const [id, m] of getWorkoutSourceMarkers(userId, "0000-01-01", horizon)) {
    if (m.source === "healthkit") healthKitOnlyIds.add(id);
  }

  const recovery = getRecoveryRange(userId, pageStart, pageEnd);
  const sleep = getSleepRange(userId, pageStart, pageEnd).map((s) => ({
    date: s.date,
    hours: asleepHours(s),
  }));

  // Steps for the page and the 12-week series behind it.
  const stepsStart = shiftDate(newest, -7 * (RUN_SERIES_WEEKS - 1));
  const steps = getDailyMovementRange(userId, stepsStart < pageStart ? stepsStart : pageStart, pageEnd);

  return buildActivity({
    now,
    tz,
    rows,
    weeks: options.weeks,
    before,
    sources,
    routeIds,
    healthKitOnlyIds,
    recovery,
    sleep,
    steps,
  });
}
