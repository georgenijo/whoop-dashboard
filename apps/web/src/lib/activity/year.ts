import type { ActivityResponse, ActivityWeek } from "@/app/api/ios/activity/contract";
import type { DistanceUnit } from "@/lib/coach/distance-unit";
import type { LandformReadings } from "@/lib/coach-ds/landform-readings";
import type { Sample } from "@/lib/coach-ds/landform-shape";
import {
  addDaysKey,
  count,
  daysBetween,
  distanceText,
  mondayOf,
  round,
  sportKind,
  sportName,
  weekRange,
  weekdayMonthDay,
} from "./format";

/**
 * The Year page as plain values: sessions this year, records with their dates,
 * and weekly sessions as ground with a month ruler. A port of `YearBuilder` in
 * apps/ios/Sources/Activity/YearModel.swift. Year carries no vitals rows: no
 * endpoint has the best recovery, HRV or resting heart rate for the whole year
 * (2026-12-08 decision).
 */

export type YearRow = {
  id: string;
  figure: string;
  unit: string | null;
  label: string;
  note: string | null;
  /** Where the row opens, when it opens something (a run). */
  href?: string;
};

export type MonthMark = {
  /** "J", "F"... */
  letter: string;
  /** Position along the ground in weeks from its first sample (fractional). */
  weekPosition: number;
};

export type YearModel = {
  hero: { figure: string; lead: string; rest: string | null; quiet: string | null };
  /** The year's training records, with their dates. */
  records: YearRow[];
  /** Weeks with training, the longest unbroken run of them, and the best week by recovery. */
  consistency: YearRow[];
  samples: Sample[];
  weeks: number;
  average: number | null;
  averageLabel: string | null;
  months: MonthMark[];
  readings: LandformReadings;
  /** The newest week is still in progress: the ground ramps to it. */
  partialLast: boolean;
};

/** The personal record `GET /api/ios/stats` calls `highest_strain`. */
const MONTH_LETTERS = ["J", "F", "M", "A", "M", "J", "J", "A", "S", "O", "N", "D"];

export function buildYear(input: {
  year: ActivityResponse["year"];
  records: ActivityResponse["records"];
  /** Every week since the one holding January 1, newest first. */
  weeks: ActivityWeek[];
  unit: DistanceUnit;
  today: string;
}): YearModel {
  const { year, records, unit, today } = input;

  // Hero.
  const hours = round(year.duration_sec / 3600);
  let rest = `${hours} ${hours === 1 ? "hour" : "hours"}`;
  if (year.run_distance_m > 0) {
    const distance = distanceText(year.run_distance_m, unit, 1);
    rest += `, and ${distance} ${unit === "mi" ? "miles" : "km"} of running.`;
  } else rest += ".";
  const hero = {
    figure: String(year.sessions),
    lead: `Sessions in ${year.year}.`,
    rest,
    quiet: sportsSentence(year.sports, year.sessions),
  };

  // Records.
  const rows: YearRow[] = [];
  if (records.longest_run) {
    rows.push({
      id: "longest-run",
      figure: distanceText(records.longest_run.distance_m, unit),
      unit,
      label: "Longest run",
      note: weekdayMonthDay(records.longest_run.date),
      href: `/workouts/${encodeURIComponent(records.longest_run.workout_id)}`,
    });
  }
  if (records.biggest_run_week) {
    const week = records.biggest_run_week;
    rows.push({
      id: "biggest-week",
      figure: distanceText(week.distance_m, unit, 1),
      unit,
      label: "Biggest running week",
      note: weekRange(week.start, addDaysKey(week.start, 6), true),
    });
  }
  // Hardest session this year, from the year's own sessions: an all-time
  // record would be a different question on a page about one year.
  let hardest: ActivityWeek["sessions"][number] | null = null;
  for (const week of input.weeks) {
    for (const session of week.sessions) {
      if (session.strain == null || !session.date.startsWith(`${year.year}-`)) continue;
      if (hardest == null || session.strain > (hardest.strain ?? -1)) hardest = session;
    }
  }
  if (hardest && hardest.strain != null) {
    rows.push({
      id: "hardest",
      figure: hardest.strain.toFixed(1),
      unit: null,
      label: "Hardest session, by strain",
      note: `${sportName(hardest.sport)}, ${weekdayMonthDay(hardest.date)}`,
      href: `/workouts/${encodeURIComponent(hardest.id)}`,
    });
  }

  // Ground: sessions per week, oldest first, from the week that holds January 1.
  const firstMonday = mondayOf(`${year.year}-01-01`);
  const inYear = input.weeks.filter((w) => w.start >= firstMonday).sort((a, b) => (a.start < b.start ? -1 : 1));
  const samples = inYear.map((w, i) => ({ day: i, value: w.totals.sessions }));
  // The week in progress would drag the ridge down; average the finished ones.
  const finished = inYear.filter((w) => !w.is_current).map((w) => w.totals.sessions);
  const average = finished.length > 0 ? finished.reduce((a, b) => a + b, 0) / finished.length : null;

  const months: MonthMark[] = [];
  if (inYear.length > 0) {
    const first = inYear[0].start;
    for (let m = 1; m <= 12; m++) {
      const day = `${year.year}-${String(m).padStart(2, "0")}-01`;
      if (day > today) break;
      months.push({ letter: MONTH_LETTERS[m - 1], weekPosition: daysBetween(first, day) / 7 });
    }
  }

  const readings: LandformReadings = {
    days: inYear.length,
    readings: inYear.map((w, i) => ({
      unit: i,
      figure: String(w.totals.sessions),
      unitText: null,
      title: weekRange(w.start, w.end, true),
    })),
  };

  return {
    hero,
    records: rows,
    consistency: consistencyRows(inYear, year.year, firstMonday, today),
    samples,
    weeks: inYear.length,
    average,
    averageLabel: average !== null ? `Average ${round(average)} a week` : null,
    months,
    readings,
    partialLast: inYear[inYear.length - 1]?.is_current ?? false,
  };
}

