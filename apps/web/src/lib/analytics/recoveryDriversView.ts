/**
 * Recovery drivers page (flag `RECOVERY_DRIVERS_PAGE=1`, `/recovery/drivers`):
 * for each of the user's own logged factors, how next-day recovery differs
 * when that factor is high vs low, over a selectable 30 / 90 / 180-day window.
 *
 * Pure computation over already-fetched, user-scoped rows: no I/O, no clock
 * (the caller passes `today`), no user id (the caller's readers are the tenant
 * boundary). This is the full-page companion of the `/recovery` card in
 * `recoveryDrivers.ts` and reuses its correlation gates.
 *
 * Pairing — every outcome is a scored recovery on wake day D inside the
 * window. Each factor is taken from what came BEFORE that recovery:
 *   - **Sleep** (duration, Whoop sleep consistency %, bedtime): the session
 *     the recovery was scored from, matched by the recovery's Whoop
 *     `sleep_id`. Only a recovery with no stored sleep_id falls back to the
 *     longest non-nap session on D. A sleep_id that matches no stored session
 *     is unknown, never another session.
 *   - **Strain, workouts, Whoop steps**: the completed Whoop cycle that ended
 *     where the recovery's own cycle (`cycle_id`) began. Whoop starts a cycle
 *     at sleep onset and the `cycles` table keys it by local START day, so
 *     date arithmetic ("the cycle dated D-1") can pick the recovery's own,
 *     still-accumulating cycle whenever bedtime is before midnight. Without
 *     both cycle identities and contiguous timestamps the day is unknown.
 *   - **Apple Health steps, journal tags and mood**: calendar day D-1.
 *   - **HRV, resting HR**: the PREVIOUS morning's recovery (D-1). Same-morning
 *     HRV/RHR are inputs to Whoop's recovery score, so pairing them with D
 *     would only read Whoop's formula back.
 *
 * Statistics, per factor:
 *   - Continuous factors split at the tertile cuts (linear interpolation):
 *     days at or above the upper cut vs at or below the lower cut. Days tied
 *     at a cut stay together, so a group can hold more than a third of days.
 *     Yes/no factors split into yes vs no days.
 *   - Effect = mean recovery of the high/yes group minus the low/no group, in
 *     recovery points, with a 95% interval from Welch's standard error
 *     (normal approximation).
 *   - r = Pearson correlation over every paired day (point-biserial for
 *     yes/no factors).
 *   - "Clear pattern" needs BOTH the correlation gates of the card
 *     (|r| ≥ MIN_ABS_R, t ≥ MIN_T_STAT, sign agrees) AND a group difference
 *     whose 95% interval excludes zero and whose size is ≥ MIN_EFFECT_POINTS.
 *     Day-to-day values are autocorrelated, so even these intervals are
 *     optimistic — the page says so.
 *   - "Not enough data" below MIN_FACTOR_DAYS paired days, MIN_GROUP_DAYS in
 *     either group, or with too little variation to split.
 *
 * Every result is an association in the user's own data, never a cause.
 */
import { shiftDate } from "@/lib/range";
import { linearRegression } from "./bedtime";
import { parseJournalTags } from "./journalTags";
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
/** Most categorical moods turned into factors (the most frequent ones). */
export const MAX_MOODS = 3;
/** Share of logged moods that must be numbers to treat mood as a score. */
const NUMERIC_MOOD_SHARE = 0.8;
/** Gap allowed between a cycle's end and the next cycle's start. */
const CYCLE_JOIN_SLACK_MS = 2 * 3_600_000;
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
 * First date the page must read: two days before the window. The prior
 * cycle of the first recovery can start (and be keyed) on the evening two
 * calendar days earlier; D-1 covers HRV, journal and Apple Health steps.
 */
export function driversReadStart(today: string, windowDays: DriverWindow): string {
  return shiftDate(windowStart(today, windowDays), -2);
}

/** Where a factor comes from, relative to the recovery it is paired with. */
export type FactorTiming = "night" | "cycle" | "day" | "morning";

export type FactorGroup = {
  /** "Higher", "Lower", "Workout logged", … */
  label: string;
  /** Actual value span of the group, e.g. "7.4–8.6 h"; null for yes/no groups. */
  range: string | null;
  /** Mean next-day recovery, in %. */
  mean: number;
  n: number;
};

