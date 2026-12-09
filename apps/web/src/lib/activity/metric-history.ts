import type { LandformFill } from "@/components/coach-ds/Landform";
import type { LandformReadings } from "@/lib/coach-ds/landform-readings";
import { Sigma, type Sample } from "@/lib/coach-ds/landform-shape";
import { recoveryBand, recoveryFill } from "@/lib/coach-ds/today-copy";
import {
  addDaysKey,
  daysBetween,
  duration,
  monthDay,
  round,
  weekRange,
  weekdayLong,
  weekdayMonthDay,
  weekdayShort,
} from "./format";

/**
 * The six things Metric history can show. One template: the average is the
 * figure, the days are the landform, best and lowest days and related vitals
 * are rows. A port of `MetricHistoryBuilder` in
 * apps/ios/Sources/Activity/MetricHistory.swift, with a year window on top of
 * its 30 and 90 days.
 */

export const METRIC_KINDS = ["recovery", "sleep", "strain", "steps", "hrv", "rhr"] as const;
export type MetricKind = (typeof METRIC_KINDS)[number];

export function isMetricKind(value: string): value is MetricKind {
  return (METRIC_KINDS as readonly string[]).includes(value);
}

export const METRIC_TITLES: Record<MetricKind, string> = {
  recovery: "Recovery",
  sleep: "Sleep",
  strain: "Strain",
  steps: "Steps",
  hrv: "Heart rate variability",
  rhr: "Resting heart rate",
};

const TOP_LABEL: Record<MetricKind, string> = {
  recovery: "Best day",
  sleep: "Longest night",
  strain: "Hardest day",
  steps: "Most steps",
  hrv: "Highest day",
  rhr: "Highest day",
};

const BOTTOM_LABEL: Record<MetricKind, string> = {
  recovery: "Lowest day",
  sleep: "Shortest night",
  strain: "Easiest day",
  steps: "Fewest steps",
  hrv: "Lowest day",
  rhr: "Lowest day",
};

/** The windows the lens offers. */
export type MetricWindow = 30 | 90 | 365;

export const WINDOWS: readonly { value: MetricWindow; param: string; label: string }[] = [
  { value: 30, param: "30d", label: "30 days" },
  { value: 90, param: "90d", label: "90 days" },
  { value: 365, param: "1y", label: "Year" },
];

/** `?range=` as the palette and the lens write it: 30d, 90d, 1y (or all). Anything shorter than 30 days reads as 30. */
export function parseWindow(value: string | string[] | undefined): MetricWindow {
  const v = Array.isArray(value) ? value[0] : value;
  if (v === "90d") return 90;
  if (v === "1y" || v === "all" || v === "365d") return 365;
  return 30;
}

/** Gaussian width for a window: 0.8 days for 30, 2 for 90 (the 2026-12-08 decision), a week's worth for a year. */
export function sigmaFor(window: MetricWindow): number {
  return window === 30 ? Sigma.metricMonth : window === 90 ? Sigma.quarter : Sigma.year;
}

/** One daily reading. */
export type MetricPoint = { day: string; value: number };

/** A series with how to write its values. */
export type MetricSeries = {
  points: MetricPoint[];
  unit: string | null;
  decimals: number;
  /** Stored as hours but written "6 h 30 min"-style. */
  isDuration?: boolean;
};

export type MetricRelated = { label: string; series: MetricSeries };

export type MetricRow = {
  id: string;
  figure: string;
  unit: string | null;
  label: string;
  note: string | null;
};

export type MetricHistoryModel = {
  hero: { figure: string; unit: string | null; lead: string; rest: string | null };
  /** Best and lowest days, and the series' own last-week or high-day row. */
  rows: MetricRow[];
  /** Related vitals, then the series' streak and coverage, filled to the length of `rows`. */
  vitals: MetricRow[];
  samples: Sample[];
  readings: LandformReadings;
  days: number;
  average: number;
  averageLabel: string;
  startLabel: string;
  endLabel: string;
  fill: LandformFill;
};

const mean = (points: readonly MetricPoint[]): number | null =>
  points.length === 0 ? null : points.reduce((sum, p) => sum + p.value, 0) / points.length;

