import "server-only";
import type { DB } from "@/lib/db/connection";
import { parseHrSeries } from "@/lib/analytics/workoutMetrics";

// Coach's own scores for a main device that is not a Whoop: an Apple Watch
// (Apple Health) or a Garmin.
//
// Neither has Whoop's recovery, strain or sleep performance, so Coach
// calculates them from the device's raw measurements, with the same formulas
// for both, on Whoop's scales so every screen and the Coach read them
// unchanged. They are Coach's estimates, not Whoop's algorithm: the UI notes
// "Calculated by Coach from Apple Health." (or "from Garmin.") and the Coach
// prompt says so. Each score compares the person with their own history, never
// with population norms. Garmin's own Body Battery, Sleep Score and sleep need
// are not these scores; they stay in the rows' `raw`. See
// docs/decisions/2026-12-10-garmin-scores-are-calculated-by-coach.md.
//
//   Strain 0–21     Heart-rate load of the day's workouts (Banister TRIMP from
//                   the workout's heart-rate series, or average HR × duration)
//                   plus everyday activity from active calories, mapped onto
//                   0–21 with a saturating curve.
//   Sleep need      8 h, plus half of last night's shortfall below 8 h (at
//                   most 1 h), plus up to 45 min after a strain above 8.
//   Sleep perf. %   Time asleep (light + deep + REM) over sleep need, ≤ 100.
//   Consistency %   How far bed and wake times sit from the previous four
//                   nights' averages: 100 when identical, 0 at two hours.
//   Recovery 1–99   HRV (higher is better) and resting HR (lower is better)
//                   against their own trailing 30 days as z-scores, through a
//                   normal CDF so a typical day reads 50, then 80% that and 20%
//                   sleep performance. Needs four earlier days of a metric.

const MIN_MS = 60_000;
const HOUR_MS = 60 * MIN_MS;
const DAY_MS = 24 * HOUR_MS;
const KJ_PER_KCAL = 4.184;

export const BASE_SLEEP_NEED_MS = 8 * HOUR_MS;
const MAX_DEBT_NEED_MS = HOUR_MS;
const MAX_STRAIN_NEED_MS = 45 * MIN_MS;
/** Strain above this adds sleep need, linearly up to the 21 ceiling. */
const STRAIN_NEED_FLOOR = 8;

export const BASELINE_DAYS = 30;
export const MIN_BASELINE_DAYS = 4;
const CONSISTENCY_NIGHTS = 4;
const MIN_CONSISTENCY_NIGHTS = 2;
/** Average bed/wake deviation, in minutes, that reads as 0% consistency. */
const CONSISTENCY_ZERO_MIN = 120;

/** TRIMP at which strain reaches 21 × (1 − 1/e) ≈ 13.3, a solid hour's run. */
const STRAIN_SCALE = 107;
/** TRIMP per active calorie outside workouts: walking and chores are light. */
const EVERYDAY_TRIMP_PER_KCAL = 0.08;
const DEFAULT_MAX_HR = 190;
const DEFAULT_REST_HR = 60;

/** Floors keep a very steady baseline from turning a small change into an extreme score. */
const MIN_LN_HRV_SD = 0.08;
const MIN_RHR_SD = 2;

const clamp = (x: number, lo: number, hi: number) => Math.min(hi, Math.max(lo, x));
const round1 = (x: number) => Math.round(x * 10) / 10;

export function addDays(date: string, days: number): string {
  return new Date(Date.parse(`${date}T00:00:00Z`) + days * DAY_MS).toISOString().slice(0, 10);
}

function mean(xs: readonly number[]): number {
  return xs.reduce((a, b) => a + b, 0) / xs.length;
}

function sd(xs: readonly number[]): number {
  const m = mean(xs);
  return Math.sqrt(xs.reduce((a, b) => a + (b - m) ** 2, 0) / xs.length);
}

/** Standard normal CDF (Abramowitz & Stegun 7.1.26, |error| < 1.5e-7). */
export function normalCdf(z: number): number {
  const x = Math.abs(z) / Math.SQRT2;
  const t = 1 / (1 + 0.3275911 * x);
  const poly = t * (0.254829592 + t * (-0.284496736 + t * (1.421413741 + t * (-1.453152027 + t * 1.061405429))));
  const erf = 1 - poly * Math.exp(-x * x);
  return z >= 0 ? 0.5 * (1 + erf) : 0.5 * (1 - erf);
}

