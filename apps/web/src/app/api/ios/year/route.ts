import { requireAuth } from "@/lib/auth";
import {
  MIN_MONTH_DAYS,
  MIN_REVIEW_YEAR,
  type DatedValue,
  type MonthStat,
} from "@/lib/analytics/yearReview";
import { loadYearReview } from "@/lib/analytics/yearReviewData";
import { yearReviewEnabled } from "@/lib/year-review-flag";

export const dynamic = "force-dynamic";

type DatedOut = { value: number; date: string } | null;

type MonthOut = {
  month: number;
  label: string;
  scored_days: number;
  recovery: number | null;
  hrv: number | null;
  rhr: number | null;
  sleep_hours: number | null;
  consistency: number | null;
  consistency_nights: number;
  partial: boolean;
};

type IosYearReviewResponse = {
  year: number;
  current_year: number;
  min_year: number;
  min_month_days: number;
  start: string;
  end: string;
  is_current_year: boolean;
  days_in_year: number;
  days_elapsed: number;
  has_data: boolean;
  days_scored: number;
  averages: {
    recovery: number | null;
    hrv: number | null;
    rhr: number | null;
    sleep_hours: number | null;
    strain: number | null;
  };
  months: MonthOut[];
  best_month: MonthOut | null;
  worst_month: MonthOut | null;
  green_streak: { days: number; start: string; end: string } | null;
  green_days: number;
  highest_strain_day: DatedOut;
  workouts: {
    count: number;
    minutes: number;
    zone_minutes: number[];
    top_sports: { sport: string; count: number; minutes: number }[];
  };
  consistency_trend: {
    from: { label: string; value: number };
    to: { label: string; value: number };
    delta: number;
  } | null;
  personal_bests: {
    highest_hrv: DatedOut;
    lowest_rhr: DatedOut;
    longest_sleep_hours: DatedOut;
  };
  highlights: string[];
};

function month(m: MonthStat): MonthOut {
  return {
    month: m.month,
    label: m.label,
    scored_days: m.scoredDays,
    recovery: m.recovery,
    hrv: m.hrv,
    rhr: m.rhr,
    sleep_hours: m.sleepHours,
    consistency: m.consistency,
    consistency_nights: m.consistencyNights,
    partial: m.partial,
  };
}

const dated = (v: DatedValue | null): DatedOut => (v ? { value: v.value, date: v.date } : null);

/**
 * GET /api/ios/year?y=YYYY — the web `/year` page's Year in Review for the
 * bearer user. `y` follows the web page's rules: anything outside
 * MIN_REVIEW_YEAR..current year (in the user's timezone) falls back to the
 * current year. With the flag off this is a 404 before auth or any DB read,
 * exactly like the page; the iOS client hides its entry point on that 404.
 */
export async function GET(req: Request) {
  if (!yearReviewEnabled()) {
    return Response.json({ error: "Not found" }, { status: 404 });
  }
  try {
    const { user } = await requireAuth(req);
    const y = new URL(req.url).searchParams.get("y") ?? undefined;
    const { review: r, currentYear } = loadYearReview(user.id, y);

    const body: IosYearReviewResponse = {
      year: r.year,
      current_year: currentYear,
      min_year: MIN_REVIEW_YEAR,
      min_month_days: MIN_MONTH_DAYS,
      start: r.start,
      end: r.end,
      is_current_year: r.isCurrentYear,
      days_in_year: r.daysInYear,
      days_elapsed: r.daysElapsed,
      has_data: r.hasData,
      days_scored: r.daysScored,
      averages: {
        recovery: r.averages.recovery,
        hrv: r.averages.hrv,
        rhr: r.averages.rhr,
        sleep_hours: r.averages.sleepHours,
        strain: r.averages.strain,
      },
      months: r.months.map(month),
      best_month: r.bestMonth ? month(r.bestMonth) : null,
      worst_month: r.worstMonth ? month(r.worstMonth) : null,
      green_streak: r.greenStreak,
      green_days: r.greenDays,
      highest_strain_day: dated(r.highestStrainDay),
      workouts: {
        count: r.workouts.count,
        minutes: r.workouts.minutes,
        zone_minutes: r.workouts.zoneMinutes,
        top_sports: r.workouts.topSports,
      },
      consistency_trend: r.consistencyTrend,
      personal_bests: {
        highest_hrv: dated(r.personalBests.highestHrv),
        lowest_rhr: dated(r.personalBests.lowestRhr),
        longest_sleep_hours: dated(r.personalBests.longestSleepHours),
      },
      highlights: r.highlights,
    };
    return Response.json(body);
  } catch (err) {
    if (err instanceof Response) return err;
    throw err;
  }
}