const formatNumber = (value: number, decimals: number): string =>
  new Intl.NumberFormat("en-US", {
    minimumFractionDigits: decimals,
    maximumFractionDigits: decimals,
    useGrouping: true,
  }).format(value);

export function daysAgo(day: string, today: string): number {
  return daysBetween(day, today);
}

/**
 * The model for one metric over `window` days ending on `today` (the user's
 * calendar day); null when the window has no reading.
 */
export function buildMetricHistory(input: {
  kind: MetricKind;
  window: MetricWindow;
  series: MetricSeries;
  related: readonly MetricRelated[];
  today: string;
}): MetricHistoryModel | null {
  const { kind, window, series, related, today } = input;
  const days = window;
  const within = (points: readonly MetricPoint[]) =>
    points.filter((p) => {
      const ago = daysAgo(p.day, today);
      return ago >= 0 && ago < days;
    });
  const inWindow = within(series.points);
  const average = mean(inWindow);
  if (average === null) return null;
  const latest = inWindow.reduce((a, b) => (b.day > a.day ? b : a));
  const top = inWindow.reduce((a, b) => (b.value > a.value ? b : a));
  const bottom = inWindow.reduce((a, b) => (b.value < a.value ? b : a));

  const figure = (value: number): { text: string; unit: string | null } => {
    if (series.isDuration) {
      const minutes = round(value * 60);
      return minutes >= 60 ? { text: (minutes / 60).toFixed(1), unit: "h" } : { text: String(minutes), unit: "min" };
    }
    return { text: formatNumber(value, series.decimals), unit: series.unit };
  };
  const words = (value: number): string => {
    if (series.isDuration) return duration(value * 3600);
    const { text, unit } = figure(value);
    // A percentage reads as a bare number in a sentence: "Today's 52 is 3 points below it".
    return unit === "%" ? text : unit ? `${text} ${unit}` : text;
  };
  /** "12 points", "1,200 steps", "35 min". */
  const spell = (value: number): string => {
    if (series.isDuration) {
      const minutes = round(value * 60);
      return minutes >= 60 ? duration(value * 3600) : `${minutes} min`;
    }
    const text = formatNumber(value, series.decimals);
    if (series.unit === "%") return `${text} points`;
    return series.unit ? `${text} ${series.unit}` : text;
  };
  const step = 0.5 * 10 ** -series.decimals;

  // The hero: the average, and how the latest days compare with it.
  const { text: averageText, unit: averageUnit } = figure(average);
  let rest: string | null = null;
  if (window === 30) {
    const diff = latest.value - average;
    const isToday = latest.day === today;
    const subject = isToday ? `Today’s ${words(latest.value)}` : `The latest, ${words(latest.value)},`;
    rest =
      Math.abs(diff) < step
        ? `${subject} is on it.`
        : `${subject} is ${spell(Math.abs(diff))} ${diff < 0 ? "below" : "above"} it.`;
  } else {
    const recent = inWindow.filter((p) => daysAgo(p.day, today) < 30);
    const recentAverage = recent.length >= 5 ? mean(recent) : null;
    if (recentAverage !== null) {
      const diff = recentAverage - average;
      rest =
        Math.abs(diff) < step
          ? "The last 30 days matched it."
          : `The last 30 days ran ${spell(Math.abs(diff))} ${diff < 0 ? "lower" : "higher"}.`;
    }
  }
  if (kind === "recovery") rest = [`${recoveryBand(average)}.`, rest].filter(Boolean).join(" ");

  // Best and lowest days.
  const rows: MetricRow[] = [];
  const topFigure = figure(top.value);
  rows.push({ id: "top", figure: topFigure.text, unit: topFigure.unit, label: TOP_LABEL[kind], note: weekdayMonthDay(top.day) });
  const lowFigure = figure(bottom.value);
  rows.push({
    id: "bottom",
    figure: lowFigure.text,
    unit: lowFigure.unit,
    label: BOTTOM_LABEL[kind],
    note: weekdayMonthDay(bottom.day),
  });
  if (kind === "recovery") {
    const high = inWindow.filter((p) => p.value >= 67).length;
    const low = inWindow.filter((p) => p.value <= 33).length;
    rows.push({
      id: "high",
      figure: String(high),
      unit: null,
      label: "High days, 67 and up",
      note: `${inWindow.length - high - low} moderate, ${low} low`,
    });
  }

  // The last seven days against the window, computed from the series.
  const recentWeek = inWindow.filter((p) => daysAgo(p.day, today) < 7);
  let lastWeek: MetricRow | null = null;
  const weekAverage = recentWeek.length >= 3 ? mean(recentWeek) : null;
  if (weekAverage !== null) {
    const f = figure(weekAverage);
    const diff = weekAverage - average;
    lastWeek = {
      id: "last7",
      figure: f.text,
      unit: f.unit,
      label: "Last 7 days",
      note: Math.abs(diff) < step ? `On the ${days}-day average` : `${spell(Math.abs(diff))} ${diff < 0 ? "below" : "above"} average`,
    };
  }
  // Recovery's third row is its high days; every other kind's is the last week.
  if (kind !== "recovery" && lastWeek) rows.push(lastWeek);

  // Related vitals: the window's average, and today's reading.
  const vitals: MetricRow[] = [];
  for (const item of related) {
    const pts = within(item.series.points);
    const avg = mean(pts);
    if (avg === null) continue;
    const last = pts.reduce((a, b) => (b.day > a.day ? b : a));
    const text = (v: number) => formatNumber(v, item.series.decimals);
    vitals.push({
      id: item.label,
      figure: text(avg),
      unit: item.series.unit,
      label: item.label,
      note: last.day === today ? `Average. Today is ${text(last.value)}.` : `Average. Latest ${text(last.value)}.`,
    });
  }

  // Fill the vitals column to the rows' length with what the series itself says.
  const fillers: MetricRow[] = [];
  if (kind === "recovery" && lastWeek) fillers.push(lastWeek);
  const run = longestStreak(inWindow, kind === "recovery" ? (v) => v >= 67 : (v) => v > average);
  if (run && run.length >= 2) {
    fillers.push({
      id: "streak",
      figure: String(run.length),
      unit: "days",
      label: kind === "recovery" ? "Longest green streak" : "Streak above average",
      note: weekRange(run[0].day, run[run.length - 1].day, true),
    });
  }
  fillers.push({
    id: "logged",
    figure: String(inWindow.length),
    unit: `of ${days}`,
    label: kind === "sleep" ? "Nights recorded" : "Days recorded",
    note: inWindow.length === days ? "Every day has a reading" : "Days with a reading",
  });
  for (const filler of fillers) if (vitals.length < rows.length) vitals.push(filler);

  const samples: Sample[] = inWindow.map((p) => ({ day: days - 1 - daysAgo(p.day, today), value: p.value }));
  const start = addDaysKey(today, -(days - 1));
  const readings: LandformReadings = {
    days,
    readings: samples
      .map((sample) => {
        const f = figure(sample.value);
        return {
          unit: sample.day,
          figure: f.text,
          unitText: f.unit,
          title: weekdayShort(addDaysKey(start, sample.day)) + ", " + monthDay(addDaysKey(start, sample.day)),
        };
      })
      .sort((a, b) => a.unit - b.unit),
  };

  return {
    hero: {
      figure: averageText,
      unit: averageUnit,
      lead: window === 365 ? "Your average over the year." : `Your ${days}-day average.`,
      rest,
    },
    rows,
    vitals,
    samples,
    readings,
    days,
    average,
    averageLabel: `Average ${figure(average).text}`,
    startLabel: monthDay(start),
    endLabel: latest.day === today ? "Today" : weekdayLong(latest.day),
    fill: kind === "recovery" ? recoveryFill(latest.value) : "ground",
  };
}

/** The longest run of consecutive calendar days whose value `meets`, oldest first; null when no day does. */
export function longestStreak(points: readonly MetricPoint[], meets: (value: number) => boolean): MetricPoint[] | null {
  let best: MetricPoint[] = [];
  let current: MetricPoint[] = [];
  for (const point of [...points].sort((a, b) => (a.day < b.day ? -1 : 1))) {
    if (!meets(point.value)) {
      current = [];
      continue;
    }
    const previous = current[current.length - 1];
    if (previous && addDaysKey(previous.day, 1) !== point.day) current = [];
    current.push(point);
    if (current.length > best.length) best = current.slice();
  }
  return best.length > 0 ? best : null;
}
