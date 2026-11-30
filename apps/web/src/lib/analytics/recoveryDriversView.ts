/**
 * Recovery drivers page (flag `RECOVERY_DRIVERS_PAGE=1`, `/recovery/drivers`):
 * for each of the user's own logged factors, how next-day recovery differs
 * when that factor is high vs low, over a selectable 30 / 90 / 180-day window.
 *
 * Pure computation over already-fetched, user-scoped rows: no I/O, no clock
 * (the caller passes `today`), no user id (the caller's readers are the tenant
 * boundary). This is the full-page companion of the `/recovery` card in
 * `recoveryDrivers.ts` and shares its significance thresholds, so the two
 * never disagree about what counts as a clear pattern.
 *
 * Pairing — every outcome is the recovery score on a wake day D inside the
 * window (all dates are local YYYY-MM-DD strings, shifted with UTC arithmetic
 * so DST never adds or drops a day):
 *   - Sleep factors use the night that ENDED on D (`sleep.date` is the wake
 *     day, issue #440): sleep duration, Whoop's sleep consistency %, bedtime.
 *   - Day factors use D-1 (`cycles.date` / `workouts.date` / `journal.date`
 *     are the local start day): strain, workout vs rest day, journal tags.
 *   - HRV and resting HR use the PREVIOUS morning's recovery row (D-1).
 *     Same-morning HRV/RHR are inputs to Whoop's recovery score itself, so
 *     pairing them with D would only read Whoop's formula back.
 *
 * Statistics, per factor:
 *   - Continuous factors are split into top and bottom thirds (tertile cuts,
 *     linear interpolation); yes/no factors into yes vs no days.
 *   - Effect = mean recovery of the high/yes group minus the low/no group, in
 *     recovery points, with a 95% interval from Welch's standard error
 *     (normal approximation).
 *   - r = Pearson correlation between the factor and recovery (point-biserial
 *     for yes/no factors).
 *   - "Clear pattern" only when it clears the card's gates: |r| ≥ MIN_ABS_R,
 *     t ≥ MIN_T_STAT, |effect| ≥ MIN_EFFECT_POINTS and effect and r agree in
 *     sign. Day-to-day values are autocorrelated, so even these intervals are
 *     optimistic — the page says so.
 *   - "Not enough data" below MIN_FACTOR_DAYS paired days or MIN_GROUP_DAYS
 *     in either group.
 *
 * Every result is an association in the user's own data, never a cause.
 */
import type { JournalRow } from "@/lib/db/journal";
import type { RecoveryRow } from "@/lib/db/recovery";
import type { SleepRow } from "@/lib/db/sleep";
import type { CycleRow } from "@/lib/db/strain";
import type { WorkoutRow } from "@/lib/db/workouts";
import { shiftDate } from "@/lib/range";
import { linearRegression } from "./bedtime";
import {
  MIN_EFFECT_POINTS,
  MIN_T_STAT,
  parseBedtimeHour,
  strengthLabel,
  type Strength,
} from "./recoveryDrivers";
import { percentile } from "./recoveryOutlook";

export const DRIVER_WINDOWS = [30, 90, 180] as const;
export type DriverWindow = (typeof DRIVER_WINDOWS)[number];
export const DEFAULT_DRIVER_WINDOW: DriverWindow = 90;

/** Paired days a factor needs before its comparison is shown. */
export const MIN_FACTOR_DAYS = 20;
/** Days each compared group (high vs low, yes vs no) needs. */
export const MIN_GROUP_DAYS = 6;
/** Most journal tags turned into factors (the most frequent ones). */
export const MAX_JOURNAL_TAGS = 6;
/** z for the 95% interval on the effect. */
const Z95 = 1.96;

export function parseDriverWindow(raw: string | undefined): DriverWindow {
  const n = Number(raw);
  return (DRIVER_WINDOWS as readonly number[]).includes(n)
    ? (n as DriverWindow)
    : DEFAULT_DRIVER_WINDOW;
}

/** First recovery date the window scores (inclusive). */
export function windowStart(today: string, windowDays: DriverWindow): string {
  return shiftDate(today, -(windowDays - 1));
}

