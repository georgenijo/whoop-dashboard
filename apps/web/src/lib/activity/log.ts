import type { ActivitySession, ActivityWeek } from "@/app/api/ios/activity/contract";
import type { ActivityResponse } from "@/app/api/ios/activity/contract";
import type { DistanceUnit } from "@/lib/coach/distance-unit";
import type { LandformReadings } from "@/lib/coach-ds/landform-readings";
import { weekTitle } from "@/lib/coach-ds/week-title";
import type { Sample } from "@/lib/coach-ds/landform-shape";
import {
  addDaysKey,
  capitalizedNumber,
  compactDuration,
  count,
  distanceText,
  distanceWithUnit,
  durationFigure,
  mondayOf,
  monthDay,
  monthDayLong,
  round,
  sportKind,
  sportName,
  weekRange,
} from "./format";

/**
 * The Activity log as plain text and numbers: the hero, the rows of the hero
 * week, the week headings of history and the landform's data. A port of
 * `ActivityLogBuilder` in apps/ios/Sources/Activity/ActivityLog.swift, with the
 * web's wording (commas, not middle dots; a week heading is the design
 * system's `WeekHeading`). The view only lays it out.
 */

/** Weeks asked for at a time: the hero week and the first of history, then one more page on each scroll. */
export const PAGE_WEEKS = 6;

/**
 * `steps` is not a session filter: it shows everyday walking, day by day, from
 * the step count (walks are rarely recorded as sessions). Recorded walks fall
 * under Other.
 */
export type LogLens = "all" | "runs" | "steps" | "other";

export const LENSES: readonly { value: LogLens; label: string }[] = [
  { value: "all", label: "All sessions" },
  { value: "runs", label: "Runs" },
  { value: "steps", label: "Steps" },
  { value: "other", label: "Other" },
];

export function parseLens(value: string | string[] | undefined): LogLens {
  const v = Array.isArray(value) ? value[0] : value;
  if (v === "walks") return "steps"; // the lens this one replaced
  return v === "runs" || v === "steps" || v === "other" ? v : "all";
}

const includes = (lens: LogLens, sport: string): boolean => {
  const kind = sportKind(sport);
  switch (lens) {
    case "all":
      return true;
    case "runs":
      return kind === "run";
    case "steps":
      return false;
    case "other":
      return kind !== "run";
  }
};

/** Hard sessions: strain 10 and up. */
export const HARD_STRAIN = 10;

export type LogRow = {
  id: string;
  /** The day the row belongs to (`YYYY-MM-DD`); "" for a quiet row. */
  day: string;
  /** "Dec 6" on a day's first row, blank on the later ones. */
  figure: { date: string } | { blank: true };
  /** "Run, 5.20 mi", or "6.80 mi" in the Runs lens: every run row reads the same. */
  label: string;
  /** "1h 28m", or "1h 28m, your longest run yet". */
  note: string | null;
  /** "strain 18.3". */
  trailing: string | null;
  /** Strain 10 and up: the label is bold. */
  emphasized: boolean;
  /** Not a session: "Nothing yet this week". */
  quiet: boolean;
  /** A run row's label takes running's color; the Runs lens turns it off. */
  tone: "run" | undefined;
  /** The workout a tap opens; null for rows that are not sessions. */
  href: string | null;
};

export type LogWeek = {
  id: string;
  /** "November 23 to 29". */
  title: string;
  lead?: string;
  rest?: string;
  quiet?: string;
  /** The history a tap on the heading opens (the Steps lens: `/history/steps`). */
  href?: string;
  rows: LogRow[];
};

export type LogHero = {
  figure: string;
  unit: string | null;
  /** The semibold clause: "This week." */
  lead: string;
  /** What follows it, plain: "5 sessions, 6h 35m." */
  rest: string | null;
  /** The quiet second line: "Your biggest running week this year." */
  quiet: string | null;
};