type FactorBase = {
  key: string;
  label: string;
  timing: FactorTiming;
  kind: "continuous" | "binary";
  /** Days with both the factor and a recovery score (the r sample). */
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
  /** Which step source the steps factor used (one source, never blended). */
  stepsSource: "whoop" | "apple_health" | null;
};

/** Structural row shapes (kept local so this module stays importable from plain unit tests). */
export type RecoveryDriversViewInputs = {
  recovery: ReadonlyArray<{
    date: string;
    recovery_score: number | null;
    hrv: number | null;
    rhr: number | null;
    cycle_id?: number | string | null;
    sleep_id?: string | null;
  }>;
  sleep: ReadonlyArray<{
    sleep_id: string;
    date: string;
    nap: number | boolean | null;
    in_bed_ms: number | null;
    light_ms: number | null;
    deep_ms: number | null;
    rem_ms: number | null;
    consistency: number | null;
    start_local: string | null;
  }>;
  cycles: ReadonlyArray<{
    date: string;
    strain: number | null;
    cycle_id: number | string | null;
    start_utc: string | null;
    end_utc: string | null;
  }>;
  workouts: ReadonlyArray<{ date: string; start_utc?: string | null }>;
  steps: ReadonlyArray<{
    date: string;
    steps: number | null;
    source: "whoop" | "apple_health";
    cycle_id?: number | string | null;
    cycle_end?: string | null;
  }>;
  journal: ReadonlyArray<{ date: string; tags: string | null; mood?: string | null }>;
};

type Sample = { x: number; y: number };

const DATE_RE = /^\d{4}-\d{2}-\d{2}$/;
const validDate = (d: unknown): d is string => typeof d === "string" && DATE_RE.test(d);
const finite = (v: number | null | undefined): v is number =>
  typeof v === "number" && Number.isFinite(v);
const idKey = (v: number | string | null | undefined): string | null =>
  v === null || v === undefined || v === "" ? null : String(v);
const instant = (iso: string | null | undefined): number | null => {
  if (typeof iso !== "string" || !iso) return null;
  const t = Date.parse(iso);
  return Number.isFinite(t) ? t : null;
};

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

type Comparison = Omit<FactorReady, keyof FactorBase | "status" | "high" | "low">;

/** Effect, interval and pattern for two already-split groups. */
function compare(samples: Sample[], hi: number[], lo: number[]): Comparison {
  const effect = mean(hi) - mean(lo);
  const se = Math.sqrt(variance(hi) / hi.length + variance(lo) / lo.length);
  const ciLow = effect - Z95 * se;
  const ciHigh = effect + Z95 * se;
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
    Math.sign(effect) === Math.sign(r) &&
    Math.abs(effect) >= MIN_EFFECT_POINTS &&
    // The displayed group difference must itself exclude zero.
    (ciLow > 0 || ciHigh < 0);
  return {
    effect: round1(effect),
    // Unrounded, so a bound just above zero never displays as zero.
    ciLow,
    ciHigh,
    r: Math.round(r * 100) / 100,
    pattern: clear ? "clear" : "unclear",
    strength: clear ? strength : null,
  };
}

type ContinuousSpec = {
  key: string;
  label: string;
  timing: FactorTiming;
  /** Format one value for a group's range, e.g. 7.62 → "7.6". */
  fmt: (v: number) => string;
  /** Unit appended once after a range ("h", "%"); "" for none. */
  unit: string;
  highLabel?: string;
  lowLabel?: string;
};

function insufficient(base: FactorBase, reason: string): FactorInsufficient {
  return { ...base, status: "insufficient", reason };
}

const tooFewDays = (n: number) => `${n} of ${MIN_FACTOR_DAYS} days needed`;

