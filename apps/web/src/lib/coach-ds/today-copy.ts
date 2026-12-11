import { addDays } from "@/lib/analytics/calendarDate";
import type { DistanceUnit } from "@/lib/coach/distance-unit";
import { dailyReadings, type LandformReadings } from "./landform-readings";
import { MINIMUM_SAMPLES, type Sample } from "./landform-shape";

/**
 * Where the figures and sentences on Today come from: a port of `TodayCopy` in
 * apps/ios/Sources/Dashboard/TodayCopy.swift. Pure: it takes plain values and
 * returns strings, so every state of the page is testable. The rule for every
 * sentence is that it is true of the data it was built from: a missing value
 * is said to be missing, never shown as zero.
 *
 * Days are `YYYY-MM-DD` keys in the user's timezone.
 */

export type TodayWorkoutFact = {
  sport: string | null;
  distanceM: number | null;
  durationSec: number | null;
};

export type Hardest =
  | { kind: "unknown" }
  /** The last earlier day at least as hard. */
  | { kind: "since"; date: string }
  /** Harder than every earlier day, with enough history to say so. */
  | { kind: "record" };

export type TodayFacts = {
  /** The user's current local day. */
  today: string;
  /** The recovery reading on show: today's, or the latest day's when today's hasn't arrived. */
  score: number | null;
  /** The day that reading belongs to. */
  scoreDate: string | null;
  /** True when `score` is not today's. */
  isFallback: boolean;
  /** Mean recovery over the last 30 days; null with fewer than 7 readings. */
  recoveryAverage: number | null;

  sleepHours: number | null;
  sleepNeedHours: number | null;

  hrv: number | null;
  /** Change since yesterday, null unless the comparison really is with yesterday. */
  hrvChange: number | null;
  hrvAverage: number | null;

  rhr: number | null;
  rhrChange: number | null;
  rhrAverage: number | null;

  strain: number | null;
  /** The day `strain` belongs to (yesterday). */
  strainDay: string | null;
  hardest: Hardest;

  stepsToday: number | null;
  stepsYesterday: number | null;

  /** Yesterday's workouts; null when unknown. */
  yesterdayWorkouts: TodayWorkoutFact[] | null;
  yesterday: string | null;

  /**
   * The main device is Apple Health: until Coach can
   * calculate a recovery score (it needs a few days of baseline) the hero
   * leads with HRV or resting heart rate instead of an empty dash.
   */
  vitalsHero?: boolean;
  /**
   * The sentence after the vital when there is no score. Defaults to Apple
   * Health's; Garmin's names Body Battery.
   */
  vitalsNote?: string;
  /**
   * What the score is when the main device's own number stands in for
   * recovery ("Body Battery" for Garmin). The hero then names it, shows it
   * with no percent sign and never calls it a recovery band.
   */
  scoreName?: string;
  /**
   * Shown under a recovery score Coach calculated itself (Apple Health main
   * device), so nobody mistakes it for a Whoop score.
   */
  scoreNote?: string;
};

export type CopyContext = { distanceUnit: DistanceUnit; tz: string };

export const DEFAULT_CONTEXT: CopyContext = { distanceUnit: "km", tz: "UTC" };

/** A figure in a `MarginRow`'s column. */
export type RowFigure = { value: string; unit?: string };

export type TodayRow = {
  id: string;
  figure: RowFigure;
  label: string;
  note: string | null;
};

export type Hero = {
  /** "52", or "—" when there is no reading. */
  figure: string;
  /** The first clause, set semibold: the state. */
  lead: string;
  /** What follows on the same paragraph (what drove it), if anything. */
  rest: string | null;
  /** The quiet second line, set in ink2. */
  quiet: string | null;
  /** Whether a reading is on show (the "%" sign and landform need one). */
  hasReading: boolean;
  /** The unit after the figure; "%" when omitted, "ms" or "bpm" for a vital. */
  unit?: string;
  /** The figure is a vital (HRV or resting heart rate), not a recovery score. */
  isVitals?: boolean;
  /** Where the score came from, when it is not Whoop's ("Calculated by Coach from Apple Health."). */
  note?: string;
};