export type LogLandform = {
  samples: Sample[];
  days: number;
  average: number | null;
  averageLabel: string | null;
  startLabel: string;
  endLabel: string;
  readings: LandformReadings;
  /** The newest week is still in progress: the ridge ramps to it. */
  partialLast: boolean;
};

export type LogModel = {
  hero: LogHero;
  heroRows: LogRow[];
  history: LogWeek[];
  landform: LogLandform | null;
  /** True when the hero is last week because this one has nothing yet. */
  heroIsPastWeek: boolean;
};

export type LogInput = {
  /** Every page loaded so far, newest first. */
  weeks: ActivityWeek[];
  /** The server's 12-week series, oldest first. */
  runDistanceByWeek: ActivityResponse["run_distance_by_week"];
  /** The same 12 weeks' mean daily steps, oldest first, for the Steps lens. */
  stepsByWeek?: ActivityResponse["steps_by_week"];
  records: ActivityResponse["records"];
  today: string;
  lens: LogLens;
  unit: DistanceUnit;
};

/** Where a Steps week heading leads. */
export const STEPS_HISTORY_HREF = "/history/steps";

const workoutHref = (id: string) => `/workouts/${encodeURIComponent(id)}`;

/** "this week", "last week", or "the week of November 23". */
export function whenPhrase(weekStart: string | null | undefined, today: string): string {
  if (!weekStart) return "this week";
  const current = mondayOf(today);
  if (weekStart === current) return "this week";
  if (weekStart === addDaysKey(current, -7)) return "last week";
  return `the week of ${monthDayLong(weekStart)}`;
}

/** The hero's first clause: "This week.", "Last week.", or "The week of Nov 23.". */
export function heroLead(weekStart: string | null | undefined, today: string): string {
  if (!weekStart) return "This week.";
  const current = mondayOf(today);
  if (weekStart === current) return "This week.";
  if (weekStart === addDaysKey(current, -7)) return "Last week.";
  return `The week of ${monthDay(weekStart)}.`;
}

export function buildLog(input: LogInput): LogModel {
  const { weeks, records, today, lens, unit } = input;
  if (lens === "steps") return buildStepsLog(input);
  const currentStart = mondayOf(today);

  // The hero is this week, or last week when this one has nothing yet.
  const newest = weeks[0];
  const heroIndex = newest && newest.sessions.length === 0 && weeks.length > 1 ? 1 : 0;
  const hero = weeks[heroIndex];
  const heroIsCurrent = hero?.start === currentStart;

  const sessions = (hero?.sessions ?? []).filter((s) => includes(lens, s.sport));
  const heroModel = heroText(hero, sessions, lens, records, today, unit);

  const heroRows = rowsFor(sessions, records, lens, unit);
  if (heroIndex === 1 && lens === "all") heroRows.unshift(quietRow("nothing-yet", "Nothing yet this week"));
  else if (hero && sessions.length === 0) {
    heroRows.push(quietRow("empty", heroIsCurrent ? "Nothing yet this week" : "Nothing this week"));
  }

  const history: LogWeek[] = [];
  weeks.forEach((week, index) => {
    if (index <= heroIndex) return;
    const filtered = week.sessions.filter((s) => includes(lens, s.sport));
    if (lens !== "all" && filtered.length === 0) return;
    const rows = filtered.length === 0 ? [quietRow(`empty-${week.start}`, "No sessions")] : rowsFor(filtered, records, lens, unit);
    history.push({ id: week.start, rows, ...weekHeading(week, filtered, lens, unit) });
  });

  return {
    hero: heroModel,
    heroRows,
    history,
    landform:
      lens === "all" || lens === "runs"
        ? landform(input.runDistanceByWeek, records, hero?.start, heroIsCurrent, currentStart, unit)
        : null,
    heroIsPastWeek: heroIndex === 1,
  };
}

export function quietRow(id: string, label: string): LogRow {
  return {
    id,
    day: "",
    figure: { blank: true },
    label,
    note: null,
    trailing: null,
    emphasized: false,
    quiet: true,
    tone: undefined,
    href: null,
  };
}

