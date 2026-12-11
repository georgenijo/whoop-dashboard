import "server-only";
import { addDays } from "@/lib/analytics/calendarDate";
import { getHardestDaySince, getStepsRange, getTodayWorkouts } from "@/lib/db";
import type { SleepRow } from "@/lib/db/sleep";
import type { CycleRow } from "@/lib/db/strain";
import type { RecoveryRow } from "@/lib/db/recovery";

/**
 * Extra figures the iOS Today screen shows beside the recovery score. Every
 * field is optional on the wire: a missing value means "not known", never zero.
 */
export type TodayBrief = {
  /** The sleep need Whoop computed for the latest night, in hours. */
  sleep_need_hours: number | null;
  /** Mean HRV and resting heart rate over the last 30 calendar days of readings. */
  hrv_avg_30d: number | null;
  rhr_avg_30d: number | null;
  /** The user's local day before `today`. */
  yesterday: {
    date: string;
    strain: number | null;
    /**
     * The most recent earlier day at least as hard as yesterday. Null when
     * none was; `hardest_on_record` then says whether that is a real record
     * (there is history to compare with) or just a short history.
     */
    hardest_since: string | null;
    hardest_on_record: boolean;
    steps: number | null;
    workouts: Array<{ sport: string | null; distance_m: number | null; duration_sec: number | null }>;
  };
  /** Steps counted on `today` so far; null when none are recorded yet. */
  steps_today: number | null;
};

/** A record is only claimed with this many earlier days to compare against. */
const MIN_HISTORY_DAYS = 14;

/**
 * How `strain` on `date` compares with earlier days: the last day at least as
 * hard, and whether none was with enough history to call it a record. Shared
 * by the dashboard brief (yesterday) and `/api/ios/day` (any past day).
 */
export function hardestDayFor(
  userId: number,
  date: string,
  strain: number | null,
): { hardest_since: string | null; hardest_on_record: boolean } {
  if (strain === null || !(strain > 0)) return { hardest_since: null, hardest_on_record: false };
  const hardest = getHardestDaySince(userId, date, strain);
  return {
    hardest_since: hardest.since,
    hardest_on_record: hardest.since === null && hardest.priorDays >= MIN_HISTORY_DAYS,
  };
}

const mean = (values: number[]): number | null =>
  values.length === 0 ? null : values.reduce((a, b) => a + b, 0) / values.length;

/** Mean of `pick` over readings dated within the 30 calendar days ending `today`. */
export function thirtyDayMean(
  rows: Pick<RecoveryRow, "date" | "hrv" | "rhr">[],
  pick: "hrv" | "rhr",
  today: string,
): number | null {
  const cutoff = addDays(today, -29);
  const values = rows
    .filter((r) => r.date >= cutoff && r.date <= today)
    .map((r) => r[pick])
    .filter((v): v is number => typeof v === "number" && Number.isFinite(v));
  return mean(values);
}

export function sleepNeedHours(latestSleep: Pick<SleepRow, "sleep_need_ms"> | null): number | null {
  const ms = latestSleep?.sleep_need_ms;
  return typeof ms === "number" && Number.isFinite(ms) && ms > 0 ? ms / 3_600_000 : null;
}

export function buildTodayBrief(input: {
  userId: number;
  /** The user's local calendar date (yyyy-MM-dd). */
  today: string;
  recoveryTrend: Pick<RecoveryRow, "date" | "hrv" | "rhr">[];
  latestSleep: SleepRow | null;
  /** Cycle rows, oldest first, as `getStrainTrend` returns them. */
  strainTrend: CycleRow[];
}): TodayBrief {
  const { userId, today } = input;
  const yesterday = addDays(today, -1);

  const cycle = input.strainTrend.find((c) => c.date === yesterday) ?? null;
  const strain = typeof cycle?.strain === "number" && Number.isFinite(cycle.strain) ? cycle.strain : null;
  const { hardest_since: hardestSince, hardest_on_record: hardestOnRecord } = hardestDayFor(userId, yesterday, strain);

  const steps = getStepsRange(userId, yesterday, today, "apple_health");
  const stepsOn = (date: string) => steps.find((s) => s.date === date)?.steps ?? null;

  return {
    sleep_need_hours: sleepNeedHours(input.latestSleep),
    hrv_avg_30d: thirtyDayMean(input.recoveryTrend, "hrv", today),
    rhr_avg_30d: thirtyDayMean(input.recoveryTrend, "rhr", today),
    yesterday: {
      date: yesterday,
      strain,
      hardest_since: hardestSince,
      hardest_on_record: hardestOnRecord,
      steps: stepsOn(yesterday),
      workouts: getTodayWorkouts(userId, yesterday).map((w) => ({
        sport: w.sport,
        distance_m: w.distance_m,
        duration_sec: w.duration_sec,
      })),
    },
    steps_today: stepsOn(today),
  };
}
