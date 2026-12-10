import { comparison, type TodayFacts } from "@/lib/coach-ds/today-copy";
import type { DistanceUnit } from "@/lib/coach/distance-unit";
import type { PlanDay, PlanPhase, PlanPhaseSession, PlanStructure, WorkoutPlan } from "@/lib/db/plans";

/**
 * The sentences on Plans, as pure functions of plain values so every state is
 * testable. A port of `PlansGuidance.swift`. The rule is the one Today
 * follows: a sentence is true of the data it was built from, and a missing
 * value is said to be missing.
 */

export type PlanBand = "high" | "mid" | "low";

export function planBand(score: number): PlanBand {
  return score < 34 ? "low" : score < 67 ? "mid" : "high";
}

const BAND_LABEL: Record<PlanBand, string> = { high: "High", mid: "Moderate", low: "Low" };

export type PlansHero = {
  /** The big sentence ("Keep it easy."). */
  sentence: string;
  /** The first clause of the caption, set semibold ("Moderate recovery."). */
  lead: string;
  /** What follows on the same paragraph: what drove the guidance. */
  rest: string | null;
};

/** Yesterday's strain from this high up is a hard day on its own. */
export const HEAVY_STRAIN = 14;
/** A night this many hours under the need counts as short sleep. */
export const SHORT_SLEEP_DEBT_HOURS = 1.5;

/** What yesterday and last night add to today's band. */
export type PlanLoad = {
  strain: "unknown" | "light" | "heavy";
  sleep: "unknown" | "enough" | "short";
};

export function loadFlags(load: PlanLoad): number {
  return (load.strain === "heavy" ? 1 : 0) + (load.sleep === "short" ? 1 : 0);
}

type LoadFacts = Pick<TodayFacts, "strain" | "sleepHours" | "sleepNeedHours">;

export function planLoad(facts: LoadFacts | null): PlanLoad {
  if (!facts) return { strain: "unknown", sleep: "unknown" };
  const strain = facts.strain === null ? "unknown" : facts.strain >= HEAVY_STRAIN ? "heavy" : "light";
  let sleep: PlanLoad["sleep"] = "unknown";
  if (facts.sleepHours !== null) {
    if (facts.sleepNeedHours !== null) {
      sleep = facts.sleepNeedHours - facts.sleepHours >= SHORT_SLEEP_DEBT_HOURS ? "short" : "enough";
    } else {
      sleep = facts.sleepHours < 6 ? "short" : "enough";
    }
  }
  return { strain, sleep };
}

/**
 * The guidance for a band after yesterday's strain and last night's sleep. The
 * band alone said "A steady session is a good call" to a 52 that followed a
 * 17.2-strain day and 6.1 hours of sleep against a need of 8.4.
 */
export function guidanceSentence(band: PlanBand, load: PlanLoad): string {
  const flags = loadFlags(load);
  switch (band) {
    case "high":
      return flags === 0 ? "Green light for a hard session." : "Recovered, so a steady session is a good call.";
    case "mid":
      return flags === 0 ? "A steady session is a good call." : flags === 1 ? "Keep it light today." : "Keep it easy.";
    case "low":
      return flags === 0 ? "Keep it to mobility or rest." : "Rest today.";
  }
}

const dateOf = (day: string) => new Date(`${day}T00:00:00Z`);
const weekdayName = (day: string) => dateOf(day).toLocaleDateString("en-US", { timeZone: "UTC", weekday: "long" });
const monthDay = (day: string) => dateOf(day).toLocaleDateString("en-US", { timeZone: "UTC", month: "short", day: "numeric" });
const monthDayYear = (day: string) =>
  dateOf(day).toLocaleDateString("en-US", { timeZone: "UTC", month: "short", day: "numeric", year: "numeric" });
const number = (value: number, max = 0) =>
  new Intl.NumberFormat("en-US", { minimumFractionDigits: 0, maximumFractionDigits: max }).format(value);

/**
 * "Sunday was your hardest day since Mar 9 and you slept 6.1 of a needed 8.4
 * hours." Null when neither weighs on today.
 */