const dateOf = (day: string) => {
  const [y, m, d] = day.split("-").map(Number);
  return new Date(Date.UTC(y, m - 1, d));
};

const weekday = (day: string) => dateOf(day).toLocaleDateString("en-US", { timeZone: "UTC", weekday: "long" });
const monthDay = (day: string) =>
  dateOf(day).toLocaleDateString("en-US", { timeZone: "UTC", month: "short", day: "numeric" });
const monthDayYear = (day: string) =>
  dateOf(day).toLocaleDateString("en-US", { timeZone: "UTC", month: "short", day: "numeric", year: "numeric" });

/** Whole days from `a` to `b` (both `YYYY-MM-DD`). */
export const daysBetween = (a: string, b: string) => Math.round((dateOf(b).getTime() - dateOf(a).getTime()) / 86_400_000);

const number = (value: number, min = 0, max = min) =>
  new Intl.NumberFormat("en-US", { minimumFractionDigits: min, maximumFractionDigits: max }).format(value);

/** Rounds half away from zero, as Swift's `.rounded()` does (JS rounds half up). */
const round = (value: number) => Math.sign(value) * Math.round(Math.abs(value));

/** "Low" below 34, "Moderate" to 66, "High" from 67. */
export function recoveryBand(score: number): "Low" | "Moderate" | "High" {
  return score < 34 ? "Low" : score < 67 ? "Moderate" : "High";
}

/** Which state fill a recovery score takes. */
export function recoveryFill(score: number | null): "high" | "moderate" | "low" | "ground" {
  if (score === null) return "ground";
  return score < 34 ? "low" : score < 67 ? "moderate" : "high";
}

/** "Wednesday, December 9": the user's own day, as the line under the page title. */
export function dateLine(day: string): string {
  return dateOf(day).toLocaleDateString("en-US", { timeZone: "UTC", weekday: "long", month: "long", day: "numeric" });
}

// MARK: Hero

/** No recovery score yet but HRV or resting heart rate exist (Apple Health as the main device). */
export function vitalsHero(facts: TodayFacts): Hero | null {
  const note = facts.vitalsNote ?? "Coach’s recovery score appears after a few days of Apple Watch data.";
  const hrv = facts.hrv !== null ? number(round(facts.hrv)) : null;
  const rhr = facts.rhr !== null ? number(round(facts.rhr)) : null;
  if (hrv !== null) {
    return {
      figure: hrv,
      lead: `HRV ${hrv} ms.`,
      rest: rhr !== null ? `Resting heart rate ${rhr} bpm. ${note}` : note,
      quiet: null,
      hasReading: true,
      unit: "ms",
      isVitals: true,
    };
  }
  if (rhr !== null) {
    return {
      figure: rhr,
      lead: `Resting heart rate ${rhr} bpm.`,
      rest: note,
      quiet: null,
      hasReading: true,
      unit: "bpm",
      isVitals: true,
    };
  }
  return null;
}

export function hero(facts: TodayFacts, context: CopyContext = DEFAULT_CONTEXT): Hero {
  if (facts.score === null) {
    if (facts.vitalsHero) {
      const vitals = vitalsHero(facts);
      if (vitals) return vitals;
    }
    return {
      figure: "—",
      lead: "No reading yet.",
      rest: "Recovery appears once Whoop has scored a night of sleep.",
      quiet: null,
      hasReading: false,
    };
  }
  const band = recoveryBand(facts.score);
  const figure = number(round(facts.score));
  const quiet = comparison(facts.score, facts.recoveryAverage);
  if (facts.scoreName) {
    // The device's own score (Garmin's Body Battery at wake), named as such.
    if (facts.isFallback) {
      const whose = facts.scoreDate ? `${weekday(facts.scoreDate)}’s` : "the latest day’s";
      return {
        figure,
        lead: "Today’s reading hasn’t arrived.",
        rest: `This is ${whose} ${facts.scoreName}.`,
        quiet,
        hasReading: true,
        unit: "",
      };
    }
    return {
      figure,
      lead: `${facts.scoreName} ${figure} at wake.`,
      rest: drivers(facts, context),
      quiet,
      hasReading: true,
      unit: "",
    };
  }
  const note = facts.scoreNote ? { note: facts.scoreNote } : {};
  if (facts.isFallback) {
    const whose = facts.scoreDate ? `${weekday(facts.scoreDate)}’s` : "the latest day’s";
    return {
      figure,
      lead: "Today’s reading hasn’t arrived.",
      rest: `This is ${whose}: ${band.toLowerCase()} recovery.`,
      quiet,
      hasReading: true,
      ...note,
    };
  }
  return { figure, lead: `${band} recovery.`, rest: drivers(facts, context), quiet, hasReading: true, ...note };
}