/**
 * First date the page must read: one day before the window so the earliest
 * recovery can pair with its prior day's strain, workouts, journal and HRV.
 */
export function driversReadStart(today: string, windowDays: DriverWindow): string {
  return shiftDate(today, -windowDays);
}

export type FactorTiming = "night" | "day" | "morning";

export type FactorGroup = {
  /** e.g. "7.8 h or more", "Workout day". */
  label: string;
  /** Mean next-day recovery, in %. */
  mean: number;
  n: number;
};

type FactorBase = {
  key: string;
  label: string;
  /** Which day the factor comes from, relative to the recovery it is paired with. */
  timing: FactorTiming;
  kind: "continuous" | "binary";
  /** Days that had both the factor and a recovery score. */
  n: number;
};

export type FactorReady = FactorBase & {
  status: "ready";
  high: FactorGroup;
  low: FactorGroup;
  /** high − low, recovery points. */
  effect: number;
  ciLow: number;
  ciHigh: number;
  /** Pearson (or point-biserial) r; 0 when either series is constant. */
  r: number;
  pattern: "clear" | "unclear";
  /** weak / moderate / strong — present only for a clear pattern. */
  strength: Strength | null;
};

export type FactorInsufficient = FactorBase & {
  status: "insufficient";
  /** Plain-language reason, e.g. "12 of 20 days needed". */
  reason: string;
};

export type FactorResult = FactorReady | FactorInsufficient;

export type RecoveryDriversViewResult = {
  today: string;
  windowDays: DriverWindow;
  start: string;
  /** Scored recovery days in the window (the outcome sample). */
  recoveryDays: number;
  /** False when the window has fewer than MIN_FACTOR_DAYS scored recoveries. */
  enough: boolean;
  /** Ranked: clear patterns by |effect|, then unclear by |effect|, then not-enough-data. */
  factors: FactorResult[];
  /** Days in the read range that have a journal entry at all. */
  journalDays: number;
};

export type RecoveryDriversViewInputs = {
  recovery: ReadonlyArray<Pick<RecoveryRow, "date" | "recovery_score" | "hrv" | "rhr">>;
  sleep: ReadonlyArray<
    Pick<SleepRow, "date" | "light_ms" | "deep_ms" | "rem_ms" | "consistency" | "start_local">
  >;
  cycles: ReadonlyArray<Pick<CycleRow, "date" | "strain">>;
  workouts: ReadonlyArray<Pick<WorkoutRow, "date">>;
  journal: ReadonlyArray<Pick<JournalRow, "date" | "tags">>;
};

type Sample = { x: number; y: number };

const DATE_RE = /^\d{4}-\d{2}-\d{2}$/;
const validDate = (d: unknown): d is string => typeof d === "string" && DATE_RE.test(d);
const finite = (v: number | null | undefined): v is number =>
  typeof v === "number" && Number.isFinite(v);

const mean = (xs: number[]) => xs.reduce((a, b) => a + b, 0) / xs.length;
const round1 = (v: number) => Math.round(v * 10) / 10;

/** Unbiased sample variance; 0 for fewer than two values. */
function variance(xs: number[]): number {
  if (xs.length < 2) return 0;
  const m = mean(xs);
  return xs.reduce((a, x) => a + (x - m) ** 2, 0) / (xs.length - 1);
}

/** Anchored bedtime hour (0 = 18:00) → "HH:MM" local clock time. */
export function bedtimeClock(anchored: number): string {
  const totalMin = Math.round(((anchored + 18) % 24) * 60) % (24 * 60);
  const h = Math.floor(totalMin / 60);
  const m = totalMin % 60;
  return `${String(h).padStart(2, "0")}:${String(m).padStart(2, "0")}`;
}

type Gate = Omit<FactorReady, keyof FactorBase | "status" | "high" | "low"> | null;