/**
 * Weeks with training, the longest unbroken run of them, and the best week by
 * average recovery. `weeks` are the year's, oldest first; nothing is counted
 * unless they start with the week holding January 1.
 */
export function consistencyRows(weeks: ActivityWeek[], year: number, firstMonday: string, today: string): YearRow[] {
  if (weeks.length === 0 || weeks[0].start !== firstMonday) return [];
  // The week in progress ends on a Sunday that has not come yet: a range stops at today.
  const range = (a: ActivityWeek, b: ActivityWeek) => weekRange(a.start, b.end > today ? today : b.end, true);
  const rows: YearRow[] = [];

  // Count calendar weeks, not entries, in case the feed skips an empty one.
  const lastStart = weeks[weeks.length - 1].start;
  const total = Math.max(weeks.length, Math.round(daysBetween(firstMonday, lastStart) / 7) + 1);
  const active = weeks.filter((w) => w.totals.sessions > 0).length;
  if (active > 0) {
    rows.push({
      id: "active-weeks",
      figure: String(active),
      unit: `of ${total}`,
      label: "Weeks with training",
      note: Number(today.slice(0, 4)) === year ? "So far this year" : `In ${year}`,
    });
  }

  // The longest unbroken run of weeks with a session.
  let best: ActivityWeek[] = [];
  let start = 0;
  weeks.forEach((week, i) => {
    if (week.totals.sessions === 0) {
      start = i + 1;
      return;
    }
    // A gap in the feed breaks the run too.
    if (i > start && addDaysKey(weeks[i - 1].start, 7) !== week.start) start = i;
    if (i + 1 - start > best.length) best = weeks.slice(start, i + 1);
  });
  if (best.length >= 2) {
    rows.push({ id: "streak", figure: String(best.length), unit: "wk", label: "Longest streak", note: range(best[0], best[best.length - 1]) });
  }

  const withRecovery = weeks.filter((w) => w.recovery_avg != null);
  if (withRecovery.length > 0) {
    const top = withRecovery.reduce((a, b) => ((b.recovery_avg ?? 0) > (a.recovery_avg ?? 0) ? b : a));
    rows.push({
      id: "best-recovery",
      figure: String(round(top.recovery_avg ?? 0)),
      unit: "%",
      label: "Best recovery week",
      note: range(top, top),
    });
  }
  return rows;
}

/** "129 walks, 39 weightlifting sessions, 34 soccer sessions, 22 runs and 37 others." */
export function sportsSentence(sports: ActivityResponse["year"]["sports"], total: number): string | null {
  const top = sports.filter((s) => s.sessions > 0).slice(0, 4);
  if (top.length === 0) return null;
  const parts = top.map((s) => {
    switch (sportKind(s.sport)) {
      case "run":
        return count(s.sessions, "run", "runs");
      case "walk":
        return count(s.sessions, "walk", "walks");
      default:
        return `${s.sessions} ${sportName(s.sport).toLowerCase()} ${s.sessions === 1 ? "session" : "sessions"}`;
    }
  });
  const others = total - top.reduce((sum, s) => sum + s.sessions, 0);
  if (others > 0) return `${parts.join(", ")} and ${others} ${others === 1 ? "other" : "others"}.`;
  if (parts.length === 1) return `${parts[0]}.`;
  return `${parts.slice(0, -1).join(", ")} and ${parts[parts.length - 1]}.`;
}