/** "9 below your 30-day average." Null without a baseline to compare with. */
export function comparison(score: number, average: number | null): string | null {
  if (average === null) return null;
  const diff = round(score) - round(average);
  if (diff === 0) return "In line with your 30-day average.";
  return `${number(Math.abs(diff))} ${diff > 0 ? "above" : "below"} your 30-day average.`;
}

/** What drove the reading: yesterday's workouts, then the night's sleep. Null when neither is known. */
export function drivers(facts: TodayFacts, context: CopyContext = DEFAULT_CONTEXT): string | null {
  const day = facts.yesterday ? weekday(facts.yesterday) : "yesterday";
  let workouts: string | null = null;
  if (facts.yesterdayWorkouts) {
    workouts =
      facts.yesterdayWorkouts.length === 0
        ? `No workouts on ${day}`
        : `${workoutPhrase(facts.yesterdayWorkouts, context)} on ${day}`;
  }
  const sleep = facts.sleepHours !== null ? `${hoursText(facts.sleepHours)} of sleep` : null;
  if (workouts && sleep) return `${workouts}, then ${sleep}.`;
  if (workouts) return `${workouts}.`;
  if (sleep) return `${sleep[0].toUpperCase()}${sleep.slice(1)}.`;
  return null;
}

/** "Football" for a raw "football", "Weightlifting" for "weightlifting_msk": the sport as a word. */
export function sportName(raw: string | null): string {
  if (!raw) return "Workout";
  return raw
    .replaceAll("_", " ")
    .split(" ")
    .map((w) => (w ? w[0].toUpperCase() + w.slice(1).toLowerCase() : w))
    .join(" ");
}

/** "Soccer and a 4.25-mile run": sessions by sport, in the order they happened. */
export function workoutPhrase(sessions: readonly TodayWorkoutFact[], context: CopyContext = DEFAULT_CONTEXT): string {
  const order: string[] = [];
  const grouped = new Map<string, TodayWorkoutFact[]>();
  for (const s of sessions) {
    const key = sportName(s.sport);
    if (!grouped.has(key)) {
      order.push(key);
      grouped.set(key, []);
    }
    grouped.get(key)?.push(s);
  }
  const phrases = order.map((sport) => {
    const group = grouped.get(sport) ?? [];
    const meters = group.reduce((sum, w) => sum + (w.distanceM ?? 0), 0);
    const lower = sport.toLowerCase();
    if (meters > 0) {
      const distance = distanceText(meters, context);
      const noun = lower.includes("run")
        ? "run"
        : lower.includes("walk")
          ? "walk"
          : lower.includes("cycl") || lower.includes("bik")
            ? "ride"
            : null;
      if (group.length === 1) return noun ? `a ${distance.adjective} ${noun}` : `${sport} for ${distance.phrase}`;
      const plural = noun ? `${noun}s` : `${lower} sessions`;
      return `${group.length} ${plural}, ${distance.phrase}`;
    }
    return group.length === 1 ? sport : `${group.length} ${lower} sessions`;
  });
  let joined: string;
  if (phrases.length === 0) joined = "";
  else if (phrases.length === 1) joined = phrases[0];
  else joined = `${phrases.slice(0, -1).join(", ")} and ${phrases[phrases.length - 1]}`;
  return joined.slice(0, 1).toUpperCase() + joined.slice(1);
}