/** Effect, interval and pattern for two already-split groups. */
function compare(samples: Sample[], hi: number[], lo: number[]): Gate {
  if (hi.length < MIN_GROUP_DAYS || lo.length < MIN_GROUP_DAYS) return null;
  const effect = mean(hi) - mean(lo);
  const se = Math.sqrt(variance(hi) / hi.length + variance(lo) / lo.length);
  const reg = linearRegression(samples);
  const r = reg?.correlation ?? 0;
  const n = samples.length;
  const absR = Math.abs(r);
  const t = absR >= 1 ? Infinity : (absR * Math.sqrt(n - 2)) / Math.sqrt(1 - r * r);
  const strength = strengthLabel(absR);
  const clear =
    reg != null &&
    strength != null &&
    t >= MIN_T_STAT &&
    Math.abs(effect) >= MIN_EFFECT_POINTS &&
    Math.sign(effect) === Math.sign(r);
  return {
    effect: round1(effect),
    ciLow: round1(effect - Z95 * se),
    ciHigh: round1(effect + Z95 * se),
    r: Math.round(r * 100) / 100,
    pattern: clear ? "clear" : "unclear",
    strength: clear ? strength : null,
  };
}

type ContinuousSpec = {
  key: string;
  label: string;
  timing: FactorTiming;
  /** Threshold text: highLabel("7.8 h") → "7.8 h or more". */
  fmt: (v: number) => string;
  highLabel: (t: string) => string;
  lowLabel: (t: string) => string;
};

function insufficient(base: FactorBase, reason: string): FactorInsufficient {
  return { ...base, status: "insufficient", reason };
}

function tooFewDays(n: number): string {
  return `${n} of ${MIN_FACTOR_DAYS} days needed`;
}

function continuousFactor(spec: ContinuousSpec, samples: Sample[]): FactorResult {
  const base: FactorBase = {
    key: spec.key,
    label: spec.label,
    timing: spec.timing,
    kind: "continuous",
    n: samples.length,
  };
  if (samples.length < MIN_FACTOR_DAYS) return insufficient(base, tooFewDays(samples.length));
  const xs = samples.map((s) => s.x).sort((a, b) => a - b);
  const lowCut = percentile(xs, 1 / 3);
  const highCut = percentile(xs, 2 / 3);
  // Equal cuts (heavily tied data) would put the same days in both groups.
  if (!(highCut > lowCut)) return insufficient(base, "Too little variation to split into high and low days");
  const hi = samples.filter((s) => s.x >= highCut).map((s) => s.y);
  const lo = samples.filter((s) => s.x <= lowCut).map((s) => s.y);
  const g = compare(samples, hi, lo);
  if (!g) {
    return insufficient(base, `Too few distinct days to compare (${Math.min(hi.length, lo.length)} of ${MIN_GROUP_DAYS})`);
  }
  return {
    ...base,
    status: "ready",
    high: { label: spec.highLabel(spec.fmt(highCut)), mean: round1(mean(hi)), n: hi.length },
    low: { label: spec.lowLabel(spec.fmt(lowCut)), mean: round1(mean(lo)), n: lo.length },
    ...g,
  };
}

type BinarySpec = {
  key: string;
  label: string;
  timing: FactorTiming;
  yesLabel: string;
  noLabel: string;
  groupNoun: string;
};

function binaryFactor(spec: BinarySpec, samples: Sample[]): FactorResult {
  const base: FactorBase = {
    key: spec.key,
    label: spec.label,
    timing: spec.timing,
    kind: "binary",
    n: samples.length,
  };
  if (samples.length < MIN_FACTOR_DAYS) return insufficient(base, tooFewDays(samples.length));
  const yes = samples.filter((s) => s.x === 1).map((s) => s.y);
  const no = samples.filter((s) => s.x === 0).map((s) => s.y);
  const g = compare(samples, yes, no);
  if (!g) {
    return insufficient(base, `Too few ${spec.groupNoun} to compare (${Math.min(yes.length, no.length)} of ${MIN_GROUP_DAYS})`);
  }
  return {
    ...base,
    status: "ready",
    high: { label: spec.yesLabel, mean: round1(mean(yes)), n: yes.length },
    low: { label: spec.noLabel, mean: round1(mean(no)), n: no.length },
    ...g,
  };
}

