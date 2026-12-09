import "server-only";
import { todayInTz } from "@/lib/analytics/dayDetail";
import { resolveDistanceUnit, type DistanceUnit } from "@/lib/coach/distance-unit";
import {
  getPersonalRecords,
  getRecoveryRange,
  getSleepRange,
  getStepsTrend,
  getStrainRange,
  getUserSettings,
} from "@/lib/db";
import { loadActivity } from "@/lib/ios/activity-loader";
import { loadWorkoutDetail } from "@/lib/ios/workout-detail";
import type { ActivityResponse } from "@/app/api/ios/activity/contract";
import { addDaysKey, daysBetween, mondayOf, round } from "./format";
import { buildLog, PAGE_WEEKS, parseLens, type LogLens, type LogModel } from "./log";
import {
  buildMetricHistory,
  type MetricHistoryModel,
  type MetricKind,
  type MetricPoint,
  type MetricRelated,
  type MetricSeries,
  type MetricWindow,
} from "./metric-history";
import { buildRunDetail, type RunDetailModel } from "./run-detail";
import { buildYear, type YearModel } from "./year";

/**
 * The reads behind the Activity pages, for one user. The same lib functions as
 * `GET /api/ios/activity`, `/api/ios/workouts/[id]`, `/api/ios/stats` and the
 * recovery, sleep, strain and steps routes, composed the same way, so the web
 * and the phone say the same thing. Every read is scoped to `userId`; the
 * user's own calendar day (their saved tz) decides what "today" is.
 */

export type Viewer = { id: number; timezone?: string | null };

/** The user's tz and distance unit: saved settings, then the account's, then UTC and kilometres. */
export function viewerContext(viewer: Viewer): { tz: string; unit: DistanceUnit } {
  const settings = getUserSettings(viewer.id);
  return {
    tz: settings?.tz ?? settings?.timezone ?? viewer.timezone ?? "UTC",
    unit: resolveDistanceUnit(settings?.distance_unit),
  };
}

export const MAX_PAGE_WEEKS = 104;

export function parseWeeks(value: string | string[] | undefined): number {
  const v = Number(Array.isArray(value) ? value[0] : value);
  if (!Number.isInteger(v) || v < PAGE_WEEKS) return PAGE_WEEKS;
  return Math.min(v, MAX_PAGE_WEEKS);
}

export type ActivityPageData = {
  today: string;
  unit: DistanceUnit;
  lens: LogLens;
  /** How many weeks are loaded. */
  weeks: number;
  /** Whether older weeks exist. */
  more: boolean;
  log: LogModel;
};

export function loadActivityPage(
  viewer: Viewer,
  params: { lens?: string | string[]; weeks?: string | string[] },
): ActivityPageData {
  const { tz, unit } = viewerContext(viewer);
  const lens = parseLens(params.lens);
  const weeks = parseWeeks(params.weeks);
  const activity = loadActivity(viewer.id, tz, { weeks });
  const log = buildLog({
    weeks: activity.weeks,
    runDistanceByWeek: activity.run_distance_by_week,
    records: activity.records,
    today: activity.today,
    lens,
    unit,
  });
  return { today: activity.today, unit, lens, weeks, more: activity.next_before !== null && weeks < MAX_PAGE_WEEKS, log };
}

export type RunPageData = { model: RunDetailModel; id: string; date: string };

/** One workout as the run page: null for an unknown id or another user's workout. */
export function loadRunPage(viewer: Viewer, id: string): RunPageData | null {
  const { tz, unit } = viewerContext(viewer);
  const workout = loadWorkoutDetail({ id: viewer.id, timezone: tz }, id);
  if (!workout) return null;
  // The records and the sport's last 12 weeks come from the same loader as the log.
  const activity = loadActivity(viewer.id, tz, { weeks: 12 });
  const dayStrain = getStrainRange(viewer.id, workout.date, workout.date)[0]?.strain ?? null;
  const model = buildRunDetail(workout, {
    unit,
    records: activity.records,
    today: activity.today,
    weeks: activity.weeks,
    runDistanceByWeek: activity.run_distance_by_week,
    dayStrain,
  });
  return { model, id: workout.id, date: workout.date };
}

// ---------- Metric history ----------