export function reasonText(facts: TodayFacts | null, load: PlanLoad): string | null {
  if (!facts) return null;
  const clauses: string[] = [];
  if (load.strain === "heavy") {
    const day = facts.strainDay ? weekdayName(facts.strainDay) : "Yesterday";
    if (facts.hardest.kind === "record") {
      clauses.push(`${day} was your hardest day on record`);
    } else if (facts.hardest.kind === "since") {
      const sameYear = facts.hardest.date.slice(0, 4) === (facts.strainDay ?? facts.hardest.date).slice(0, 4);
      clauses.push(`${day} was your hardest day since ${sameYear ? monthDay(facts.hardest.date) : monthDayYear(facts.hardest.date)}`);
    } else if (facts.strain !== null) {
      clauses.push(`${day}’s strain was ${number(facts.strain, 1)}`);
    }
  }
  if (load.sleep === "short" && facts.sleepHours !== null) {
    const slept = number(facts.sleepHours, 1);
    clauses.push(
      facts.sleepNeedHours !== null
        ? `you slept ${slept} of a needed ${number(facts.sleepNeedHours, 1)} hours`
        : `you slept ${slept} hours`,
    );
  }
  if (clauses.length === 0) return null;
  const joined = clauses.join(" and ");
  return `${joined[0].toUpperCase()}${joined.slice(1)}.`;
}

export function plansHero(score: number | null, facts: TodayFacts | null, staleDate: string | null = null): PlansHero {
  if (score === null) {
    return { sentence: "Plans follow your recovery.", lead: "No reading yet.", rest: "Today’s reading hasn’t arrived." };
  }
  if (staleDate) {
    return {
      sentence: "Plans follow your recovery.",
      lead: `Last reading: ${number(Math.round(score))}% on ${monthDay(staleDate)}.`,
      rest: "Today’s reading hasn’t arrived.",
    };
  }
  const band = planBand(score);
  const load = planLoad(facts);
  let reasons = reasonText(facts, load);
  if (reasons === null) {
    const against = comparison(score, facts?.recoveryAverage ?? null);
    reasons = against ? `Today’s ${number(Math.round(score))}% is ${against[0].toLowerCase()}${against.slice(1)}` : null;
  }
  return { sentence: guidanceSentence(band, load), lead: `${BAND_LABEL[band]} recovery.`, rest: reasons };
}

// MARK: What a plan would build on

/** The part of the activity log the empty Plans page reads. */
export type PlanBuildContext = {
  weeks: { start: string; isCurrent: boolean; runDistanceM: number }[];
  runDistanceByWeek: { start: string; distanceM: number }[];
  records: {
    longestRun: { date: string; distanceM: number } | null;
    biggestRunWeek: { start: string; distanceM: number } | null;
  };
};

export type BuildOnRow = {
  id: "last-week" | "longest" | "build";
  figure: { value: string; unit: string };
  label: string;
  note: string | null;
};

/** Metres in a half marathon. */
export const HALF_MARATHON_M = 21_097.5;

function distance(meters: number, unit: DistanceUnit): string {
  return number(unit === "mi" ? meters / 1609.344 : meters / 1000, 1);
}

/** The last five finished weeks of running, oldest first, from the first week that had any running. */
export function buildWeeks(context: PlanBuildContext, limit = 5): number[] {
  const currentStart = context.weeks.find((w) => w.isCurrent)?.start;
  const finished = context.runDistanceByWeek.filter((w) => w.start !== currentStart);
  const window = finished.slice(-limit).map((w) => w.distanceM);
  const first = window.findIndex((d) => d > 0);
  return first === -1 ? [] : window.slice(first);
}

/**
 * Up to three rows of evidence for a plan: last week's running, the longest
 * run, and the weekly build. A row without data is left out.
 */
export function buildOnRows(context: PlanBuildContext, unit: DistanceUnit): BuildOnRow[] {
  const rows: BuildOnRow[] = [];
  const unitName = unit === "mi" ? "mi" : "km";
  const last = context.weeks.find((w) => !w.isCurrent);
  if (last && last.runDistanceM > 0) {
    const isBest = context.records.biggestRunWeek
      ? context.records.biggestRunWeek.start === last.start && context.records.biggestRunWeek.distanceM === last.runDistanceM
      : false;
    rows.push({
      id: "last-week",
      figure: { value: distance(last.runDistanceM, unit), unit: unitName },
      label: "Running last week",
      note: isBest ? "Biggest running week this year" : null,
    });
  }
  const longest = context.records.longestRun;
  if (longest && longest.distanceM > 0) {
    const note = [monthDay(longest.date.slice(0, 10))];
    const short = HALF_MARATHON_M - longest.distanceM;
    if (short > 0) note.push(`${distance(short, unit)} ${unitName} short of a half`);
    rows.push({
      id: "longest",
      figure: { value: distance(longest.distanceM, unit), unit: unitName },
      label: "Longest run yet",
      note: note.join(", "),
    });
  }
  const build = buildWeeks(context);
  if (build.length >= 2) {
    const rising = build.every((value, index) => index === 0 || build[index - 1] <= value);
    rows.push({
      id: "build",
      figure: { value: String(build.length), unit: "weeks" },
      label: rising ? "Building" : "Weekly running",
      note: `${build.map((meters) => distance(meters, unit)).join(", ")} ${unitName}`,
    });
  }
  return rows;
}