/** Comma/semicolon-separated tags → trimmed, de-duplicated, case-folded keys. */
function parseTags(raw: string | null | undefined): Map<string, string> {
  const out = new Map<string, string>();
  if (typeof raw !== "string") return out;
  for (const part of raw.split(/[,;]/)) {
    const display = part.trim();
    if (!display) continue;
    const key = display.toLowerCase();
    if (!out.has(key)) out.set(key, display);
  }
  return out;
}

function rank(a: FactorResult, b: FactorResult): number {
  const tier = (f: FactorResult) => (f.status === "insufficient" ? 2 : f.pattern === "clear" ? 0 : 1);
  const d = tier(a) - tier(b);
  if (d !== 0) return d;
  if (a.status === "ready" && b.status === "ready") return Math.abs(b.effect) - Math.abs(a.effect);
  return 0; // insufficient keeps definition order (Array.prototype.sort is stable)
}

export function computeRecoveryDriversView(
  inputs: RecoveryDriversViewInputs,
  today: string,
  windowDays: DriverWindow,
): RecoveryDriversViewResult {
  const start = windowStart(today, windowDays);
  const readStart = driversReadStart(today, windowDays);
  const inRead = (d: unknown): d is string => validDate(d) && d >= readStart && d <= today;

  // One row per date; the readers return ascending order, so the last row wins.
  const recoveryByDate = new Map<string, RecoveryDriversViewInputs["recovery"][number]>();
  for (const r of inputs.recovery) if (inRead(r.date)) recoveryByDate.set(r.date, r);
  const sleepByDate = new Map<string, RecoveryDriversViewInputs["sleep"][number]>();
  for (const s of inputs.sleep) if (inRead(s.date)) sleepByDate.set(s.date, s);
  const strainByDate = new Map<string, number>();
  for (const c of inputs.cycles) if (inRead(c.date) && finite(c.strain)) strainByDate.set(c.date, c.strain);
  const workoutDates = new Set<string>();
  for (const w of inputs.workouts) if (inRead(w.date)) workoutDates.add(w.date);
  // Before the first logged workout we can't tell a rest day from missing data.
  const firstWorkout = [...workoutDates].sort()[0] ?? null;

  const journalByDate = new Map<string, Map<string, string>>();
  for (const j of inputs.journal) {
    if (!inRead(j.date)) continue;
    const tags = journalByDate.get(j.date) ?? new Map<string, string>();
    for (const [k, v] of parseTags(j.tags)) if (!tags.has(k)) tags.set(k, v);
    journalByDate.set(j.date, tags);
  }

  const outcomeDates = [...recoveryByDate.entries()]
    .filter(([d, r]) => d >= start && finite(r.recovery_score))
    .map(([d]) => d)
    .sort();

  const sleepHours: Sample[] = [];
  const consistency: Sample[] = [];
  const bedtime: Sample[] = [];
  const priorStrain: Sample[] = [];
  const priorHrv: Sample[] = [];
  const priorRhr: Sample[] = [];
  const workoutDay: Sample[] = [];
  const journalDaysPaired: { tags: Map<string, string>; y: number }[] = [];

  for (const date of outcomeDates) {
    const y = recoveryByDate.get(date)!.recovery_score as number;
    const prev = shiftDate(date, -1);

    const s = sleepByDate.get(date);
    if (s) {
      if (finite(s.light_ms) && finite(s.deep_ms) && finite(s.rem_ms)) {
        const total = s.light_ms + s.deep_ms + s.rem_ms;
        if (total > 0) sleepHours.push({ x: total / 3_600_000, y });
      }
      if (finite(s.consistency)) consistency.push({ x: s.consistency, y });
      const bt = parseBedtimeHour(s.start_local);
      if (bt != null) bedtime.push({ x: bt, y });
    }

    const strain = strainByDate.get(prev);
    if (strain != null) priorStrain.push({ x: strain, y });

    const prevRec = recoveryByDate.get(prev);
    if (prevRec && finite(prevRec.hrv) && prevRec.hrv > 0) priorHrv.push({ x: prevRec.hrv, y });
    if (prevRec && finite(prevRec.rhr) && prevRec.rhr > 0) priorRhr.push({ x: prevRec.rhr, y });

    // A rest day needs the band worn (a cycle) and to fall inside the workout span.
    if (strainByDate.has(prev) && firstWorkout != null && prev >= firstWorkout) {
      workoutDay.push({ x: workoutDates.has(prev) ? 1 : 0, y });
    }

    const tags = journalByDate.get(prev);
    if (tags) journalDaysPaired.push({ tags, y });
  }

  const factors: FactorResult[] = [
    continuousFactor(
      {
        key: "sleep_duration",
        label: "Sleep duration",
        timing: "night",
        fmt: (v) => `${v.toFixed(1)} h`,
        highLabel: (t) => `${t} or more asleep`,
        lowLabel: (t) => `${t} or less asleep`,
      },
      sleepHours,
    ),
    continuousFactor(
      {
        key: "sleep_consistency",
        label: "Sleep consistency",
        timing: "night",
        fmt: (v) => `${Math.round(v)}%`,
        highLabel: (t) => `Consistency ${t} or higher`,
        lowLabel: (t) => `Consistency ${t} or lower`,
      },
      consistency,
    ),
    continuousFactor(
      {
        key: "bedtime",
        label: "Bedtime",
        timing: "night",
        fmt: bedtimeClock,
        highLabel: (t) => `In bed at ${t} or later`,
        lowLabel: (t) => `In bed at ${t} or earlier`,
      },
      bedtime,
    ),
    continuousFactor(
      {
        key: "prior_strain",
        label: "Day strain",
        timing: "day",
        fmt: (v) => v.toFixed(1),
        highLabel: (t) => `Strain ${t} or more`,
        lowLabel: (t) => `Strain ${t} or less`,
      },
      priorStrain,
    ),
    binaryFactor(
      {
        key: "workout_day",
        label: "Workout vs rest day",
        timing: "day",
        yesLabel: "Workout logged",
        noLabel: "No workout",
        groupNoun: "workout or rest days",
      },
      workoutDay,
    ),
    continuousFactor(
      {
        key: "prior_hrv",
        label: "HRV",
        timing: "morning",
        fmt: (v) => `${Math.round(v)} ms`,
        highLabel: (t) => `HRV ${t} or more`,
        lowLabel: (t) => `HRV ${t} or less`,
      },
      priorHrv,
    ),
    continuousFactor(
      {
        key: "prior_rhr",
        label: "Resting heart rate",
        timing: "morning",
        fmt: (v) => `${Math.round(v)} bpm`,
        highLabel: (t) => `RHR ${t} or more`,
        lowLabel: (t) => `RHR ${t} or less`,
      },
      priorRhr,
    ),
  ];

  // Journal tags: compare journal days WITH the tag against journal days
  // WITHOUT it. A day with no entry at all is unknown, not "without".
  const tagCounts = new Map<string, { display: string; count: number }>();
  for (const { tags } of journalDaysPaired) {
    for (const [k, v] of tags) {
      const c = tagCounts.get(k);
      if (c) c.count += 1;
      else tagCounts.set(k, { display: v, count: 1 });
    }
  }
  const topTags = [...tagCounts.entries()]
    .filter(([, c]) => c.count >= MIN_GROUP_DAYS)
    .sort((a, b) => b[1].count - a[1].count || (a[0] < b[0] ? -1 : 1))
    .slice(0, MAX_JOURNAL_TAGS);
  for (const [key, { display }] of topTags) {
    factors.push(
      binaryFactor(
        {
          key: `tag:${key}`,
          label: `Journal: ${display}`,
          timing: "day",
          yesLabel: `Tagged “${display}”`,
          noLabel: "Journal day without it",
          groupNoun: "tagged or untagged journal days",
        },
        journalDaysPaired.map(({ tags, y }) => ({ x: tags.has(key) ? 1 : 0, y })),
      ),
    );
  }

  return {
    today,
    windowDays,
    start,
    recoveryDays: outcomeDates.length,
    enough: outcomeDates.length >= MIN_FACTOR_DAYS,
    factors: factors.sort(rank),
    journalDays: journalByDate.size,
  };
}
