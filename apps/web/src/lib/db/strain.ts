import "server-only";
import { TREND_MAX_POINTS, dateRangeClause, safeDays, sampledTrendSql } from "./connection";
import { forDaily } from "./daily-source";

export type CycleRow = {
  date: string;
  strain: number | null;
  kilojoule: number | null;
  avg_hr: number | null;
  max_hr: number | null;
};

const CYCLE_COLUMNS = "date, strain, kilojoule, avg_hr, max_hr";

export function getLatestCycle(userId: number): CycleRow | null {
  const row = forDaily(userId).get<CycleRow>(
    `SELECT ${CYCLE_COLUMNS} FROM cycles WHERE user_id = ? ORDER BY date DESC LIMIT 1`,
  );
  return row ?? null;
}

export function getPreviousCycle(userId: number): CycleRow | null {
  const row = forDaily(userId).get<CycleRow>(
    `SELECT ${CYCLE_COLUMNS} FROM cycles WHERE user_id = ? ORDER BY date DESC LIMIT 1 OFFSET 1`,
  );
  return row ?? null;
}

export type HardestDaySince = {
  /** The most recent earlier day that was at least as hard; null when none was. */
  since: string | null;
  /** Earlier days with a recorded strain, so "hardest on record" can be told from "no history". */
  priorDays: number;
};

/**
 * How long ago a day of `strain` on `date` was last matched or beaten, looking
 * only at earlier days. Pure SQL so it needs no full-history fetch.
 */
export function getHardestDaySince(userId: number, date: string, strain: number): HardestDaySince {
  const since = forDaily(userId).get<{ date: string }>(
    "SELECT date FROM cycles WHERE date < ? AND strain >= ? AND user_id = ? ORDER BY date DESC LIMIT 1",
    date,
    strain,
  );
  const prior = forDaily(userId).get<{ n: number }>(
    "SELECT COUNT(*) AS n FROM cycles WHERE date < ? AND strain IS NOT NULL AND user_id = ?",
    date,
  );
  return { since: since?.date ?? null, priorDays: prior?.n ?? 0 };
}

export function getStrainTrend(userId: number, days: number, through?: string): CycleRow[] {
  const limit = safeDays(days);
  const rows = forDaily(userId).all<CycleRow>(
    `SELECT ${CYCLE_COLUMNS} FROM cycles WHERE ${through ? "date <= ? AND " : ""}user_id = ? ORDER BY date DESC LIMIT ${limit}`,
    ...(through ? [through] : []),
  );
  return rows.reverse();
}

/** Same rows as `getStrainTrend`, downsampled in SQL to ~`maxPoints` (latest two kept). */
export function getStrainTrendSampled(
  userId: number,
  days: number,
  maxPoints: number = TREND_MAX_POINTS,
): CycleRow[] {
  const limit = safeDays(days);
  return forDaily(userId).all<CycleRow>(
    sampledTrendSql(
      CYCLE_COLUMNS,
      `SELECT ${CYCLE_COLUMNS} FROM cycles WHERE user_id = ? ORDER BY date DESC LIMIT ${limit}`,
      maxPoints,
    ),
  );
}

export function getStrainRange(
  userId: number,
  startDate: string,
  endDate: string,
): CycleRow[] {
  const range = dateRangeClause(startDate, endDate);
  return forDaily(userId).all<CycleRow>(
    `SELECT ${CYCLE_COLUMNS} FROM cycles WHERE ${range.clause} AND user_id = ? ORDER BY date ASC`,
    ...range.params,
  );
}
