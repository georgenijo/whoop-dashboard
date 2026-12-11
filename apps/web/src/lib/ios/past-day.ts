import "server-only";
import { addDays } from "@/lib/analytics/calendarDate";
import { rollingMean } from "@/lib/analytics/trends";
import { getRecoveryRange, getSleepRange, getStepsRange, getStrainRange, getTodayWorkouts } from "@/lib/db";
import { getDailySource } from "@/lib/db/daily-source";
import { scoreNoteFor } from "@/lib/devices";
import { msToHoursNumber } from "@/lib/format";
import { hardestDayFor, sleepNeedHours, thirtyDayMean } from "@/lib/ios/today-brief";
import { toTodayWorkout, type TodayWorkout } from "@/lib/ios/today-workouts";

/** `GET /api/ios/day`: one past day's own figures, as Today shows them for that day. */
export type DayResponse = {
  date: string;
  recovery: { score: number | null; hrv_ms: number | null; rhr_bpm: number | null; score_note: string | null } | null;
  previous: { date: string; hrv_ms: number | null; rhr_bpm: number | null; steps: number | null };
  averages: { recovery_30d: number | null; hrv_30d: number | null; rhr_30d: number | null };
  sleep: { hours: number | null; need_hours: number | null } | null;
  strain: { value: number | null; hardest_since: string | null; hardest_on_record: boolean };
  steps: number | null;
  workouts: TodayWorkout[];
  recovery_trend: { date: string; raw: number | null; ma7: number | null }[];
};

/** The iOS rule (`RecoveryHeroView.thirtyDayAverage`): no average from fewer readings. */
const MIN_RECOVERY_READINGS = 7;

/** A real `yyyy-MM-dd` calendar day, not just something shaped like one. */
export function isRealDay(value: string | null): value is string {
  if (!value || !/^\d{4}-\d{2}-\d{2}$/.test(value)) return false;
  return addDays(value, 0) === value;
}

const finite = (v: number | null | undefined): number | null =>
  typeof v === "number" && Number.isFinite(v) ? v : null;

export function buildDayResponse(userId: number, date: string): DayResponse {
  const previousDate = addDays(date, -1);

  // The same main-device accessors the dashboard reads, bounded to the 30
  // calendar days ending `date` so a past day never sees later readings.
  const window = getRecoveryRange(userId, addDays(date, -29), date);
  const reading = window.find((r) => r.date === date) ?? null;
  const before = window.find((r) => r.date === previousDate) ?? null;

  const scores = window.map((r) => finite(r.recovery_score));
  const scored = scores.filter((v): v is number => v !== null);
  const ma7 = rollingMean(scores, 7);

  const sleepRow = getSleepRange(userId, date, date)[0] ?? null;
  const cycle = getStrainRange(userId, date, date)[0] ?? null;
  const strain = finite(cycle?.strain);

  const steps = getStepsRange(userId, previousDate, date, "apple_health");
  const stepsOn = (day: string) => steps.find((s) => s.date === day)?.steps ?? null;

  return {
    date,
    recovery: reading
      ? {
          score: finite(reading.recovery_score),
          hrv_ms: finite(reading.hrv),
          rhr_bpm: finite(reading.rhr),
          score_note: reading.recovery_score != null ? scoreNoteFor(getDailySource(userId)) : null,
        }
      : null,
    previous: {
      date: previousDate,
      hrv_ms: finite(before?.hrv),
      rhr_bpm: finite(before?.rhr),
      steps: stepsOn(previousDate),
    },
    averages: {
      recovery_30d:
        scored.length >= MIN_RECOVERY_READINGS ? scored.reduce((a, b) => a + b, 0) / scored.length : null,
      hrv_30d: thirtyDayMean(window, "hrv", date),
      rhr_30d: thirtyDayMean(window, "rhr", date),
    },
    sleep: sleepRow
      ? { hours: msToHoursNumber(sleepRow.in_bed_ms), need_hours: sleepNeedHours(sleepRow) }
      : null,
    strain: { value: strain, ...hardestDayFor(userId, date, strain) },
    steps: stepsOn(date),
    workouts: getTodayWorkouts(userId, date).map(toTodayWorkout),
    recovery_trend: window.map((r, i) => ({ date: r.date, raw: scores[i], ma7: ma7[i] })),
  };
}