// MARK: Saved plans

/** Sessions are the days that have something to do; rest days stay in the list but are not numbered. */
export function isSession(day: PlanDay): boolean {
  return day.intensity !== "rest" && day.exercises.length > 0;
}

/** Any day with exercises is expandable, whatever its intensity: a rest day can still carry mobility work. */
export function hasDetails(day: PlanDay): boolean {
  return day.exercises.length > 0;
}

/** 1-based session numbers aligned with `days`; null for rest days. */
export function sessionNumbers(days: readonly PlanDay[]): (number | null)[] {
  let next = 0;
  return days.map((day) => (isSession(day) ? ++next : null));
}

export function sessionCount(plan: WorkoutPlan): number {
  return plan.plan.days.filter(isSession).length;
}

/** "Hard intensity." / "Session 2 of 4. Hard intensity." */
export function sessionSummary(day: PlanDay, number: number | null, sessions: number): string {
  const intensity = `${day.intensity[0].toUpperCase()}${day.intensity.slice(1)} intensity.`;
  return number === null ? intensity : `Session ${number} of ${sessions}. ${intensity}`;
}

/** "Hard, Intervals": the note under a day. */
export function dayNote(day: PlanDay): string | null {
  const parts: string[] = [];
  if (hasDetails(day)) parts.push(`${day.intensity[0].toUpperCase()}${day.intensity.slice(1)}`);
  if (day.focus) parts.push(`${day.focus[0].toUpperCase()}${day.focus.slice(1)}`);
  return parts.length > 0 ? parts.join(", ") : null;
}

/** Whether a plan is about running, so its weekly miles stand under it. */
export function isRunningPlan(plan: WorkoutPlan): boolean {
  const text = `${plan.tag ?? ""} ${plan.title}`.toLowerCase();
  return ["run", "marathon", "5k", "10k"].some((word) => text.includes(word));
}

/** The weekly miles under a running plan: the last finished weeks, with a caption. Null when there are fewer than three. */
export function planRamp(
  plan: WorkoutPlan,
  context: PlanBuildContext | null,
  unit: DistanceUnit,
): { values: number[]; labels: string[]; caption: string } | null {
  if (!isRunningPlan(plan) || !context) return null;
  const weeks = buildWeeks(context);
  if (weeks.length < 3) return null;
  const values = weeks.map((meters) => (unit === "mi" ? meters / 1609.344 : meters / 1000));
  const words: Record<number, string> = { 3: "three", 4: "four", 5: "five", 6: "six", 7: "seven", 8: "eight" };
  return {
    values,
    labels: values.map((value) => number(value, 1)),
    caption: `${unit === "mi" ? "Miles" : "Kilometers"} a week, the last ${words[weeks.length] ?? weeks.length} weeks`,
  };
}

/** "By Coach, active, updated Nov 2": the note under a saved plan. */
export function savedNote(plan: WorkoutPlan): string {
  const parts: string[] = [plan.created_by === "coach" ? "By Coach" : "By you"];
  if (plan.is_active) parts.push("active");
  const updated = plan.updated_at.slice(0, 10);
  if (/^\d{4}-\d{2}-\d{2}$/.test(updated)) parts.push(`updated ${monthDay(updated)}`);
  return parts.join(", ");
}

/** "Made by Coach on Nov 2, updated Nov 9". */
export function provenance(plan: WorkoutPlan): string {
  const who = plan.created_by === "coach" ? "Made by Coach" : "Made by you";
  const created = plan.created_at.slice(0, 10);
  const updated = plan.updated_at.slice(0, 10);
  const parts = [/^\d{4}-\d{2}-\d{2}$/.test(created) ? `${who} on ${monthDay(created)}` : who];
  if (/^\d{4}-\d{2}-\d{2}$/.test(updated) && updated !== created) parts.push(`updated ${monthDay(updated)}`);
  return parts.join(", ");
}

// MARK: An exercise's scheme

export type SchemeParts = { figure: string | null; unit: string | null; rest: string | null };

/** The widest a figure may be and still fit the margin column. */
export const MAX_FIGURE_LENGTH = 8;