/** Banister TRIMP for `minutes` at heart rate `hr`. */
export function trimp(minutes: number, hr: number, restHr: number, maxHr: number): number {
  const reserve = maxHr - restHr;
  if (!(minutes > 0) || !(reserve > 0)) return 0;
  const x = clamp((hr - restHr) / reserve, 0, 1);
  return minutes * x * 0.64 * Math.exp(1.92 * x);
}

export type WorkoutLoadInput = {
  duration_sec: number | null;
  avg_hr: number | null;
  kilojoule: number | null;
  /** JSON {interval_sec, start_offset_sec, bpm[]}, or null. */
  hr_series: string | null;
};

/** Heart-rate load of one workout, or null when it carries no heart rate. */
export function workoutTrimp(w: WorkoutLoadInput, restHr: number, maxHr: number): number | null {
  if (w.hr_series) {
    let series = null;
    try {
      series = parseHrSeries(JSON.parse(w.hr_series));
    } catch {
      series = null;
    }
    if (series) {
      const minutes = series.interval_sec / 60;
      let load = 0;
      let samples = 0;
      for (const bpm of series.bpm) {
        if (bpm === null) continue;
        load += trimp(minutes, bpm, restHr, maxHr);
        samples += 1;
      }
      if (samples > 0) return load;
    }
  }
  if (w.avg_hr && w.duration_sec) return trimp(w.duration_sec / 60, w.avg_hr, restHr, maxHr);
  return null;
}

/** Day strain on 0–21, or null with no active energy and no heart-rate-bearing workout. */
export function dayStrain(input: {
  activeKcal: number | null;
  workouts: readonly WorkoutLoadInput[];
  restHr: number;
  maxHr: number;
}): number | null {
  let load = 0;
  let measured = input.activeKcal !== null;
  let workoutKcal = 0;
  for (const w of input.workouts) {
    const t = workoutTrimp(w, input.restHr, input.maxHr);
    if (t !== null) {
      load += t;
      measured = true;
    }
    workoutKcal += (w.kilojoule ?? 0) / KJ_PER_KCAL;
  }
  if (!measured) return null;
  // Active energy already includes the workouts' calories; count only the rest.
  load += Math.max(0, (input.activeKcal ?? 0) - workoutKcal) * EVERYDAY_TRIMP_PER_KCAL;
  return round1(21 * (1 - Math.exp(-load / STRAIN_SCALE)));
}

export type SleepNeed = {
  need_ms: number;
  from_baseline_ms: number;
  from_debt_ms: number;
  from_strain_ms: number;
  from_nap_ms: number;
};

/** Tonight's need from last night's sleep (debt) and yesterday's strain. */
export function sleepNeed(prevAsleepMs: number | null, prevStrain: number | null): SleepNeed {
  const debt = prevAsleepMs === null ? 0 : Math.min(MAX_DEBT_NEED_MS, 0.5 * Math.max(0, BASE_SLEEP_NEED_MS - prevAsleepMs));
  const strain = prevStrain === null
    ? 0
    : (clamp(prevStrain - STRAIN_NEED_FLOOR, 0, 21 - STRAIN_NEED_FLOOR) / (21 - STRAIN_NEED_FLOOR)) * MAX_STRAIN_NEED_MS;
  const from_debt_ms = Math.round(debt);
  const from_strain_ms = Math.round(strain);
  return {
    need_ms: BASE_SLEEP_NEED_MS + from_debt_ms + from_strain_ms,
    from_baseline_ms: BASE_SLEEP_NEED_MS,
    from_debt_ms,
    from_strain_ms,
    from_nap_ms: 0,
  };
}

export function sleepPerformance(asleepMs: number, needMs: number): number | null {
  if (!(needMs > 0) || !(asleepMs >= 0)) return null;
  return Math.round(Math.min(100, (asleepMs / needMs) * 100));
}

function clockMinutes(local: string | null): number | null {
  const m = local?.match(/T(\d{2}):(\d{2})/);
  return m ? Number(m[1]) * 60 + Number(m[2]) : null;
}

type NightTimes = { start_local: string | null; end_local: string | null };

/** Bedtimes as minutes after noon so 23:30 and 00:30 sit an hour apart, not 23. */
function bedAndWake(n: NightTimes): { bed: number; wake: number } | null {
  const start = clockMinutes(n.start_local);
  const end = clockMinutes(n.end_local);
  if (start === null || end === null) return null;
  return { bed: (start + 720) % 1440, wake: end };
}