/** 4.25 miles, as a phrase ("4.25 miles") and an adjective ("4.25-mile"). */
export function distanceText(
  meters: number,
  context: CopyContext = DEFAULT_CONTEXT,
): { value: number; phrase: string; adjective: string } {
  const miles = context.distanceUnit === "mi";
  const value = miles ? meters / 1609.344 : meters / 1000;
  const text = number(value, 0, 2);
  const noun = miles ? "mile" : "km";
  const plural = miles ? (text === "1" ? "mile" : "miles") : "km";
  return { value, phrase: `${text} ${plural}`, adjective: `${text}-${noun}` };
}

/** "6.1 hours": one decimal at most, "1 hour" for exactly one. */
export function hoursText(hours: number): string {
  const text = number(hours, 0, 1);
  return text === "1" ? "1 hour" : `${text} hours`;
}

/** "1h 05m", "45m", "2h". */
export function hoursMinutes(seconds: number): string {
  const total = Math.round(seconds / 60);
  const h = Math.floor(total / 60);
  const m = total % 60;
  if (h === 0) return `${m}m`;
  if (m === 0) return `${h}h`;
  return `${h}h ${String(m).padStart(2, "0")}m`;
}

// MARK: Overnight rows

export function sleepRow(facts: TodayFacts): TodayRow {
  if (facts.sleepHours === null) {
    return { id: "sleep", figure: { value: "—" }, label: "Sleep", note: "Not recorded yet" };
  }
  const note =
    facts.sleepNeedHours !== null ? `Against a need of ${number(facts.sleepNeedHours, 1)} h` : "Last night";
  return { id: "sleep", figure: { value: number(facts.sleepHours, 1), unit: "h" }, label: "Sleep", note };
}

export function hrvRow(facts: TodayFacts): TodayRow {
  return vitalRow("hrv", "Heart rate variability", "ms", facts.hrv, facts.hrvChange, facts.hrvAverage);
}

export function rhrRow(facts: TodayFacts): TodayRow {
  return vitalRow("rhr", "Resting heart rate", "bpm", facts.rhr, facts.rhrChange, facts.rhrAverage);
}

function vitalRow(
  id: string,
  label: string,
  unit: string,
  value: number | null,
  change: number | null,
  average: number | null,
): TodayRow {
  if (value === null) return { id, figure: { value: "—" }, label, note: "No reading yet" };
  const sentences: string[] = [];
  if (change !== null) {
    const amount = Math.abs(round(change));
    if (change === 0) sentences.push("Same as yesterday.");
    else if (amount === 0) sentences.push("Barely changed.");
    else sentences.push(`${change > 0 ? "Up" : "Down"} ${number(amount)}.`);
  }
  if (average !== null) sentences.push(`Your average is ${number(round(average))}.`);
  return { id, figure: { value: number(round(value)), unit }, label, note: sentences.length ? sentences.join(" ") : null };
}

// MARK: Day rows

/** The strain of the day before, with a "Hardest day since …" note when that is true. */
export function strainRow(facts: TodayFacts): TodayRow {
  const label = facts.strainDay ? `Strain on ${weekday(facts.strainDay)}` : "Yesterday’s strain";
  if (facts.strain === null) return { id: "strain", figure: { value: "—" }, label, note: "Not recorded" };
  return { id: "strain", figure: { value: number(facts.strain, 1) }, label, note: hardestNote(facts) };
}

/** Only a day that stands out earns a note: yesterday's strain must have been unmatched for at least two weeks. */
export function hardestNote(facts: TodayFacts): string | null {
  const { hardest } = facts;
  if (hardest.kind === "unknown") return null;
  if (hardest.kind === "record") return "Hardest day on record";
  const days = daysBetween(hardest.date, facts.strainDay ?? facts.today);
  if (days < 14) return null;
  const sameYear = hardest.date.slice(0, 4) === facts.today.slice(0, 4);
  return `Hardest day since ${sameYear ? monthDay(hardest.date) : monthDayYear(hardest.date)}`;
}

export function stepsRow(facts: TodayFacts): TodayRow {
  return {
    id: "steps",
    figure: { value: facts.stepsToday !== null ? number(facts.stepsToday) : "—" },
    label: "Steps so far today",
    note: facts.stepsYesterday !== null ? `${number(facts.stepsYesterday)} yesterday` : null,
  };
}