const SCHEME =
  /^(\d+(?:[-–]\d+)?\s*[x×]\s*\d+(?:[-–]\d+)?|\d+(?:\.\d+)?(?:[-–]\d+(?:\.\d+)?)?)\s*(\/\w+|min|mins|minutes|sec|secs|s|reps|rep|mi|km|m)?(?=$|[\s,;@(])(.*)$/;

/**
 * A scheme such as "5x5 @ 80%" or "30 min" split into the figure for the
 * margin and what remains for the note. A scheme that doesn't start with a
 * short figure ("Until the heart rate settles") has none and wraps to the note.
 */
export function splitScheme(scheme: string): SchemeParts {
  const trimmed = scheme.trim();
  const match = SCHEME.exec(trimmed);
  if (!match) return { figure: null, unit: null, rest: trimmed === "" ? null : trimmed };
  const compact = match[1].replaceAll(" ", "");
  if (compact.length > MAX_FIGURE_LENGTH) return { figure: null, unit: null, rest: trimmed };
  // "5x5" reads "5 × 5"; a single set reads as its amount ("1 × 3 mi" is "3 mi").
  const figure = compact.replace(/^1[x×](?=\d)/, "").replace(/[x×]/g, " × ");
  let unit = match[2]?.trim() || null;
  let rest = (match[3] ?? "").replace(/^[ ,;]+|[ ,;]+$/g, "") || null;
  // "1 game", "1 night": a lone one counts the words after it, so the scheme reads whole in the note.
  if (figure === "1" && !unit && rest) return { figure: null, unit: null, rest: trimmed };
  // "3x12/leg": the unit would run into the label, so it reads in the note ("per leg").
  if (unit?.startsWith("/")) {
    const per = `per ${unit.slice(1)}`;
    rest = rest ? `${per}, ${rest}` : per;
    unit = null;
  }
  return { figure, unit, rest };
}

/** The margin row for one exercise: the scheme as the figure, the name as the label, anything that didn't fit as the note. */
export function exerciseRow(exercise: { name: string; scheme: string; note?: string }): {
  figure: { value: string; unit?: string };
  label: string;
  note: string | null;
} {
  const parts = splitScheme(exercise.scheme);
  const note = [parts.rest, exercise.note && exercise.note !== "" ? exercise.note : null].filter(Boolean).join(". ");
  return {
    figure: parts.figure ? { value: parts.figure, unit: parts.unit ?? undefined } : { value: "" },
    label: exercise.name,
    note: note === "" ? null : note,
  };
}

// MARK: A plan over time

const WEEKDAY_NAMES = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"];
const WEEKDAY_PREFIX = /^(sun|mon|tue|wed|thu|fri|sat)[a-z]*\.?(?![a-z])/i;
const MONTH_DAY = /\b(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\.?\s+(\d{1,2})\b/i;
const MONTHS = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"];

/** 0 (Sunday) to 6 for a name that starts with a weekday ("Wednesday – Quality", "Thu Dec 10"), else null. */
export function weekdayOf(name: string): number | null {
  const match = WEEKDAY_PREFIX.exec(name.trim());
  if (!match) return null;
  const word = match[0].toLowerCase().replace(".", "");
  const index = WEEKDAY_NAMES.findIndex((day) => day.startsWith(word.slice(0, 3)) && day.startsWith(word));
  return index === -1 ? null : index;
}

const weekdayIndex = (day: string) => dateOf(day).getUTCDay();
const addDays = (day: string, n: number) => {
  const d = dateOf(day);
  d.setUTCDate(d.getUTCDate() + n);
  return d.toISOString().slice(0, 10);
};
const daysBetween = (a: string, b: string) => Math.round((dateOf(b).getTime() - dateOf(a).getTime()) / 86_400_000);

/**
 * Which of a plan's days is today: the one named for today's weekday, or, for
 * a day named with its date ("Thu Dec 10"), only on that date. Null when no
 * day, or more than one, fits.
 */
export function todayDayIndex(days: readonly PlanDay[], today: string): number | null {
  const weekday = weekdayIndex(today);
  const month = dateOf(today).getUTCMonth();
  const date = dateOf(today).getUTCDate();
  const hits = days.flatMap((day, index) => {
    if (weekdayOf(day.name) !== weekday) return [];
    const dated = MONTH_DAY.exec(day.name);
    if (dated && (MONTHS.indexOf(dated[1].toLowerCase()) !== month || Number(dated[2]) !== date)) return [];
    return [index];
  });
  return hits.length === 1 ? hits[0] : null;
}

/** The day a phase session changes: its name copied exactly, else the one day whose name starts with it. */
export function sessionDayIndex(days: readonly PlanDay[], session: PlanPhaseSession): number | null {
  const want = session.day.trim().toLowerCase();
  const exact = days.findIndex((day) => day.name.trim().toLowerCase() === want);
  if (exact !== -1) return exact;
  const prefixed = days.flatMap((day, index) => {
    const name = day.name.trim().toLowerCase();
    return name.startsWith(want) || want.startsWith(name) ? [index] : [];
  });
  return prefixed.length === 1 ? prefixed[0] : null;
}

export type PhaseState = "done" | "now" | "next" | "later";

export type PhaseView = {
  phase: PlanPhase;
  number: number;
  state: PhaseState;
  /** "Dec 14 to Jan 10, 4 weeks" or "From Feb 22". */
  dates: string;
};

export type PlanTimeline = {
  phases: PhaseView[];
  /** The phase today falls in, or the first one before the plan starts; null once it has ended. */
  current: PhaseView | null;
  /** "Base, week 2 of 4. Build starts Jan 11." / "Starts Monday, Dec 14, with Base." / "Ended Apr 12." */
  status: string;
};

const weeksWord = (n: number) => `${n} ${n === 1 ? "week" : "weeks"}`;

/** Where today falls in a plan's phases. Null for a plan without phases. */
export function planTimeline(plan: PlanStructure, today: string): PlanTimeline | null {
  const sorted = [...(plan.phases ?? [])].sort((a, b) => a.start_date.localeCompare(b.start_date));
  if (sorted.length === 0) return null;
  const end = plan.end_date ?? null;
  const lastDay = (index: number) => (index + 1 < sorted.length ? addDays(sorted[index + 1].start_date, -1) : end);
  const ended = end !== null && today > end;
  const started = today >= sorted[0].start_date;
  let currentIndex = -1;
  if (!ended) {
    currentIndex = started ? sorted.findLastIndex((phase) => phase.start_date <= today) : 0;
  }

  const phases = sorted.map((phase, index): PhaseView => {
    const last = lastDay(index);
    const dates = last
      ? `${monthDay(phase.start_date)} to ${monthDay(last)}, ${weeksWord(Math.ceil((daysBetween(phase.start_date, last) + 1) / 7))}`
      : `From ${monthDay(phase.start_date)}`;
    let state: PhaseState;
    if (index === currentIndex) state = started ? "now" : "next";
    else if (ended || index < currentIndex) state = "done";
    else state = "later";
    return { phase, number: index + 1, state, dates };
  });

  const current = currentIndex === -1 ? null : phases[currentIndex];
  let status: string;
  if (ended && end) {
    status = `Ended ${monthDay(end)}.`;
  } else if (!started) {
    const start = sorted[0].start_date;
    const inDays = daysBetween(today, start);
    const when = inDays <= 6 ? `${weekdayName(start)}, ${monthDay(start)}` : monthDay(start);
    status = `Starts ${when}, with ${sorted[0].name}.`;
  } else {
    const phase = sorted[currentIndex];
    const last = lastDay(currentIndex);
    const week = Math.floor(daysBetween(phase.start_date, today) / 7) + 1;
    const of = last ? ` of ${Math.ceil((daysBetween(phase.start_date, last) + 1) / 7)}` : "";
    const next = sorted[currentIndex + 1];
    const after = next ? ` ${next.name} starts ${monthDay(next.start_date)}.` : last ? ` Ends ${monthDay(last)}.` : "";
    status = `${phase.name}, week ${week}${of}.${after}`;
  }
  return { phases, current, status };
}

/** The current phase's version of each day, by day index: what that day is right now. */
export function phaseDetailByDay(days: readonly PlanDay[], phase: PlanPhase | null | undefined): Map<number, string> {
  const byDay = new Map<number, string>();
  for (const session of phase?.sessions ?? []) {
    const index = sessionDayIndex(days, session);
    if (index !== null && !byDay.has(index)) byDay.set(index, session.detail);
  }
  return byDay;
}

/** "Wed" for a session on a weekday-named day, for the figure column; null otherwise. */
export function sessionWeekday(days: readonly PlanDay[], session: PlanPhaseSession): string | null {
  const index = sessionDayIndex(days, session);
  const weekday = weekdayOf(index !== null ? days[index].name : session.day);
  if (weekday === null) return null;
  const name = WEEKDAY_NAMES[weekday];
  return `${name[0].toUpperCase()}${name.slice(1, 3)}`;
}

/** "Session 2 of 5. Hard intensity. Intervals." / "Rest day.": the line under a day. */
export function dayLine(day: PlanDay, number: number | null, sessions: number): string {
  const base = day.intensity === "rest" ? "Rest day." : sessionSummary(day, number, sessions);
  return day.focus ? `${base} ${day.focus[0].toUpperCase()}${day.focus.slice(1)}.` : base;
}
