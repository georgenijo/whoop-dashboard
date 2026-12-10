import { requireAuth } from "@/lib/auth";
import {
  getOverview,
  getPRStats,
  getRecoveryTrend,
  getLatestWhoopDataTimestamp,
  getTodayWorkouts,
  getUserSettings,
} from "@/lib/db";
import { scheduleInsightRegeneration } from "@/lib/insights";
import { buildKPITiles, type KPITile } from "@/lib/ios/kpi";
import { parseRange, localToday } from "@/lib/ios/range";
import { rollingMean } from "@/lib/analytics/trends";
import { todayInTz } from "@/lib/analytics/calendarDate";
import { toTodayWorkout, type TodayWorkout } from "@/lib/ios/today-workouts";
import { buildTodayBrief, type TodayBrief } from "@/lib/ios/today-brief";
import { getDailySource } from "@/lib/db/daily-source";
import { scoreNoteFor } from "@/lib/devices";

export const dynamic = "force-dynamic";

// Mirrors the data shape rendered by `app/(dashboard)/page.tsx`. iOS clients
// hit this endpoint once per dashboard refresh — single round-trip, no
// follow-up queries. Empty DB returns the full envelope with null/empty
// fields rather than 404'ing.

type RecoveryHero = {
  score: number | null;
  hrv_ms: number | null;
  rhr_bpm: number | null;
  updated_at: string | null;
  // "Calculated by Coach from Apple Health." when `score` is Coach's own
  // calculation (Apple Health main device), else null. Additive; absent on
  // servers that predate it.
  score_note: string | null;
};

type AiInsight = {
  text: string | null;
  created_at: string | null;
  is_stale: boolean;
} | null;

type PRPayload = {
  best_hrv: { value: number; date: string } | null;
  lowest_rhr: { value: number; date: string } | null;
  recovery_streak: { count: number; start_date: string; end_date: string } | null;
  sleep_perf_streak: { count: number; start_date: string; end_date: string } | null;
  logging_streak: { count: number; start_date: string; end_date: string } | null;
};

type RecoveryTrendPoint = {
  date: string;
  raw: number | null;
  ma7: number | null;
};

type DashboardResponse = {
  data_date: string | null;
  is_fallback: boolean;
  recovery_hero: RecoveryHero;
  ai_insight: AiInsight;
  insight_refreshing: boolean;
  insight_error: string | null;
  kpi: KPITile[];
  prs: PRPayload;
  recovery_trend: RecoveryTrendPoint[];
  // Workouts on the user's local calendar day. `date` lets the client drop
  // them once its own day rolls over. Absent on servers that predate it.
  today: { date: string; workouts: TodayWorkout[] };
  // Figures the redesigned Today screen shows beside the score: sleep need,
  // 30-day HRV/RHR averages, yesterday's strain and steps. Additive; absent
  // on servers that predate it.
  brief: TodayBrief;
};

export async function GET(req: Request) {
  try {
    const { user } = await requireAuth(req);
    const parsed = parseRange(req);
    if (parsed instanceof Response) return parsed;

    const overview = getOverview(user.id, parsed.days, "apple_health");

    // Recovery trend always uses 30d — the overview page does the same and
    // the iOS hero chart expects a consistent baseline width regardless of
    // the page-level range selector.
    const trend30 = getRecoveryTrend(user.id, 30);
    const trendValues = trend30.map((r) => r.recovery_score);
    const ma7 = rollingMean(trendValues, 7);
    const recovery_trend: RecoveryTrendPoint[] = trend30.map((r, i) => ({
      date: r.date,
      raw: r.recovery_score,
      ma7: ma7[i],
    }));

    // Same lock/backoff/missing-key gate as the web Overview; generation runs
    // in after(), so this response never waits on the model.
    const { status: insightStatus, refreshing } = scheduleInsightRegeneration(
      user.id,
      overview.hasData,
    );
    const ai_insight: AiInsight = insightStatus.insight
      ? {
          text: insightStatus.insight.insight,
          created_at: insightStatus.insight.created_at,
          is_stale: insightStatus.isStale,
        }
      : null;

    const pr = getPRStats(user.id);
    const prs: PRPayload = {
      best_hrv: pr.bestHRV,
      lowest_rhr: pr.lowestRHR,
      recovery_streak: pr.recoveryStreak,
      sleep_perf_streak: pr.sleepPerfStreak,
      logging_streak: pr.loggingStreak,
    };

    const latestRecovery = overview.latestRecovery;
    const recovery_hero: RecoveryHero = {
      score: latestRecovery?.recovery_score ?? null,
      hrv_ms: latestRecovery?.hrv ?? null,
      rhr_bpm: latestRecovery?.rhr ?? null,
      updated_at: overview.hasData ? getLatestWhoopDataTimestamp(user.id) : null,
      score_note: latestRecovery?.recovery_score != null ? scoreNoteFor(getDailySource(user.id)) : null,
    };

    // data_date is the latest row's date; is_fallback fires when the most
    // recent row is older than server-local today.
    const today = localToday();
    const data_date = latestRecovery?.date
      ?? overview.latestCycle?.date
      ?? overview.latestSleep?.date
      ?? null;
    const is_fallback = data_date !== null && data_date !== today;

    // The user's own calendar day (their saved tz), not the server's clock
    // zone, so a workout never lands on the wrong side of midnight.
    const todayDate = todayInTz(new Date(), getUserSettings(user.id)?.tz ?? "UTC");
    const todayWorkouts = getTodayWorkouts(user.id, todayDate).map(toTodayWorkout);

    const brief = buildTodayBrief({
      userId: user.id,
      today: todayDate,
      recoveryTrend: trend30,
      latestSleep: overview.latestSleep,
      strainTrend: overview.strainTrend,
    });

    const body: DashboardResponse = {
      data_date,
      is_fallback,
      recovery_hero,
      ai_insight,
      insight_refreshing: refreshing,
      insight_error: insightStatus.errorClass,
      kpi: buildKPITiles(overview),
      prs,
      recovery_trend,
      today: { date: todayDate, workouts: todayWorkouts },
      brief,
    };
    return Response.json(body);
  } catch (err) {
    if (err instanceof Response) return err;
    throw err;
  }
}