/**
 * The hero: the week's running distance when there is running (or the Runs
 * lens), its training time otherwise; a short lead and one quiet line.
 */
export function heroText(
  week: ActivityWeek | undefined,
  sessions: ActivitySession[],
  lens: LogLens,
  records: ActivityResponse["records"],
  today: string,
  unit: DistanceUnit,
): LogHero {
  if (!week) return { figure: "0", unit: "min", lead: "Nothing logged yet.", rest: null, quiet: null };
  const lead = heroLead(week.start, today);
  const runs = sessions.filter((s) => sportKind(s.sport) === "run");
  const runMeters = lens === "all" ? week.totals.run_distance_m : runs.reduce((sum, s) => sum + (s.distance_m ?? 0), 0);
  const seconds = lens === "all" ? week.totals.duration_sec : sessions.reduce((sum, s) => sum + s.duration_sec, 0);
  const total = lens === "all" ? week.totals.sessions : sessions.length;
  const showsRun = lens === "runs" || (lens === "all" && runMeters > 0);
  const isRecord = records.biggest_run_week?.start === week.start && runMeters > 0;
  const noun = lens === "runs" ? ["run", "runs"] : ["session", "sessions"];
  const counted = count(total, noun[0], noun[1]);

  if (showsRun) {
    return {
      figure: distanceText(runMeters, unit, 1),
      unit,
      lead,
      rest: total > 0 ? `${counted}, ${compactDuration(seconds)}.` : null,
      quiet: isRecord ? "Your biggest running week this year." : null,
    };
  }
  // The figure is the training time, so the sentence is only the count.
  const { figure, unit: timeUnit } = durationFigure(seconds);
  return { figure, unit: timeUnit, lead, rest: total > 0 ? `${counted}.` : null, quiet: null };
}

/** A week's heading: "November 23 to 29", one sentence of totals, and the quiet recovery line. */
export function weekHeading(
  week: ActivityWeek,
  filtered: ActivitySession[],
  lens: LogLens,
  unit: DistanceUnit,
): Pick<LogWeek, "title" | "lead" | "rest" | "quiet"> {
  const title = weekTitle(week.start);
  const total = lens === "all" ? week.totals.sessions : filtered.length;
  const seconds = lens === "all" ? week.totals.duration_sec : filtered.reduce((sum, s) => sum + s.duration_sec, 0);
  const meters =
    lens === "all"
      ? week.totals.run_distance_m
      : filtered.reduce((sum, s) => sum + (sportKind(s.sport) === "run" ? s.distance_m ?? 0 : 0), 0);
  const distance = distanceWithUnit(meters, unit, 1);
  const time = compactDuration(seconds);

  let lead: string | undefined;
  let rest: string | undefined;
  switch (lens) {
    case "runs":
      lead = `${count(total, "run", "runs")}, ${distance}.`;
      rest = `${time} running.`;
      break;
    case "steps":
      break;
    case "other":
      lead = `${count(total, "session", "sessions")}, ${time}.`;
      break;
    case "all":
      if (total > 0) {
        lead = `${count(total, "session", "sessions")}, ${time}.`;
        if (meters > 0) rest = `${distance} of it running.`;
      }
      break;
  }

  const quiet = lens === "all" ? recoveryLine(week) : undefined;
  return { title, lead, rest, quiet };
}

/** "Recovery averaged 58%, sleep 7h 12m a night.": only what the week has. */
export function recoveryLine(week: ActivityWeek): string | undefined {
  const parts: string[] = [];
  if (week.recovery_avg != null) parts.push(`recovery averaged ${round(week.recovery_avg)}%`);
  if (week.sleep_avg_hours != null) parts.push(`sleep ${compactDuration(week.sleep_avg_hours * 3600)} a night`);
  if (parts.length === 0) return undefined;
  const text = parts.join(", ");
  return `${text.charAt(0).toUpperCase()}${text.slice(1)}.`;
}

// ---------- Rows ----------