/** Consistency % against up to the four previous nights; null with fewer than two. */
export function sleepConsistency(night: NightTimes, previous: readonly NightTimes[]): number | null {
  const tonight = bedAndWake(night);
  if (!tonight) return null;
  const prior = previous.map(bedAndWake).filter((p): p is { bed: number; wake: number } => p !== null);
  if (prior.length < MIN_CONSISTENCY_NIGHTS) return null;
  const deviation =
    (Math.abs(tonight.bed - mean(prior.map((p) => p.bed))) + Math.abs(tonight.wake - mean(prior.map((p) => p.wake)))) / 2;
  return Math.round(clamp(100 - (deviation * 100) / CONSISTENCY_ZERO_MIN, 0, 100));
}

/** Recovery 1–99 from HRV and resting HR against the user's own baseline, or null while calibrating. */
export function recoveryScore(input: {
  hrv: number | null;
  rhr: number | null;
  hrvBaseline: readonly number[];
  rhrBaseline: readonly number[];
  sleepPerformance: number | null;
}): number | null {
  let zHrv: number | null = null;
  let zRhr: number | null = null;
  const hrvBase = input.hrvBaseline.filter((v) => v > 0).map(Math.log);
  if (input.hrv !== null && input.hrv > 0 && hrvBase.length >= MIN_BASELINE_DAYS) {
    zHrv = (Math.log(input.hrv) - mean(hrvBase)) / Math.max(sd(hrvBase), MIN_LN_HRV_SD);
  }
  const rhrBase = input.rhrBaseline.filter((v) => v > 0);
  if (input.rhr !== null && input.rhr > 0 && rhrBase.length >= MIN_BASELINE_DAYS) {
    zRhr = (input.rhr - mean(rhrBase)) / Math.max(sd(rhrBase), MIN_RHR_SD);
  }
  if (zHrv === null && zRhr === null) return null;
  const physio = zHrv !== null && zRhr !== null ? 0.65 * zHrv - 0.35 * zRhr : zHrv ?? -(zRhr as number);
  let score = 100 * normalCdf(clamp(physio, -3, 3));
  if (input.sleepPerformance !== null) score = 0.8 * score + 0.2 * input.sleepPerformance;
  return Math.round(clamp(score, 1, 99));
}

type RecoveryRow = { date: string; hrv: number | null; rhr: number | null };
type CycleRow = { date: string; kilojoule: number | null; strain: number | null };
type SleepRow = {
  sleep_id: string;
  date: string;
  light_ms: number | null;
  deep_ms: number | null;
  rem_ms: number | null;
  start_local: string | null;
  end_local: string | null;
};
type WorkoutRow = WorkoutLoadInput & { date: string };

const asleepMs = (s: SleepRow) => (s.light_ms ?? 0) + (s.deep_ms ?? 0) + (s.rem_ms ?? 0);

/** A main device whose scores Coach calculates. */
export type CalculatedSource = "apple_health" | "garmin";

const TABLES: Record<CalculatedSource, { recovery: string; cycles: string; sleep: string }> = {
  apple_health: { recovery: "apple_recovery", cycles: "apple_cycles", sleep: "apple_sleep" },
  garmin: { recovery: "garmin_recovery", cycles: "garmin_cycles", sleep: "garmin_sleep" },
};

// A workout's own energy is taken out of the day's active energy, so it is not
// counted twice. A Garmin activity's calories live on `garmin_activities`, not
// on the workout row, and Garmin's active calories for the day include them.
const WORKOUT_KILOJOULE: Record<CalculatedSource, string> = {
  apple_health: "w.kilojoule",
  garmin: `COALESCE(w.kilojoule, (SELECT MAX(g.calories) FROM garmin_activities g
             WHERE g.workout_id = w.id AND g.user_id = w.user_id) * ${KJ_PER_KCAL})`,
};

/**
 * Recalculate the stored scores for every day of `userId` in `source`'s daily
 * tables from `fromDate` on (earlier days are only read, as baselines). Later
 * days depend on earlier ones (sleep need on yesterday's strain, recovery on
 * the trailing 30 days), so a backfill or a late upload is followed forward.
 * Returns the dates whose rows were updated so the caller can refresh the
 * daily summary. Runs on the caller's write handle (inside its transaction).
 */