// MARK: Workout rows

export type WorkoutInput = {
  id: string;
  sport: string | null;
  startTimeIso: string | null;
  durationSec: number | null;
  distanceM: number | null;
  avgHr: number | null;
  strain: number | null;
};

/** The time a workout started, in the user's zone: "7:05 AM". */
export function timeOfDay(iso: string | null, tz: string): string | null {
  if (!iso) return null;
  const date = new Date(iso);
  if (Number.isNaN(date.getTime())) return null;
  try {
    return date.toLocaleTimeString("en-US", { hour: "numeric", minute: "2-digit", timeZone: tz });
  } catch {
    return date.toLocaleTimeString("en-US", { hour: "numeric", minute: "2-digit", timeZone: "UTC" });
  }
}

/** One of today's workouts as a row. `hard` marks a session with strain 10 or more (a bold label). */
export function workoutRow(workout: WorkoutInput, context: CopyContext = DEFAULT_CONTEXT): { row: TodayRow; hard: boolean } {
  let figure: RowFigure = { value: "—" };
  const parts: string[] = [];
  const time = timeOfDay(workout.startTimeIso, context.tz);
  if (time) parts.push(time);
  if (workout.distanceM !== null && workout.distanceM > 0) {
    const distance = distanceText(workout.distanceM, context);
    figure = { value: number(distance.value, 0, 2), unit: context.distanceUnit };
    if (workout.durationSec !== null) parts.push(hoursMinutes(workout.durationSec));
  } else if (workout.durationSec !== null && workout.durationSec > 0) {
    const minutes = workout.durationSec / 60;
    figure = minutes < 100 ? { value: number(round(minutes)), unit: "min" } : { value: number(minutes / 60, 0, 1), unit: "h" };
  }
  if (workout.avgHr !== null) parts.push(`${number(round(workout.avgHr))} bpm`);
  return {
    row: { id: workout.id, figure, label: sportName(workout.sport), note: parts.length ? parts.join(", ") : null },
    hard: (workout.strain ?? 0) >= 10,
  };
}

// MARK: Landform

/** Days in the recovery landform's window, ending today. */
export const LANDFORM_DAYS = 30;

/**
 * One sample per reading, placed by calendar day: 0 is 29 days ago, 29 is
 * today. Readings outside the window (the server sends the last 30 *readings*,
 * which can reach further back when there are gaps), readings without a score
 * and future dates are dropped.
 */
export function landformSamples(
  trend: readonly { date: string; recovery_score: number | null }[],
  today: string,
): Sample[] {
  const samples: Sample[] = [];
  for (const point of trend) {
    if (point.recovery_score === null || !Number.isFinite(point.recovery_score)) continue;
    const ago = daysBetween(point.date, today);
    if (ago < 0 || ago >= LANDFORM_DAYS) continue;
    samples.push({ day: LANDFORM_DAYS - 1 - ago, value: point.recovery_score });
  }
  return samples;
}

/** What a pointer on the ground reads: the day's recovery, as scored. */
export function landformReadings(samples: readonly Sample[], today: string): LandformReadings {
  return dailyReadings(samples, LANDFORM_DAYS, today, "%");
}

/**
 * Mean recovery over the last 30 days, dropping readings older than the
 * window. Null with fewer than 7 readings.
 */
export function thirtyDayAverage(
  trend: readonly { date: string; recovery_score: number | null }[],
  today: string,
): number | null {
  const cutoff = addDays(today, -(LANDFORM_DAYS - 1));
  const values = trend
    .filter((p) => p.date >= cutoff && p.date <= today)
    .map((p) => p.recovery_score)
    .filter((v): v is number => typeof v === "number" && Number.isFinite(v));
  if (values.length < 7) return null;
  return values.reduce((a, b) => a + b, 0) / values.length;
}

export function averageLabel(average: number | null): string | null {
  return average === null ? null : `Average ${number(round(average))}`;
}

/** "Nov 8": the first day of the 30-day window ending `today`. */
export function landformStart(today: string): string {
  return monthDay(addDays(today, -(LANDFORM_DAYS - 1)));
}

