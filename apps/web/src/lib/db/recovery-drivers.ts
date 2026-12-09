import "server-only";
import { dateRangeClause, hasTable } from "./connection";
import { forDaily } from "./daily-source";

// Readers for the Recovery drivers page (`/recovery/drivers`). They expose
// the Whoop identities stored in each row's `raw` JSON so the page can pair a
// recovery with the exact sleep session and the completed cycle that came
// before it, instead of guessing by date:
//   - a cycle is keyed by its LOCAL START day, and Whoop starts a cycle at
//     sleep onset, so "the cycle dated D-1" can be the cycle that contains
//     day D's own (not yet finished) activity when bedtime is before midnight;
//   - a wake day can carry two non-nap sessions, and the range readers keep
//     only the longest, which need not be the one the recovery scored.
// Every query goes through forDaily(), which binds user_id as the trailing
// positional parameter.

const raw = (path: string) =>
  `CASE WHEN json_valid(raw) THEN json_extract(raw, '${path}') END`;

export type RecoveryLinkRow = {
  date: string;
  recovery_score: number | null;
  hrv: number | null;
  rhr: number | null;
  /** Whoop cycle this recovery belongs to (its own cycle, not the prior one). */
  cycle_id: number | null;
  /** Whoop sleep session this recovery was scored from. */
  sleep_id: string | null;
};

export function getRecoveryLinksRange(
  userId: number,
  startDate: string,
  endDate: string,
): RecoveryLinkRow[] {
  const range = dateRangeClause(startDate, endDate);
  return forDaily(userId).all<RecoveryLinkRow>(
    `SELECT date, recovery_score, hrv, rhr,
       ${raw("$.cycle_id")} AS cycle_id,
       CAST(${raw("$.sleep_id")} AS TEXT) AS sleep_id
     FROM recovery WHERE ${range.clause} AND user_id = ? ORDER BY date ASC`,
    ...range.params,
  );
}

export type SleepSessionRow = {
  sleep_id: string;
  date: string;
  nap: number | null;
  in_bed_ms: number | null;
  light_ms: number | null;
  deep_ms: number | null;
  rem_ms: number | null;
  consistency: number | null;
  start_local: string | null;
};

/** Every stored session (naps included) so a recovery's sleep_id always resolves. */
export function getSleepSessionsRange(
  userId: number,
  startDate: string,
  endDate: string,
): SleepSessionRow[] {
  const range = dateRangeClause(startDate, endDate);
  return forDaily(userId).all<SleepSessionRow>(
    `SELECT sleep_id, date, nap, in_bed_ms, light_ms, deep_ms, rem_ms, consistency, start_local
     FROM sleep WHERE ${range.clause} AND user_id = ? ORDER BY date ASC, sleep_id ASC`,
    ...range.params,
  );
}

export type CycleBoundsRow = {
  date: string;
  /** Null for rows that only supply boundaries (whoop_cycle_steps). */
  strain: number | null;
  cycle_id: number | null;
  /** UTC ISO instants from Whoop; end is null while a cycle is in progress. */
  start_utc: string | null;
  end_utc: string | null;
};

/**
 * Cycle boundaries keyed by Whoop cycle id, from both stores:
 *   - `cycles` (strain + raw id/start/end). Its primary key is (user_id,
 *     local START date), so two cycles starting on the same date (00:30 one
 *     night, 22:30 the next) keep only the later one.
 *   - `whoop_cycle_steps`, keyed by (user_id, cycle_id), which keeps every
 *     cycle's boundaries — rows with a null step count included — so the
 *     prior-cycle join survives that overwrite. Strain stays null for these.
 * The caller merges by cycle id. The steps table is absent on a DB that has
 * not run its additive migration yet; it then contributes nothing.
 */
export function getCycleBoundsRange(
  userId: number,
  startDate: string,
  endDate: string,
): CycleBoundsRow[] {
  const range = dateRangeClause(startDate, endDate);
  const scoped = forDaily(userId);
  const fromCycles = scoped.all<CycleBoundsRow>(
    `SELECT date, strain,
       ${raw("$.id")} AS cycle_id,
       ${raw("$.start")} AS start_utc,
       ${raw("$.end")} AS end_utc
     FROM cycles WHERE ${range.clause} AND user_id = ? ORDER BY date ASC`,
    ...range.params,
  );
  const hasSteps = scoped.read((db) => hasTable(db, "whoop_cycle_steps")) ?? false;
  if (!hasSteps) return fromCycles;
  const fromSteps = scoped.all<CycleBoundsRow>(
    `SELECT date, NULL AS strain, cycle_id, cycle_start AS start_utc, cycle_end AS end_utc
     FROM whoop_cycle_steps WHERE ${range.clause} AND user_id = ? ORDER BY cycle_start ASC`,
    ...range.params,
  );
  return [...fromCycles, ...fromSteps];
}
