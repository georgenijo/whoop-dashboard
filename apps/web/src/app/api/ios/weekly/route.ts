import { requireAuth } from "@/lib/auth";
import {
  getRecoveryRange,
  getSleepRange,
  getStrainRange,
  getWorkoutRowsRange,
} from "@/lib/db";
import {
  MIN_SCORED_DAYS,
  computeWeeklyReview,
  weekWindows,
  type WeeklyReview,
} from "@/lib/analytics/weekly";
import { localToday } from "@/lib/date";
import { isWeeklyReviewEnabled } from "@/lib/weekly-flag";

export const dynamic = "force-dynamic";

/**
 * iOS contract for the Weekly Review (`/weekly`). Same readers, same window
 * and the same `computeWeeklyReview` as the web page; this route only renames
 * fields to snake_case. Display formatting lives on the client, mirroring
 * `WeeklyReviewView.tsx`.
 */
type WeeklyResponse = {
  current: { start: string; end: string };
  previous: { start: string; end: string };
  current_scored_days: number;
  previous_scored_days: number;
  min_scored_days: number;
  comparable: boolean;
  empty: boolean;
  metrics: {
    key: string;
    label: string;
    unit: string;
    decimals: number;
    current: number | null;
    previous: number | null;
    current_n: number;
    previous_n: number;
    delta: number | null;
    direction: string | null;
    tone: string | null;
  }[];
  best_recovery: { date: string; value: number } | null;
  worst_recovery: { date: string; value: number } | null;
  short_nights: number;
  sleep_nights: number;
  consistency: { bedtime_std_min: number; wake_std_min: number; nights: number } | null;
  workouts: { count: number; total_min: number; zone2_min: number | null };
  highlights: string[];
};

function toResponse(r: WeeklyReview): WeeklyResponse {
  return {
    current: r.current,
    previous: r.previous,
    current_scored_days: r.currentScoredDays,
    previous_scored_days: r.previousScoredDays,
    min_scored_days: MIN_SCORED_DAYS,
    comparable: r.comparable,
    empty: r.empty,
    metrics: r.metrics.map((m) => ({
      key: m.key,
      label: m.label,
      unit: m.unit,
      decimals: m.decimals,
      current: m.current,
      previous: m.previous,
      current_n: m.currentN,
      previous_n: m.previousN,
      delta: m.delta,
      direction: m.direction,
      tone: m.tone,
    })),
    best_recovery: r.bestRecovery,
    worst_recovery: r.worstRecovery,
    short_nights: r.shortNights,
    sleep_nights: r.sleepNights,
    consistency: r.consistency
      ? {
          bedtime_std_min: r.consistency.bedtimeStdMin,
          wake_std_min: r.consistency.wakeStdMin,
          nights: r.consistency.nights,
        }
      : null,
    workouts: {
      count: r.workouts.count,
      total_min: r.workouts.totalMin,
      zone2_min: r.workouts.zone2Min,
    },
    highlights: r.highlights,
  };
}

export async function GET(req: Request) {
  // Gate first, like the web page: flag off does no auth or DB work at all.
  if (!isWeeklyReviewEnabled()) {
    return Response.json({ error: "not_found" }, { status: 404 });
  }
  try {
    const { user } = await requireAuth(req);
    const today = localToday();
    const { current, previous } = weekWindows(today);
    const start = previous.start;
    const end = current.end;
    const review = computeWeeklyReview({
      today,
      recovery: getRecoveryRange(user.id, start, end),
      sleep: getSleepRange(user.id, start, end),
      cycles: getStrainRange(user.id, start, end),
      workouts: getWorkoutRowsRange(user.id, start, end),
    });
    return Response.json(toResponse(review));
  } catch (err) {
    if (err instanceof Response) return err;
    throw err;
  }
}