const MS_PER_HOUR = 3_600_000;

function points<T extends { date: string }>(rows: readonly T[], pick: (row: T) => number | null | undefined): MetricPoint[] {
  const out: MetricPoint[] = [];
  for (const row of rows) {
    const value = pick(row);
    if (value != null && Number.isFinite(value)) out.push({ day: row.date, value });
  }
  return out;
}

export type MetricPageData = {
  kind: MetricKind;
  window: MetricWindow;
  today: string;
  /** Null when the window has no reading. */
  model: MetricHistoryModel | null;
};

/** The series a metric lives on, over `window` days ending on `today`, and its related vitals. */
export function loadMetricPage(viewer: Viewer, kind: MetricKind, window: MetricWindow): MetricPageData {
  const { tz } = viewerContext(viewer);
  const today = todayInTz(new Date(), tz);
  const start = addDaysKey(today, -(window - 1));

  let series: MetricSeries;
  let related: MetricRelated[] = [];
  if (kind === "recovery" || kind === "hrv" || kind === "rhr") {
    const rows = getRecoveryRange(viewer.id, start, today);
    const score: MetricSeries = { points: points(rows, (r) => r.recovery_score), unit: "%", decimals: 0 };
    const hrv: MetricSeries = { points: points(rows, (r) => r.hrv), unit: "ms", decimals: 0 };
    const rhr: MetricSeries = { points: points(rows, (r) => r.rhr), unit: "bpm", decimals: 0 };
    const spo2: MetricSeries = { points: points(rows, (r) => r.spo2), unit: "%", decimals: 1 };
    if (kind === "recovery") {
      series = score;
      related = [
        { label: "Heart rate variability", series: hrv },
        { label: "Resting heart rate", series: rhr },
        { label: "Blood oxygen", series: spo2 },
      ];
    } else if (kind === "hrv") {
      series = hrv;
      related = [
        { label: "Recovery", series: score },
        { label: "Resting heart rate", series: rhr },
      ];
    } else {
      series = rhr;
      related = [
        { label: "Recovery", series: score },
        { label: "Heart rate variability", series: hrv },
      ];
    }
  } else if (kind === "sleep") {
    const rows = getSleepRange(viewer.id, start, today);
    // Time in bed, as on Today and in the phone's sleep history.
    series = {
      points: points(rows, (r) => (r.in_bed_ms != null && r.in_bed_ms > 0 ? r.in_bed_ms / MS_PER_HOUR : null)),
      unit: "h",
      decimals: 1,
      isDuration: true,
    };
    related = [{ label: "Sleep performance", series: { points: points(rows, (r) => r.performance), unit: "%", decimals: 0 } }];
  } else if (kind === "strain") {
    const rows = getStrainRange(viewer.id, start, today);
    series = { points: points(rows, (r) => r.strain), unit: null, decimals: 1 };
    related = [{ label: "Average heart rate", series: { points: points(rows, (r) => r.avg_hr), unit: "bpm", decimals: 0 } }];
  } else {
    const rows = getStepsTrend(viewer.id, start, today, "apple_health");
    series = { points: points(rows, (r) => r.steps), unit: null, decimals: 0 };
  }
  return { kind, window, today, model: buildMetricHistory({ kind, window, series, related, today }) };
}

// ---------- Year ----------

export type YearPageData = { today: string; unit: DistanceUnit; model: YearModel };

export function loadYearPage(viewer: Viewer): YearPageData {
  const { tz, unit } = viewerContext(viewer);
  const today = todayInTz(new Date(), tz);
  // Every week since the one holding January 1 (the current week is the first
  // of them), so the ground and the consistency rows count the whole year.
  const first = mondayOf(`${today.slice(0, 4)}-01-01`);
  const weeks = Math.max(1, round(daysBetween(first, mondayOf(today)) / 7) + 1);
  const activity: ActivityResponse = loadActivity(viewer.id, tz, { weeks });
  const records = getPersonalRecords(viewer.id);
  const model = buildYear({
    year: activity.year,
    records: activity.records,
    weeks: activity.weeks,
    strainRecord: records.highestStrain,
    unit,
    today: activity.today,
  });
  return { today: activity.today, unit, model };
}