export function recomputeCoachScores(db: DB, userId: number, fromDate: string, source: CalculatedSource): string[] {
  const t = TABLES[source];
  const windowStart = addDays(fromDate, -(BASELINE_DAYS + 1));
  const recovery = db
    .prepare(`SELECT date, hrv, rhr FROM ${t.recovery} WHERE date >= ? AND user_id = ? ORDER BY date`)
    .all(windowStart, userId) as RecoveryRow[];
  const cycles = db
    .prepare(`SELECT date, kilojoule, strain FROM ${t.cycles} WHERE date >= ? AND user_id = ? ORDER BY date`)
    .all(windowStart, userId) as CycleRow[];
  const sleeps = db
    .prepare(
      `SELECT sleep_id, date, light_ms, deep_ms, rem_ms, start_local, end_local FROM ${t.sleep}
       WHERE date >= ? AND COALESCE(nap, 0) = 0 AND user_id = ? ORDER BY date`,
    )
    .all(windowStart, userId) as SleepRow[];
  const workouts = db
    .prepare(
      `SELECT w.date, w.duration_sec, w.avg_hr, ${WORKOUT_KILOJOULE[source]} AS kilojoule, w.hr_series
       FROM workouts w WHERE w.date >= ? AND w.user_id = ?`,
    )
    .all(fromDate, userId) as WorkoutRow[];
  const peak = db.prepare(`SELECT MAX(max_hr) AS m FROM ${t.cycles} WHERE user_id = ?`).get(userId) as
    | { m: number | null }
    | undefined;
  const maxHr = peak?.m ? clamp(peak.m, 160, 210) : DEFAULT_MAX_HR;

  const recoveryBy = new Map(recovery.map((r) => [r.date, r]));
  const cycleBy = new Map(cycles.map((c) => [c.date, c]));
  const sleepBy = new Map(sleeps.map((s) => [s.date, s]));
  const workoutsBy = new Map<string, WorkoutRow[]>();
  for (const w of workouts) {
    if (!w.date) continue;
    workoutsBy.set(w.date, [...(workoutsBy.get(w.date) ?? []), w]);
  }
  const dates = [...new Set([...recoveryBy.keys(), ...cycleBy.keys(), ...sleepBy.keys()])]
    .filter((d) => d >= fromDate)
    .sort();
  if (dates.length === 0) return [];

  const setStrain = db.prepare(`UPDATE ${t.cycles} SET strain = ? WHERE date = ? AND user_id = ?`);
  const setSleep = db.prepare(
    `UPDATE ${t.sleep} SET sleep_need_ms = ?, need_from_baseline_ms = ?, need_from_debt_ms = ?,
       need_from_strain_ms = ?, need_from_nap_ms = ?, performance = ?, consistency = ?
     WHERE sleep_id = ? AND user_id = ?`,
  );
  const setRecovery = db.prepare(`UPDATE ${t.recovery} SET recovery_score = ? WHERE date = ? AND user_id = ?`);

  const strainBy = new Map(cycles.map((c) => [c.date, c.strain]));
  const baseline = (date: string, pick: "hrv" | "rhr") => {
    const from = addDays(date, -BASELINE_DAYS);
    return recovery
      .filter((r) => r.date >= from && r.date < date && r[pick] !== null)
      .map((r) => r[pick] as number);
  };

  for (const date of dates) {
    const rec = recoveryBy.get(date);
    const rhrBaseline = baseline(date, "rhr");

    const cycle = cycleBy.get(date);
    if (cycle) {
      const restHr = rec?.rhr ?? (rhrBaseline.length ? mean(rhrBaseline) : DEFAULT_REST_HR);
      const strain = dayStrain({
        activeKcal: cycle.kilojoule === null ? null : cycle.kilojoule / KJ_PER_KCAL,
        workouts: workoutsBy.get(date) ?? [],
        restHr,
        maxHr,
      });
      strainBy.set(date, strain);
      setStrain.run(strain, date, userId);
    }

    let performance: number | null = null;
    const night = sleepBy.get(date);
    if (night) {
      const prev = sleepBy.get(addDays(date, -1));
      const need = sleepNeed(prev ? asleepMs(prev) : null, strainBy.get(addDays(date, -1)) ?? null);
      performance = sleepPerformance(asleepMs(night), need.need_ms);
      const previous = [];
      for (let i = 1; i <= CONSISTENCY_NIGHTS; i += 1) {
        const p = sleepBy.get(addDays(date, -i));
        if (p) previous.push(p);
      }
      setSleep.run(
        need.need_ms,
        need.from_baseline_ms,
        need.from_debt_ms,
        need.from_strain_ms,
        need.from_nap_ms,
        performance,
        sleepConsistency(night, previous),
        night.sleep_id,
        userId,
      );
    }

    if (rec) {
      setRecovery.run(
        recoveryScore({
          hrv: rec.hrv,
          rhr: rec.rhr,
          hrvBaseline: baseline(date, "hrv"),
          rhrBaseline,
          sleepPerformance: performance,
        }),
        date,
        userId,
      );
    }
  }
  return dates;
}
