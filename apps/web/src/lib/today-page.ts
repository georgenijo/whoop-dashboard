import "server-only";
import { addDays, todayInTz } from "@/lib/analytics/calendarDate";
import { resolveDistanceUnit, type DistanceUnit } from "@/lib/coach/distance-unit";
import {
  LANDFORM_DAYS,
  landformReadings,
  landformSamples,
  thirtyDayAverage,
  type CopyContext,
  type Hardest,
  type TodayFacts,
  type WorkoutInput,
} from "@/lib/coach-ds/today-copy";
import type { LandformReadings } from "@/lib/coach-ds/landform-readings";
import { reviewPrompt, todayAnalysis, type TodayAnalysis } from "@/lib/coach-ds/today-analysis";
import type { Sample } from "@/lib/coach-ds/landform-shape";
import { getConnectedDevices } from "@/lib/db/connected-devices";
import { APPLE_SCORE_NOTE } from "@/lib/devices";
import { getOverview, getRecoveryTrend, getTodayWorkouts, type RecoveryRow } from "@/lib/db";
import { msToHoursNumber } from "@/lib/format";
import { getInsightStatus } from "@/lib/insights";
import { buildTodayBrief } from "@/lib/ios/today-brief";
import { toTodayWorkout } from "@/lib/ios/today-workouts";

/**
 * Everything the Today page reads, for one user, as plain values. The same
 * lib functions as `GET /api/ios/dashboard` (the iOS Today's source), composed
 * the same way, so the web and the phone say the same thing about a day. All
 * reads are scoped to `userId`; the user's own calendar day (their saved tz)
 * decides what "today" and "yesterday" are.
 */
export type TodayPageData = {
  today: string;
  tz: string;
  distanceUnit: DistanceUnit;
  facts: TodayFacts;
  context: CopyContext;
  /** The 30-day recovery landform: samples by day (0 is 29 days ago), and what a pointer reads. */
  landform: { samples: Sample[]; readings: LandformReadings };
  /** Today's workouts, newest first; empty when there are none. */
  workouts: WorkoutInput[];
  /**
   * The question "Review with Coach" asks on the tap, and the written
   * analysis the quiet link under it opens (null when none has been written).
   */
  review: { prompt: string; analysis: TodayAnalysis | null };
  /**
   * The user has no main device: the page shows a
   * "Choose your main device" prompt instead of empty recovery content.
   */
  needsMainDevice?: boolean;
};

/** The change from the previous day's reading, only when the previous reading really is yesterday's. */
function changeSinceYesterday(
  latest: RecoveryRow | null,
  previous: RecoveryRow | null,
  pick: "hrv" | "rhr",
): number | null {
  if (!latest || !previous) return null;
  if (previous.date !== addDays(latest.date, -1)) return null;
  const a = latest[pick];
  const b = previous[pick];
  if (typeof a !== "number" || typeof b !== "number") return null;
  return a - b;
}

export function loadTodayPage(userId: number, tz: string, distanceUnit: unknown, now: Date = new Date()): TodayPageData {
  const today = todayInTz(now, tz);
  const unit = resolveDistanceUnit(distanceUnit);

  const mainDevice = getConnectedDevices(userId).main_device;

  const overview = getOverview(userId, LANDFORM_DAYS, "apple_health");
  const trend30 = getRecoveryTrend(userId, LANDFORM_DAYS);
  const brief = buildTodayBrief({
    userId,
    today,
    recoveryTrend: trend30,
    latestSleep: overview.latestSleep,
    strainTrend: overview.strainTrend,
  });

  const latest = overview.latestRecovery;
  const score = latest?.recovery_score ?? null;
  const scoreDate = score !== null ? (latest?.date ?? null) : null;

  let hardest: Hardest = { kind: "unknown" };
  if (brief.yesterday.hardest_on_record) hardest = { kind: "record" };
  else if (brief.yesterday.hardest_since) hardest = { kind: "since", date: brief.yesterday.hardest_since };

  const facts: TodayFacts = {
    today,
    score,
    scoreDate,
    isFallback: score !== null && scoreDate !== today,
    recoveryAverage: thirtyDayAverage(trend30, today),
    sleepHours: msToHoursNumber(overview.latestSleep?.in_bed_ms ?? null),
    sleepNeedHours: brief.sleep_need_hours,
    hrv: latest?.hrv ?? null,
    hrvChange: changeSinceYesterday(latest, overview.previousRecovery, "hrv"),
    hrvAverage: brief.hrv_avg_30d,
    rhr: latest?.rhr ?? null,
    rhrChange: changeSinceYesterday(latest, overview.previousRecovery, "rhr"),
    rhrAverage: brief.rhr_avg_30d,
    strain: brief.yesterday.strain,
    strainDay: brief.yesterday.date,
    hardest,
    stepsToday: brief.steps_today,
    stepsYesterday: brief.yesterday.steps,
    yesterdayWorkouts: brief.yesterday.workouts.map((w) => ({
      sport: w.sport,
      distanceM: w.distance_m,
      durationSec: w.duration_sec,
    })),
    yesterday: brief.yesterday.date,
    ...(mainDevice === "apple_health" ? { vitalsHero: true, scoreNote: APPLE_SCORE_NOTE } : {}),
    // Garmin: its Body Battery at wake stands in for the score when it has one
    // (named as such); without one the hero leads with HRV or resting heart rate.
    ...(mainDevice === "garmin"
      ? {
          vitalsHero: true,
          vitalsNote: "Garmin gave no Body Battery reading this morning.",
          scoreName: "Body Battery",
        }
      : {}),
  };

  // Read only: the analysis is written when new data lands (the sync webhook)
  // and when the app opens Today, so this page never starts a model call.
  const insightStatus = getInsightStatus(userId, overview.hasData);
  const insight = insightStatus.insight;
  const analysis = todayAnalysis(
    insight
      ? {
          text: insight.insight,
          createdAt: insight.created_at,
          isCurrent: !insightStatus.isStale && insight.date === today,
        }
      : null,
    { tz, now },
  );
  const review = {
    prompt: reviewPrompt({ isFallback: facts.isFallback, hasCurrentAnalysis: analysis?.isCurrent === true }),
    analysis,
  };

  const samples = landformSamples(trend30, today);
  const workouts: WorkoutInput[] = getTodayWorkouts(userId, today)
    .map(toTodayWorkout)
    .map((w) => ({
      id: w.id,
      sport: w.sport,
      startTimeIso: w.start_time_iso,
      durationSec: w.duration_sec,
      distanceM: w.distance_m,
      avgHr: w.avg_hr,
      strain: w.strain,
    }));

  return {
    today,
    tz,
    distanceUnit: unit,
    facts,
    context: { distanceUnit: unit, tz },
    landform: { samples, readings: landformReadings(samples, today) },
    workouts,
    review,
    ...(mainDevice === null ? { needsMainDevice: true } : {}),
  };
}
