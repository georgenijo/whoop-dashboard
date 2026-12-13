import "server-only";
import { TREND_MAX_POINTS, dateRangeClause, safeDays, sampledTrendSql } from "./connection";
import { forDaily } from "./daily-source";

export type RecoveryRow = {
  date: string;
  recovery_score: number | null;
  hrv: number | null;
  rhr: number | null;
  spo2: number | null;
  skin_temp: number | null;
};

const RECOVERY_COLUMNS = "date, recovery_score, hrv, rhr, spo2, skin_temp";

export function getLatestRecovery(userId: number): RecoveryRow | null {
  const row = forDaily(userId).get<RecoveryRow>(
    `SELECT ${RECOVERY_COLUMNS} FROM recovery WHERE user_id = ? ORDER BY date DESC LIMIT 1`,
  );
  return row ?? null;
}

export function getPreviousRecovery(userId: number): RecoveryRow | null {
  const row = forDaily(userId).get<RecoveryRow>(
    `SELECT ${RECOVERY_COLUMNS} FROM recovery WHERE user_id = ? ORDER BY date DESC LIMIT 1 OFFSET 1`,
  );
  return row ?? null;
}

export function getRecoveryTrend(userId: number, days: number, through?: string): RecoveryRow[] {
  const limit = safeDays(days);
  const rows = forDaily(userId).all<RecoveryRow>(
    `SELECT ${RECOVERY_COLUMNS} FROM recovery WHERE ${through ? "date <= ? AND " : ""}user_id = ? ORDER BY date DESC LIMIT ${limit}`,
    ...(through ? [through] : []),
  );
  return rows.reverse();
}

/** Same rows as `getRecoveryTrend`, downsampled in SQL to ~`maxPoints` (latest two kept). */
export function getRecoveryTrendSampled(
  userId: number,
  days: number,
  maxPoints: number = TREND_MAX_POINTS,
): RecoveryRow[] {
  const limit = safeDays(days);
  return forDaily(userId).all<RecoveryRow>(
    sampledTrendSql(
      RECOVERY_COLUMNS,
      `SELECT ${RECOVERY_COLUMNS} FROM recovery WHERE user_id = ? ORDER BY date DESC LIMIT ${limit}`,
      maxPoints,
    ),
  );
}

export function getRecoveryRange(
  userId: number,
  startDate: string,
  endDate: string,
): RecoveryRow[] {
  const range = dateRangeClause(startDate, endDate);
  return forDaily(userId).all<RecoveryRow>(
    `SELECT ${RECOVERY_COLUMNS} FROM recovery WHERE ${range.clause} AND user_id = ? ORDER BY date ASC`,
    ...range.params,
  );
}

/**
 * Every day with a recovery score from the main-device source, oldest first.
 * Days with no score are left out; the iOS day picker draws those itself.
 */
export function getRecoveryScoreDays(userId: number): { date: string; recovery_score: number }[] {
  return forDaily(userId).all<{ date: string; recovery_score: number }>(
    "SELECT date, recovery_score FROM recovery WHERE recovery_score IS NOT NULL AND user_id = ? ORDER BY date ASC",
  );
}

export type DayOfWeekRecoveryRow = {
  dow: number;
  avg: number;
  count: number;
};

export function getRecoveryByDayOfWeek(
  userId: number,
  startDate: string,
  endDate: string,
): DayOfWeekRecoveryRow[] {
  const range = dateRangeClause(startDate, endDate);
  return forDaily(userId).all<DayOfWeekRecoveryRow>(
    `SELECT CAST(strftime('%w', date) AS INTEGER) AS dow,
            AVG(recovery_score) AS avg,
            COUNT(*) AS count
     FROM recovery
     WHERE recovery_score IS NOT NULL
       AND ${range.clause}
       AND user_id = ?
     GROUP BY dow
     ORDER BY dow`,
    ...range.params,
  );
}
