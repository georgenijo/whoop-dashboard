import "server-only";
import { addDays, todayInTz } from "@/lib/analytics/calendarDate";
import { resolveDistanceUnit, type DistanceUnit } from "@/lib/coach/distance-unit";
import {
  LANDFORM_DAYS,
  averageLabel,
  groundSeries,
  landformEnd,
  landformReadings,
  landformSamples,
  thirtyDayAverage,
  type CopyContext,
  type GroundSeries,
  type Hardest,
  type TodayFacts,
  type WorkoutInput,
} from "@/lib/coach-ds/today-copy";
import type { LandformReadings } from "@/lib/coach-ds/landform-readings";
import type { Sample } from "@/lib/coach-ds/landform-shape";
import { getConnectedDevices } from "@/lib/db/connected-devices";
import { APPLE_SCORE_NOTE } from "@/lib/devices";
import { getOverview, getRecoveryTrend, getStepsRange, getTodayWorkouts, type RecoveryRow } from "@/lib/db";
import { msToHoursNumber } from "@/lib/format";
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
  /**
   * The 30-day ground. `samples` and `readings` are recovery's: samples by day
   * (0 is 29 days ago), and what a pointer reads. `series` is the range:
   * recovery first, then one series for each row that has readings in the
   * window (sleep, strain, HRV, resting heart rate, steps), whatever the main
   * device is.
   */
  landform: { samples: Sample[]; readings: LandformReadings; series: GroundSeries[] };
  /** Today's workouts, newest first; empty when there are none. */
  workouts: WorkoutInput[];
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

  const samples = landformSamples(trend30, today);
  const readings = landformReadings(samples, today);
  // The range: each row's own 30 days, read through the same main-device seam
  // as the row. A series with no readings in the window is left out.
  const series: GroundSeries[] = [
    {
      id: "recovery" as const,
      name: facts.scoreName ?? "Recovery",
      samples,
      readings,
      average: facts.recoveryAverage,
      averageLabel: averageLabel(facts.recoveryAverage),
      endLabel: landformEnd(facts),
    },
    groundSeries({
      id: "sleep",
      name: "Sleep",
      // Time in bed, as the Sleep row and sleep history show it.
      points: overview.sleepTrend.map((s) => ({ date: s.date, value: s.in_bed_ms ? msToHoursNumber(s.in_bed_ms) : null })),
      today,
      unit: "h",
      digits: 1,
    }),
    groundSeries({
      id: "strain",
      name: "Strain",
      // Finished days only, like the Strain row: today's strain is still being earned.
      points: overview.strainTrend.filter((c) => c.date < today).map((c) => ({ date: c.date, value: c.strain })),
      today,
      unit: null,
      digits: 1,
    }),
    groundSeries({
      id: "hrv",
      name: "Heart rate variability",
      points: trend30.map((r) => ({ date: r.date, value: r.hrv })),
      today,
      unit: "ms",
      average: brief.hrv_avg_30d,
    }),
    groundSeries({
      id: "rhr",
      name: "Resting heart rate",
      points: trend30.map((r) => ({ date: r.date, value: r.rhr })),
      today,
      unit: "bpm",
      average: brief.rhr_avg_30d,
    }),
    groundSeries({
      id: "steps",
      name: "Steps",
      points: getStepsRange(userId, addDays(today, -(LANDFORM_DAYS - 1)), today, "apple_health").map((s) => ({
        date: s.date,
        value: s.steps,
      })),
      today,
      unit: null,
      partialToday: true,
    }),
  ].filter((s) => s.samples.length > 0);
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
    landform: { samples, readings, series },
    workouts,
    ...(mainDevice === null ? { needsMainDevice: true } : {}),
  };
}
