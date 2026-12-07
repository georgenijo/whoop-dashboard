import "server-only";
import { getStepsRange, getWorkoutSourceMarkers } from "@/lib/db";
import { getGarminLinkedWorkoutIds } from "@/lib/db/garmin";
import { isGarminEnabled } from "@/lib/garmin-flag";
import { loadDayDetail } from "@/lib/day-detail";
import { buildWorkoutSourceMap, type WorkoutSource } from "@/lib/workout-sources";
import type { DayDetail } from "@/lib/analytics/dayDetail";

export type TodayHomeData = {
  /** The user's current local calendar date, `YYYY-MM-DD`. */
  today: string;
  /** Everything synced for exactly `today`; never an older day. */
  day: DayDetail;
  /** Today's step count from the user's resolved source, or null if none yet. */
  steps: { count: number; source: "whoop" | "apple_health" } | null;
  /** Data-origin badges for today's workouts, keyed by workout id. */
  sources: Record<string, WorkoutSource[]>;
};

/**
 * Gather the Today page's data for `userId` through the existing tenant-scoped
 * readers (no new SQL). Every read is bounded to `[today, today]`, so nothing
 * from an earlier date can leak in: at local midnight `today` rolls over and
 * the page starts empty again.
 */
export function loadTodayHome(userId: number, today: string, tz: string): TodayHomeData {
  const day = loadDayDetail(userId, today, today, tz);
  // Whoop steps are one row per cycle; the latest cycle on `today` is "so far".
  const stepRows = getStepsRange(userId, today, today);
  const lastSteps = stepRows[stepRows.length - 1] ?? null;
  const sources = day.workouts.length
    ? buildWorkoutSourceMap(
        day.workouts.map((w) => w.id),
        getWorkoutSourceMarkers(userId, today, today),
        isGarminEnabled() ? getGarminLinkedWorkoutIds(userId) : new Set<string>(),
      )
    : {};
  return {
    today,
    day,
    steps: lastSteps ? { count: lastSteps.steps, source: lastSteps.source } : null,
    sources,
  };
}