/** One row per sport per day. The first row of a day carries the date. */
export function rowsFor(
  sessions: ActivitySession[],
  records: ActivityResponse["records"],
  lens: LogLens,
  unit: DistanceUnit,
): LogRow[] {
  const order: string[] = [];
  const byDay = new Map<string, ActivitySession[]>();
  for (const session of sessions) {
    if (!byDay.has(session.date)) {
      order.push(session.date);
      byDay.set(session.date, []);
    }
    byDay.get(session.date)?.push(session);
  }
  const rows: LogRow[] = [];
  for (const day of order) {
    collapse(byDay.get(day) ?? []).forEach((group, index) => {
      const row = rowFor(group, records, lens, unit);
      row.day = day;
      row.figure = index === 0 ? { date: monthDay(day) } : { blank: true };
      rows.push(row);
    });
  }
  return rows;
}

/** Several sessions of one sport on one day become one group, in order of first appearance. */
export function collapse(day: ActivitySession[]): ActivitySession[][] {
  const order: string[] = [];
  const groups = new Map<string, ActivitySession[]>();
  for (const session of day) {
    const key = session.sport.toLowerCase();
    if (!groups.has(key)) {
      order.push(key);
      groups.set(key, []);
    }
    groups.get(key)?.push(session);
  }
  return order.map((key) => groups.get(key) ?? []);
}

function plural(name: string, kind: ReturnType<typeof sportKind>): string {
  const lower = name.toLowerCase();
  if (kind === "walk") return "walks";
  return lower.endsWith("s") ? lower : `${lower}s`;
}

export function rowFor(
  group: ActivitySession[],
  records: ActivityResponse["records"],
  lens: LogLens,
  unit: DistanceUnit,
): LogRow {
  const first = group[0];
  const kind = sportKind(first.sport);
  const seconds = group.reduce((sum, s) => sum + s.duration_sec, 0);
  const meters = group.reduce((sum, s) => sum + (s.distance_m ?? 0), 0);
  const strains = group.map((s) => s.strain).filter((v): v is number => v != null);
  const maxStrain = strains.length > 0 ? Math.max(...strains) : null;
  const hard = (maxStrain ?? 0) >= HARD_STRAIN;
  const time = compactDuration(seconds);
  const name = kind === "walk" ? "Walk" : sportName(first.sport);
  const isLongest = group.length === 1 && records.longest_run?.workout_id === first.id;
  // The longest session of the group opens, so "Two runs" lands on the main one.
  const opens = group.reduce((best, s) =>
    (s.distance_m ?? 0) > (best.distance_m ?? 0) ||
    ((s.distance_m ?? 0) === (best.distance_m ?? 0) && s.duration_sec > best.duration_sec)
      ? s
      : best,
  );

  const accents = kind === "run" && lens !== "runs";
  let label =
    group.length > 1
      ? `${capitalizedNumber(group.length)} ${kind === "run" ? "runs" : plural(name, kind)}`
      : kind === "run"
        ? "Run"
        : name;
  let note: string | null = time;
  if (meters > 0) {
    const distance = distanceWithUnit(meters, unit);
    if (kind === "run" && lens === "runs") {
      label = distance;
      if (group.length > 1) note = `${count(group.length, "run", "runs")}, ${time}`;
    } else {
      label += `, ${distance}`;
    }
  }
  if (kind === "run" && isLongest) note = `${note}, your longest run yet`;

  return {
    id: opens.id + (group.length > 1 ? `+${group.length}` : ""),
    day: first.date,
    figure: { blank: true },
    label,
    note,
    trailing:
      maxStrain == null ? null : group.length > 1 ? `strain up to ${maxStrain.toFixed(1)}` : `strain ${maxStrain.toFixed(1)}`,
    emphasized: hard,
    quiet: false,
    tone: accents ? "run" : undefined,
    href: workoutHref(opens.id),
  };
}

// ---------- Landform ----------