/** "Today", or the weekday of the latest reading when today's hasn't arrived. */
export function landformEnd(facts: TodayFacts): string {
  return facts.isFallback && facts.scoreDate ? weekday(facts.scoreDate) : "Today";
}


// MARK: The range

/** The series Today's ground can draw: recovery, and one for each row above it. */
export type GroundSeriesId = "recovery" | "sleep" | "strain" | "hrv" | "rhr" | "steps";

/** One series over the 30-day window, with everything the ground says about it. */
export type GroundSeries = {
  id: GroundSeriesId;
  /** Written above its ridge when it stands behind another ("Sleep"). */
  name: string;
  samples: Sample[];
  /** What a pointer reads when this series is in front. */
  readings: LandformReadings;
  /** The dotted line; null with fewer than 7 readings. */
  average: number | null;
  averageLabel: string | null;
  /** "Today", or the weekday of its latest reading. */
  endLabel: string;
  /** The newest reading is of a day still in progress (strain and steps so far today). */
  partialLast?: boolean;
};

/** Fewer readings than this have no average worth a line. */
const MINIMUM_FOR_AVERAGE = 7;

/**
 * One row's series for the ground, from its dated readings. Readings outside
 * the window and missing values are dropped. A series whose day is still in
 * progress (`partialToday`) leaves today out of its average. `average`
 * overrides the mean, so the ground agrees with a row that already states one.
 */
export function groundSeries(input: {
  id: GroundSeriesId;
  name: string;
  points: readonly { date: string; value: number | null }[];
  today: string;
  unit: string | null;
  digits?: number;
  average?: number | null;
  partialToday?: boolean;
}): GroundSeries {
  const { id, name, today, unit } = input;
  const digits = input.digits ?? 0;
  const byDay = new Map<number, number>();
  for (const point of input.points) {
    if (point.value === null || !Number.isFinite(point.value)) continue;
    const ago = daysBetween(point.date, today);
    if (ago < 0 || ago >= LANDFORM_DAYS) continue;
    byDay.set(LANDFORM_DAYS - 1 - ago, point.value);
  }
  const samples: Sample[] = [...byDay].map(([day, value]) => ({ day, value })).sort((a, b) => a.day - b.day);
  const latest = samples[samples.length - 1];
  const partialLast = Boolean(input.partialToday) && latest?.day === LANDFORM_DAYS - 1;

  let average = input.average ?? null;
  if (input.average === undefined) {
    const whole = partialLast ? samples.slice(0, -1) : samples;
    average = whole.length < MINIMUM_FOR_AVERAGE ? null : whole.reduce((sum, s) => sum + s.value, 0) / whole.length;
  }
  const figure = average === null ? null : number(digits === 0 ? round(average) : average, digits);
  return {
    id,
    name,
    samples,
    readings: dailyReadings(samples, LANDFORM_DAYS, today, unit, digits),
    average,
    averageLabel: figure === null ? null : unit && unit !== "%" ? `Average ${figure} ${unit}` : `Average ${figure}`,
    endLabel:
      !latest || latest.day === LANDFORM_DAYS - 1 ? "Today" : weekday(addDays(today, latest.day - (LANDFORM_DAYS - 1))),
    ...(partialLast ? { partialLast: true } : {}),
  };
}

/**
 * Which series stands in front and which two stand behind it. Recovery is in
 * front unless a row's series is asked for (a pointer or the keyboard is on
 * that row); recovery then stands directly behind. Series with too few
 * readings to draw are left out, so the first that can be drawn leads when
 * recovery cannot. Null when nothing can be drawn.
 */
export function arrangeGround(
  series: readonly GroundSeries[],
  asked: string | null,
): { front: GroundSeries; behind: GroundSeries[] } | null {
  const drawable = series.filter((s) => s.samples.length >= MINIMUM_SAMPLES);
  if (drawable.length === 0) return null;
  const front = drawable.find((s) => s.id === asked) ?? drawable[0];
  return { front, behind: drawable.filter((s) => s !== front).slice(0, 2) };
}