function spanLabel(xs: number[], spec: ContinuousSpec): string {
  const lo = spec.fmt(Math.min(...xs));
  const hi = spec.fmt(Math.max(...xs));
  const body = lo === hi ? lo : `${lo}–${hi}`;
  return spec.unit ? `${body} ${spec.unit}` : body;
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
  const hiS = samples.filter((s) => s.x >= highCut);
  const loS = samples.filter((s) => s.x <= lowCut);
  if (hiS.length < MIN_GROUP_DAYS || loS.length < MIN_GROUP_DAYS) {
    return insufficient(base, `Too few distinct days to compare (${Math.min(hiS.length, loS.length)} of ${MIN_GROUP_DAYS})`);
  }
  const hi = hiS.map((s) => s.y);
  const lo = loS.map((s) => s.y);
  return {
    ...base,
    status: "ready",
    high: { label: spec.highLabel ?? "Higher", range: spanLabel(hiS.map((s) => s.x), spec), mean: round1(mean(hi)), n: hi.length },
    low: { label: spec.lowLabel ?? "Lower", range: spanLabel(loS.map((s) => s.x), spec), mean: round1(mean(lo)), n: lo.length },
    ...compare(samples, hi, lo),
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
  if (yes.length < MIN_GROUP_DAYS || no.length < MIN_GROUP_DAYS) {
    return insufficient(base, `Too few ${spec.groupNoun} to compare (${Math.min(yes.length, no.length)} of ${MIN_GROUP_DAYS})`);
  }
  return {
    ...base,
    status: "ready",
    high: { label: spec.yesLabel, range: null, mean: round1(mean(yes)), n: yes.length },
    low: { label: spec.noLabel, range: null, mean: round1(mean(no)), n: no.length },
    ...compare(samples, yes, no),
  };
}

/** Case-folded, de-duplicated tags of one journal cell → key ↦ display text. */
function tagMap(raw: string | null | undefined): Map<string, string> {
  const out = new Map<string, string>();
  for (const t of parseJournalTags(raw, /[,;]/)) {
    const key = t.toLowerCase();
    if (!out.has(key)) out.set(key, t);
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

type Cycle = { id: string; start: number; end: number | null; strain: number | null };
type Session = RecoveryDriversViewInputs["sleep"][number];

/** Most frequent keys with at least MIN_GROUP_DAYS days, ties by key. */
function topKeys(days: Map<string, string>[], limit: number): [string, string][] {
  const counts = new Map<string, { display: string; count: number }>();
  for (const m of days) {
    for (const [k, v] of m) {
      const c = counts.get(k);
      if (c) c.count += 1;
      else counts.set(k, { display: v, count: 1 });
    }
  }
  return [...counts.entries()]
    .filter(([, c]) => c.count >= MIN_GROUP_DAYS)
    .sort((a, b) => b[1].count - a[1].count || (a[0] < b[0] ? -1 : 1))
    .slice(0, limit)
    .map(([k, c]) => [k, c.display]);
}

export function computeRecoveryDriversView(
  inputs: RecoveryDriversViewInputs,
  today: string,
  windowDays: DriverWindow,
): RecoveryDriversViewResult {
  const start = windowStart(today, windowDays);
  const readStart = driversReadStart(today, windowDays);
  const inRead = (d: unknown): d is string => validDate(d) && d >= readStart && d <= today;

  // One recovery per date; readers return ascending order, so the last row wins.
  const recoveryByDate = new Map<string, RecoveryDriversViewInputs["recovery"][number]>();
  for (const r of inputs.recovery) if (inRead(r.date)) recoveryByDate.set(r.date, r);

  const sessionsById = new Map<string, Session>();
  const mainSessionByDate = new Map<string, Session>();
  for (const s of inputs.sleep) {
    if (!inRead(s.date) || idKey(s.sleep_id) == null) continue;
    sessionsById.set(String(s.sleep_id), s);
    if (s.nap) continue;
    // Same rule as SLEEP_DEDUP_WHERE: longest in-bed time, sleep_id breaks ties.
    const cur = mainSessionByDate.get(s.date);
    const len = s.in_bed_ms ?? -1;
    const curLen = cur?.in_bed_ms ?? -1;
    if (!cur || len > curLen || (len === curLen && String(s.sleep_id) > String(cur.sleep_id))) {
      mainSessionByDate.set(s.date, s);
    }
  }

  // Merge cycle rows by Whoop id: boundaries from any source (the date-keyed
  // `cycles` table can lose a cycle that shares a start date with the next
  // one), strain only from rows that carry it.
  const cycleById = new Map<string, Cycle>();
  for (const c of inputs.cycles) {
    const id = idKey(c.cycle_id);
    const s = instant(c.start_utc);
    if (!inRead(c.date) || id == null || s == null) continue;
    const cur = cycleById.get(id);
    const strain = finite(c.strain) ? c.strain : null;
    const end = instant(c.end_utc);
    if (cur) {
      if (cur.strain == null) cur.strain = strain;
      if (cur.end == null) cur.end = end;
    } else {
      cycleById.set(id, { id, start: s, end, strain });
    }
  }
  const cycles = [...cycleById.values()].sort((a, b) => a.start - b.start);
  const cycleIndex = new Map(cycles.map((c, i) => [c.id, i]));

  /** The completed cycle that ended where the recovery's own cycle began. */
  function priorCycle(recoveryCycleId: number | string | null | undefined): Cycle | null {
    const id = idKey(recoveryCycleId);
    if (id == null) return null;
    const i = cycleIndex.get(id);
    if (i == null || i === 0) return null;
    const prev = cycles[i - 1];
    if (prev.end == null) return null;
    return Math.abs(cycles[i].start - prev.end) <= CYCLE_JOIN_SLACK_MS ? prev : null;
  }

  const workoutStarts: number[] = [];
  for (const w of inputs.workouts) {
    const t = instant(w.start_utc);
    if (inRead(w.date) && t != null) workoutStarts.push(t);
  }
  workoutStarts.sort((a, b) => a - b);
  // Before the first logged workout we can't tell a rest day from missing data.
  const firstWorkout = workoutStarts[0] ?? null;

  // Steps: the reader resolves one source for the whole history; never blend.
  const stepsSource = inputs.steps.find((s) => inRead(s.date))?.source ?? null;
  const whoopStepsByCycle = new Map<string, number>();
  const appleStepsByDate = new Map<string, number>();
  for (const s of inputs.steps) {
    if (!inRead(s.date) || s.source !== stepsSource || !finite(s.steps)) continue;
    if (s.source === "whoop") {
      const id = idKey(s.cycle_id);
      // A cycle still in progress is a partial count.
      if (id != null && s.cycle_end) whoopStepsByCycle.set(id, s.steps);
    } else {
      appleStepsByDate.set(s.date, s.steps);
    }
  }

  const journalTagsByDate = new Map<string, Map<string, string>>();
  const journalMoodByDate = new Map<string, string>();
  const journalDates = new Set<string>();
  for (const j of inputs.journal) {
    if (!inRead(j.date)) continue;
    journalDates.add(j.date);
    const tags = journalTagsByDate.get(j.date) ?? new Map<string, string>();
    for (const [k, v] of tagMap(j.tags)) if (!tags.has(k)) tags.set(k, v);
    journalTagsByDate.set(j.date, tags);
    const mood = typeof j.mood === "string" ? j.mood.trim() : "";
    if (mood && !journalMoodByDate.has(j.date)) journalMoodByDate.set(j.date, mood);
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
  const steps: Sample[] = [];
  const journalPaired: { tags: Map<string, string>; y: number }[] = [];
  const moodPaired: { mood: string; y: number }[] = [];

  for (const date of outcomeDates) {
    const rec = recoveryByDate.get(date)!;
    const y = rec.recovery_score as number;
    const prev = shiftDate(date, -1);

    const sleepId = idKey(rec.sleep_id);
    const s = sleepId != null ? sessionsById.get(sleepId) : mainSessionByDate.get(date);
    if (s) {
      if (finite(s.light_ms) && finite(s.deep_ms) && finite(s.rem_ms)) {
        const total = s.light_ms + s.deep_ms + s.rem_ms;
        if (total > 0) sleepHours.push({ x: total / 3_600_000, y });
      }
      if (finite(s.consistency)) consistency.push({ x: s.consistency, y });
      const bt = parseBedtimeHour(s.start_local);
      if (bt != null) bedtime.push({ x: bt, y });
    }

    const pc = priorCycle(rec.cycle_id);
    if (pc) {
      if (pc.strain != null) priorStrain.push({ x: pc.strain, y });
      const pcEnd = pc.end as number;
      if (firstWorkout != null && pcEnd > firstWorkout) {
        const had = workoutStarts.some((t) => t >= pc.start && t < pcEnd);
        workoutDay.push({ x: had ? 1 : 0, y });
      }
      if (stepsSource === "whoop") {
        const n = whoopStepsByCycle.get(pc.id);
        if (n != null) steps.push({ x: n, y });
      }
    }
    if (stepsSource === "apple_health") {
      const n = appleStepsByDate.get(prev);
      if (n != null) steps.push({ x: n, y });
    }

    const prevRec = recoveryByDate.get(prev);
    if (prevRec && finite(prevRec.hrv) && prevRec.hrv > 0) priorHrv.push({ x: prevRec.hrv, y });
    if (prevRec && finite(prevRec.rhr) && prevRec.rhr > 0) priorRhr.push({ x: prevRec.rhr, y });

    if (journalDates.has(prev)) journalPaired.push({ tags: journalTagsByDate.get(prev)!, y });
    const mood = journalMoodByDate.get(prev);
    if (mood) moodPaired.push({ mood, y });
  }

  const factors: FactorResult[] = [
    continuousFactor(
      { key: "sleep_duration", label: "Sleep duration", timing: "night", fmt: (v) => v.toFixed(1), unit: "h asleep" },
      sleepHours,
    ),
    continuousFactor(
      { key: "sleep_consistency", label: "Sleep consistency", timing: "night", fmt: (v) => `${Math.round(v)}`, unit: "%" },
      consistency,
    ),
    continuousFactor(
      {
        key: "bedtime",
        label: "Bedtime",
        timing: "night",
        fmt: bedtimeClock,
        unit: "",
        highLabel: "Later",
        lowLabel: "Earlier",
      },
      bedtime,
    ),
    continuousFactor(
      { key: "prior_strain", label: "Strain", timing: "cycle", fmt: (v) => v.toFixed(1), unit: "" },
      priorStrain,
    ),
    binaryFactor(
      {
        key: "workout_day",
        label: "Workout vs rest day",
        timing: "cycle",
        yesLabel: "Workout logged",
        noLabel: "No workout",
        groupNoun: "workout or rest days",
      },
      workoutDay,
    ),
    continuousFactor(
      {
        key: "steps",
        label: stepsSource === "apple_health" ? "Steps (Apple Health)" : stepsSource === "whoop" ? "Steps (Whoop)" : "Steps",
        timing: stepsSource === "apple_health" ? "day" : "cycle",
        fmt: (v) => Math.round(v).toLocaleString("en-US"),
        unit: "steps",
      },
      steps,
    ),
    continuousFactor(
      { key: "prior_hrv", label: "HRV", timing: "morning", fmt: (v) => `${Math.round(v)}`, unit: "ms" },
      priorHrv,
    ),
    continuousFactor(
      { key: "prior_rhr", label: "Resting heart rate", timing: "morning", fmt: (v) => `${Math.round(v)}`, unit: "bpm" },
      priorRhr,
    ),
  ];

  // Mood: a numeric score when (nearly) every logged mood is a number,
  // otherwise each frequent mood word vs the other mood-logged days. A day
  // with no mood logged is unknown, not "other".
  const numeric = moodPaired.filter((m) => Number.isFinite(Number(m.mood)));
  if (moodPaired.length > 0 && numeric.length >= NUMERIC_MOOD_SHARE * moodPaired.length) {
    factors.push(
      continuousFactor(
        { key: "mood", label: "Journal mood", timing: "day", fmt: (v) => `${round1(v)}`, unit: "" },
        numeric.map((m) => ({ x: Number(m.mood), y: m.y })),
      ),
    );
  } else {
    const moodMaps = moodPaired.map((m) => new Map([[m.mood.toLowerCase(), m.mood]]));
    const moods = topKeys(moodMaps, MAX_MOODS);
    if (moods.length === 0) {
      factors.push(
        insufficient(
          { key: "mood", label: "Journal mood", timing: "day", kind: "binary", n: moodPaired.length },
          moodPaired.length === 0
            ? "No mood logged in the journal"
            : `No mood logged on ${MIN_GROUP_DAYS}+ days`,
        ),
      );
    }
    for (const [key, display] of moods) {
      factors.push(
        binaryFactor(
          {
            key: `mood:${key}`,
            label: `Mood: ${display}`,
            timing: "day",
            yesLabel: `Mood “${display}”`,
            noLabel: "Other logged moods",
            groupNoun: "days with and without that mood",
          },
          moodPaired.map((m) => ({ x: m.mood.toLowerCase() === key ? 1 : 0, y: m.y })),
        ),
      );
    }
  }

  // Journal tags: tagged journal days vs untagged journal days. A day with
  // no entry at all is unknown, not "without".
  for (const [key, display] of topKeys(journalPaired.map((j) => j.tags), MAX_JOURNAL_TAGS)) {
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
        journalPaired.map(({ tags, y }) => ({ x: tags.has(key) ? 1 : 0, y })),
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
    journalDays: journalDates.size,
    stepsSource,
  };
}