export function landform(
  runSeries: ActivityResponse["run_distance_by_week"],
  records: ActivityResponse["records"],
  heroStart: string | undefined,
  heroIsCurrent: boolean,
  currentStart: string,
  unit: DistanceUnit,
): LogLandform | null {
  let series = runSeries;
  // This week has nothing yet: the ridge ends at last week, not at zero.
  if (!heroIsCurrent && series[series.length - 1]?.start === currentStart) series = series.slice(0, -1);
  if (series.length < 3 || !series.some((w) => w.distance_m > 0)) return null;
  const start = series[0].start;

  let average: number | null = null;
  let averageLabel: string | null = null;
  const record = records.biggest_run_week;
  if (record) {
    if (record.start === heroStart && record.previous_best_m != null) {
      average = record.previous_best_m;
      averageLabel = `Previous best ${distanceWithUnit(record.previous_best_m, unit, 1)}`;
    } else if (record.start !== heroStart) {
      average = record.distance_m;
      averageLabel = `Best week ${distanceWithUnit(record.distance_m, unit, 1)}`;
    }
  }

  const readings: LandformReadings = {
    days: series.length,
    readings: series.map((week, index) => ({
      unit: index,
      figure: distanceText(week.distance_m, unit, 1),
      unitText: unit,
      title: weekRange(week.start, addDaysKey(week.start, 6), true),
    })),
  };
  return {
    samples: series.map((w, i) => ({ day: i, value: w.distance_m })),
    days: series.length,
    average,
    averageLabel,
    startLabel: monthDay(start),
    endLabel: heroIsCurrent ? "This week" : "Last week",
    readings,
    partialLast: heroIsCurrent && series[series.length - 1]?.start === currentStart,
  };
}

// ---------- Steps lens ----------

/** A day at or over this many steps gets a bold label. */
export const GOOD_STEP_DAY = 10_000;

const thousands = (n: number): string => Math.round(n).toLocaleString("en-US");

/** Total steps, mean steps a day and walking distance for a run of days; distance is null when no day carries one. */
export function stepTotals(days: ActivityWeek["steps"]): { steps: number; average: number; meters: number | null } {
  const steps = days.reduce((sum, d) => sum + d.steps, 0);
  const distances = days.map((d) => d.distance_m).filter((m): m is number => m != null);
  return {
    steps,
    average: days.length === 0 ? 0 : Math.round(steps / days.length),
    meters: distances.length === 0 ? null : distances.reduce((sum, m) => sum + m, 0),
  };
}

/** One row per day, newest first: "12,480 steps" over "5.8 mi". */
export function stepRows(days: ActivityWeek["steps"], unit: DistanceUnit): LogRow[] {
  return [...days]
    .sort((a, b) => (a.date < b.date ? 1 : -1))
    .map((d) => ({
      id: `steps-${d.date}`,
      day: d.date,
      figure: { date: monthDay(d.date) },
      label: `${thousands(d.steps)} steps`,
      note: d.distance_m != null && d.distance_m > 0 ? distanceWithUnit(d.distance_m, unit, 1) : null,
      trailing: null,
      emphasized: d.steps >= GOOD_STEP_DAY,
      quiet: false,
      tone: undefined,
      href: null,
    }));
}

/**
 * The Steps lens: the daily average as the hero, the week's days as rows, the
 * 12-week series of daily averages as the ground. A port of `StepsLogBuilder`
 * in apps/ios/Sources/Activity/StepsLog.swift.
 */
