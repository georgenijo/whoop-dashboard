import "server-only";
import { resolveDistanceUnit, type DistanceUnit } from "@/lib/coach/distance-unit";
import { dailyReadings, type LandformReadings } from "@/lib/coach-ds/landform-readings";
import type { Sample } from "@/lib/coach-ds/landform-shape";
import type { TodayFacts } from "@/lib/coach-ds/today-copy";
import { getWorkoutPlans, getWorkoutRowsRange, getWorkoutSourceMarkers, type WorkoutPlan } from "@/lib/db";
import { buildActivity, dateInTz } from "@/lib/ios/activity";
import { getScheduledWorkouts } from "@/lib/db/scheduled-workouts";
import { getPlansRecoveryWindow } from "@/lib/plans/recovery";
import { scheduledWorkoutRows, type ScheduledWorkoutRow } from "@/lib/plans/scheduled-rows";
import { shiftDate } from "@/lib/range";
import { loadTodayPage } from "@/lib/today-page";
import { plansHero, type PlanBuildContext, type PlansHero } from "./guidance";

/**
 * Everything the Plans page reads, for one user, as plain values. The
 * guidance accounts for yesterday's strain and last night's sleep (the same
 * facts as Today, from `loadTodayPage`), not only the recovery band, and the
 * week landform is the same recovery window `GET /api/plans` returns. Every
 * read is scoped to `userId`.
 */
export type PlansPageData = {
  /** The user's local date, YYYY-MM-DD: which day of a plan is today. */
  today: string;
  hero: PlansHero;
  /** Latest scored reading in the window, used to color the week plot. */
  score: number | null;
  plans: WorkoutPlan[];
  /** Garmin workouts the Coach scheduled from today on (next 28 days), with delivery state. */
  scheduledWorkouts?: ScheduledWorkoutRow[];
  distanceUnit: DistanceUnit;
  /** What a plan would build on; null when the activity log could not be read. */
  buildContext: PlanBuildContext | null;
  /** Recovery over the last week as a landform; null with fewer than three scored days. */
  week: {
    samples: Sample[];
    days: number;
    readings: LandformReadings;
    average: number;
    startLabel: string;
    endLabel: string;
  } | null;
};

const WEEKDAY = (day: string) =>
  new Date(`${day}T00:00:00Z`).toLocaleDateString("en-US", { timeZone: "UTC", weekday: "short" });

const dayCount = (a: string, b: string) =>
  Math.round((new Date(`${b}T00:00:00Z`).getTime() - new Date(`${a}T00:00:00Z`).getTime()) / 86_400_000);

/** The last weeks of running and the records a plan would build on, from the same selection as `/api/ios/activity`. */
export function loadPlanBuildContext(userId: number, tz: string, now: Date = new Date()): PlanBuildContext | null {
  try {
    const today = dateInTz(now, tz);
    const rows = getWorkoutRowsRange(userId, "0000-01-01", shiftDate(today, 1));
    const healthKitOnlyIds = new Set<string>();
    for (const [id, marker] of getWorkoutSourceMarkers(userId, "0000-01-01", shiftDate(today, 1))) {
      if (marker.source === "healthkit") healthKitOnlyIds.add(id);
    }
    const activity = buildActivity({
      now,
      tz,
      rows,
      weeks: 6,
      before: null,
      sources: {},
      routeIds: new Set(),
      healthKitOnlyIds,
      recovery: [],
      sleep: [],
    });
    return {
      weeks: activity.weeks.map((w) => ({ start: w.start, isCurrent: w.is_current, runDistanceM: w.totals.run_distance_m })),
      runDistanceByWeek: activity.run_distance_by_week.map((w) => ({ start: w.start, distanceM: w.distance_m })),
      records: {
        longestRun: activity.records.longest_run
          ? { date: activity.records.longest_run.date, distanceM: activity.records.longest_run.distance_m }
          : null,
        biggestRunWeek: activity.records.biggest_run_week
          ? { start: activity.records.biggest_run_week.start, distanceM: activity.records.biggest_run_week.distance_m }
          : null,
      },
    };
  } catch {
    return null;
  }
}

function loadScheduledWorkoutRows(userId: number, today: string): ScheduledWorkoutRow[] {
  try {
    return scheduledWorkoutRows(getScheduledWorkouts(userId, today, shiftDate(today, 28)));
  } catch {
    return [];
  }
}

export function loadPlansPage(
  userId: number,
  settings: { tz?: string | null; timezone?: string | null; distance_unit?: unknown },
  now: Date = new Date(),
): PlansPageData {
  const tz = settings.tz ?? settings.timezone ?? "UTC";
  const distanceUnit = resolveDistanceUnit(settings.distance_unit);

  const { today, rows, bannerRow } = getPlansRecoveryWindow(userId, dateInTz(now, tz));
  const score = bannerRow?.recovery_score ?? null;
  const staleDate = bannerRow && bannerRow.date !== today ? bannerRow.date : null;

  // Yesterday's strain and last night's sleep are Today's facts; a failed read leaves the band alone.
  let facts: TodayFacts | null = null;
  try {
    facts = loadTodayPage(userId, tz, settings.distance_unit, now).facts;
  } catch {
    facts = null;
  }

  const scored = rows.filter((r): r is typeof r & { recovery_score: number } => r.recovery_score != null);
  let week: PlansPageData["week"] = null;
  if (scored.length >= 3) {
    const first = scored[0].date;
    const last = scored[scored.length - 1].date;
    const days = dayCount(first, last) + 1;
    const samples = scored.map((r) => ({ day: dayCount(first, r.date), value: r.recovery_score }));
    week = {
      samples,
      days,
      readings: dailyReadings(samples, days, last, "%"),
      average: scored.reduce((sum, r) => sum + r.recovery_score, 0) / scored.length,
      startLabel: WEEKDAY(first),
      endLabel: last === today ? "Today" : WEEKDAY(last),
    };
  }

  return {
    today,
    hero: plansHero(score, facts, staleDate),
    score,
    plans: getWorkoutPlans(userId),
    scheduledWorkouts: loadScheduledWorkoutRows(userId, today),
    distanceUnit,
    buildContext: loadPlanBuildContext(userId, tz, now),
    week,
  };
}