export function buildStepsLog(input: LogInput): LogModel {
  const { weeks, today, unit } = input;
  const stepsByWeek = input.stepsByWeek ?? [];
  const currentStart = mondayOf(today);

  // This week, or last week until today has a count.
  const heroIndex = weeks[0] && weeks[0].steps.length === 0 && weeks.length > 1 && weeks[1].steps.length > 0 ? 1 : 0;
  const hero = weeks[heroIndex];
  const anySteps = weeks.some((w) => w.steps.length > 0) || stepsByWeek.some((w) => (w.avg_steps ?? 0) > 0);

  let heroRows = stepRows(hero?.steps ?? [], unit);
  if (heroRows.length === 0) {
    heroRows = [quietRow("steps-empty", anySteps ? "No steps yet this week" : "No step data yet. Connect Apple Health in Settings.")];
  } else if (heroIndex === 1) {
    heroRows.unshift(quietRow("steps-nothing-yet", "No steps yet this week"));
  }

  const history: LogWeek[] = [];
  weeks.forEach((week, index) => {
    if (index <= heroIndex || week.steps.length === 0) return;
    history.push({
      id: `steps-${week.start}`,
      rows: stepRows(week.steps, unit),
      href: STEPS_HISTORY_HREF,
      ...stepsHeading(week, unit),
    });
  });

  return {
    hero: stepsHero(hero, today, unit),
    heroRows,
    history,
    landform: stepsLandform(stepsByWeek, hero?.start === currentStart, currentStart),
    heroIsPastWeek: heroIndex === 1,
  };
}

/** "8,412", "Steps a day, this week.", and the week's total steps and distance. */
export function stepsHero(week: ActivityWeek | undefined, today: string, unit: DistanceUnit): LogHero {
  if (!week || week.steps.length === 0) {
    return { figure: "0", unit: null, lead: "Steps a day, this week.", rest: null, quiet: null };
  }
  const lead = heroLead(week.start, today);
  const t = stepTotals(week.steps);
  const rest = [`${thousands(t.steps)} steps`, t.meters != null && t.meters > 0 ? distanceWithUnit(t.meters, unit, 1) : null]
    .filter(Boolean)
    .join(", ");
  // No unit beside the figure: "8,412 steps" is too wide for the hero, so the lead names it.
  return { figure: thousands(t.average), unit: null, lead: `Steps a day, ${lead.charAt(0).toLowerCase()}${lead.slice(1)}`, rest: `${rest}.`, quiet: null };
}

/** "November 23 to 29", "Averaged 8,412 steps a day." and "27.4 mi on foot."; tapping opens Steps history. */
export function stepsHeading(week: ActivityWeek, unit: DistanceUnit): Pick<LogWeek, "title" | "lead" | "rest" | "quiet"> {
  const t = stepTotals(week.steps);
  return {
    title: weekTitle(week.start),
    lead: `Averaged ${thousands(t.average)} steps a day.`,
    rest: t.meters != null && t.meters > 0 ? `${distanceWithUnit(t.meters, unit, 1)} on foot.` : undefined,
    quiet: undefined,
  };
}

export function stepsLandform(
  stepsSeries: ActivityResponse["steps_by_week"],
  heroIsCurrent: boolean,
  currentStart: string,
): LogLandform | null {
  let series = stepsSeries;
  // This week has nothing yet: the ridge ends at last week, not at zero.
  if (!heroIsCurrent && series[series.length - 1]?.start === currentStart) series = series.slice(0, -1);
  const values = series.map((w) => w.avg_steps ?? 0).filter((v) => v > 0);
  if (series.length < 3 || values.length < 2) return null;
  const start = series[0].start;
  const average = values.reduce((sum, v) => sum + v, 0) / values.length;

  const readings: LandformReadings = {
    days: series.length,
    readings: series.flatMap((week, index) =>
      week.avg_steps != null && week.avg_steps > 0
        ? [{ unit: index, figure: thousands(week.avg_steps), unitText: "a day", title: weekRange(week.start, addDaysKey(week.start, 6), true) }]
        : [],
    ),
  };
  return {
    samples: series.flatMap((w, i) => (w.avg_steps != null && w.avg_steps > 0 ? [{ day: i, value: w.avg_steps }] : [])),
    days: series.length,
    average,
    averageLabel: `12-week avg ${thousands(average)} a day`,
    startLabel: monthDay(start),
    endLabel: heroIsCurrent ? "This week" : "Last week",
    readings,
    partialLast: heroIsCurrent && series[series.length - 1]?.start === currentStart,
  };
}
