import "server-only";
import {
  type DB,
  hasColumn,
  hasTable,
  openWrite,
  safeDays,
  TREND_MAX_POINTS,
} from "./connection";
import { forDaily, getDailySource } from "./daily-source";
import { forUser } from "./scoped";
import {
  type RecoveryRow,
  getRecoveryRange,
  getRecoveryTrend,
  getRecoveryTrendSampled,
} from "./recovery";
import {
  type CycleRow,
  getStrainRange,
  getStrainTrend,
  getStrainTrendSampled,
} from "./strain";
import {
  type SleepRow,
  getSleepRange,
  getSleepTrend,
  getSleepTrendSampled,
  SLEEP_DEDUP_WHERE,
} from "./sleep";
import { type WorkoutRow } from "./workouts";
import { type StepsRow, type StepsSource, getStepsPair, getStepsRange } from "./steps";

export type DailySummaryRow = {
  date: string;
  recovery_score: number | null;
  hrv_ms: number | null;
  resting_hr: number | null;
  sleep_hours: number | null;
  sleep_efficiency: number | null;
  sleep_performance: number | null;
  day_strain: number | null;
  max_hr: number | null;
  avg_hr: number | null;
  kilojoules: number | null;
  workouts_count: number | null;
  computed_at: string;
};

export type InsightRow = {
  date: string;
  insight: string;
  created_at: string | null;
  // Unit the brief was written in; null/absent = legacy (km). Internal to the
  // staleness check, not part of any API payload.
  distance_unit?: string | null;
};

/** Convenience: 30-day sparklines for each KPI. Missing values become nulls. */
export type Overview = {
  latestRecovery: RecoveryRow | null;
  previousRecovery: RecoveryRow | null;
  latestCycle: CycleRow | null;
  previousCycle: CycleRow | null;
  latestSleep: SleepRow | null;
  previousSleep: SleepRow | null;
  recoveryTrend: RecoveryRow[];
  strainTrend: CycleRow[];
  sleepTrend: SleepRow[];
  latestSteps: StepsRow | null;
  previousSteps: StepsRow | null;
  hasData: boolean;
};

function isFiniteNum(v: number | null | undefined): v is number {
  return typeof v === "number" && Number.isFinite(v);
}

function mean(values: number[]): number | null {
  if (values.length === 0) return null;
  return values.reduce((a, b) => a + b, 0) / values.length;
}

function rawTimestampMs(row: { date: string | null; raw: string | null }): number | null {
  if (row.raw) {
    try {
      const parsed = JSON.parse(row.raw) as Record<string, unknown>;
      for (const field of ["updated_at", "created_at", "end", "start"]) {
        const value = parsed[field];
        if (typeof value !== "string") continue;
        const ms = Date.parse(value);
        if (Number.isFinite(ms)) return ms;
      }
    } catch {
      // Fall back to the stored row date below.
    }
  }

  if (!row.date) return null;
  const ms = Date.parse(`${row.date}T00:00:00.000Z`);
  return Number.isFinite(ms) ? ms : null;
}

function latestTableTimestampMs(
  db: DB,
  userId: number,
  table: "recovery" | "cycles" | "sleep",
  extraWhere = "",
): number | null {
  if (!hasTable(db, table)) return null;
  const rawSelect = hasColumn(db, table, "raw") ? "raw" : "NULL AS raw";
  const where = extraWhere
    ? `WHERE ${extraWhere} AND user_id = ?`
    : `WHERE user_id = ?`;
  const row = db
    .prepare(
      `SELECT date, ${rawSelect} FROM ${table} ${where} ORDER BY date DESC LIMIT 1`,
    )
    .get(userId) as { date: string | null; raw: string | null } | undefined;
  return row ? rawTimestampMs(row) : null;
}

export function getLatestWhoopDataTimestamp(userId: number): string | null {
  // Uses forUser().read for the multi-table walk — we need three reads
  // sharing one DB handle, and the extra-WHERE patterns vary per table.
  // Each underlying SELECT still scopes via `WHERE user_id = ?`.
  return forUser(userId).read((db, uid) => {
    const sleepWhere =
      hasTable(db, "sleep") && hasColumn(db, "sleep", "nap")
        ? "COALESCE(nap, 0) = 0"
        : "";
    const timestamps = [
      latestTableTimestampMs(db, uid, "recovery"),
      latestTableTimestampMs(db, uid, "cycles"),
      latestTableTimestampMs(db, uid, "sleep", sleepWhere),
    ].filter((ms): ms is number => ms !== null);
    if (timestamps.length === 0) return null;
    return new Date(Math.max(...timestamps)).toISOString();
  });
}

export function getLatestInsight(userId: number, today?: string): InsightRow | null {
  return forUser(userId).read((db, uid) => {
    // A read before the first lazy write must never expose global legacy rows.
    if (!hasTable(db, "insights") || !hasColumn(db, "insights", "user_id")) return null;
    // Legacy rows used UTC dates. Exclude future local days so they cannot
    // outrank a newly generated insight for today; keep older advice as fallback.
    // distance_unit is added lazily by openWrite(); tolerate its absence.
    const unitCol = hasColumn(db, "insights", "distance_unit") ? "distance_unit" : "NULL AS distance_unit";
    return db.prepare(
      `SELECT date, insight, created_at, ${unitCol} FROM insights WHERE date <= ? AND user_id = ? ORDER BY date DESC LIMIT 1`,
    ).get(today ?? getInsightToday(uid), uid) as InsightRow | undefined ?? null;
  });
}

/** `distanceUnit` is the unit the brief was generated in (see needsRegeneration). */
export function saveInsight(
  userId: number,
  date: string,
  insight: string,
  distanceUnit: "km" | "mi" | null = null,
): void {
  const db = openWrite();
  if (!db) throw new Error("Database unavailable");
  try {
    db.prepare(
      `INSERT INTO insights (user_id, date, insight, created_at, distance_unit) VALUES (?, ?, ?, ?, ?)
       ON CONFLICT(user_id, date) DO UPDATE SET insight = excluded.insight, created_at = excluded.created_at,
         distance_unit = excluded.distance_unit`,
    ).run(userId, date, insight, new Date().toISOString(), distanceUnit);
  } finally {
    db.close();
  }
}

export function getInsightToday(userId: number): string {
  return new Intl.DateTimeFormat("en-CA", {
    timeZone: getInsightTimezone(userId), year: "numeric", month: "2-digit", day: "2-digit",
  }).format(new Date());
}

/** Stored onboarding timezone first, then account timezone, then UTC. */
export function getInsightTimezone(userId: number): string {
  return forUser(userId).read((db, uid) => {
    const settings = hasTable(db, "user_settings")
      ? db.prepare("SELECT tz, timezone FROM user_settings WHERE user_id = ?").get(uid) as
        { tz: string | null; timezone: string | null } | undefined
      : undefined;
    const user = db.prepare("SELECT timezone FROM users WHERE id = ?").get(uid) as
      { timezone: string | null } | undefined;
    for (const tz of [settings?.tz, settings?.timezone, user?.timezone]) {
      if (!tz) continue;
      try {
        return new Intl.DateTimeFormat("en-US", { timeZone: tz }).resolvedOptions().timeZone;
      } catch { /* Try the next stored value. */ }
    }
    return "UTC";
  }) ?? "UTC";
}

export function getDailySummary(
  userId: number,
  start: string,
  end: string,
): DailySummaryRow[] {
  return forDaily(userId).all<DailySummaryRow>(
    "SELECT date, recovery_score, hrv_ms, resting_hr, sleep_hours, sleep_efficiency, sleep_performance, day_strain, max_hr, avg_hr, kilojoules, workouts_count, computed_at FROM daily_summary WHERE date BETWEEN ? AND ? AND user_id = ? ORDER BY date ASC",
    start,
    end,
  );
}

/** Fetch only the requested dates; used by overview's recovery enrichment. */
export function getDailySummaryForDates(userId: number, dates: string[]): DailySummaryRow[] {
  const unique = [...new Set(dates)];
  if (unique.length === 0) return [];
  const placeholders = unique.map(() => "?").join(", ");
  return forDaily(userId).all<DailySummaryRow>(
    `SELECT date, recovery_score, hrv_ms, resting_hr, sleep_hours, sleep_efficiency, sleep_performance, day_strain, max_hr, avg_hr, kilojoules, workouts_count, computed_at FROM daily_summary WHERE date IN (${placeholders}) AND user_id = ? ORDER BY date ASC`,
    ...unique,
  );
}

/** Overview without the trend arrays: latest/previous readings + steps. */
export type OverviewSnapshot = Omit<Overview, "recoveryTrend" | "strainTrend" | "sleepTrend">;

function buildSnapshot(
  recoveryTail: RecoveryRow[],
  strainTail: CycleRow[],
  sleepTail: SleepRow[],
  latestSteps: StepsRow | null,
  previousSteps: StepsRow | null,
): OverviewSnapshot {
  const latestRecovery = recoveryTail.at(-1) ?? null;
  const latestCycle = strainTail.at(-1) ?? null;
  const latestSleep = sleepTail.at(-1) ?? null;
  return {
    latestRecovery,
    previousRecovery: recoveryTail.at(-2) ?? null,
    latestCycle,
    previousCycle: strainTail.at(-2) ?? null,
    latestSleep,
    previousSleep: sleepTail.at(-2) ?? null,
    latestSteps,
    previousSteps,
    hasData: Boolean(latestRecovery || latestCycle || latestSleep),
  };
}

/**
 * KPI strip data: the latest and previous reading per metric, plus steps.
 * An explicit window limits both readings to that inclusive calendar range.
 * Otherwise the snapshot uses a two-row query per metric.
 */
export function getOverviewSnapshot(
  userId: number,
  stepsSource: StepsSource = "auto",
  window?: { start: string; end: string },
): OverviewSnapshot {
  if (window) {
    const { start, end } = window;
    const steps = getStepsRange(userId, start, end, stepsSource);
    return buildSnapshot(
      getRecoveryRange(userId, start, end),
      getStrainRange(userId, start, end),
      getSleepRange(userId, start, end),
      steps.at(-1) ?? null,
      steps.at(-2) ?? null,
    );
  }
  const [latestSteps, previousSteps] = getStepsPair(userId, stepsSource);
  return buildSnapshot(
    getRecoveryTrend(userId, 2),
    getStrainTrend(userId, 2),
    getSleepTrend(userId, 2),
    latestSteps,
    previousSteps,
  );
}

export function getOverview(userId: number, days = 30, stepsSource: StepsSource = "auto", through?: string): Overview {
  // The KPI's latest/previous values are the two newest rows of each trend, so
  // one fetch per table serves both. Windows wider than TREND_MAX_POINTS (the
  // all-time range, up to 3650 rows per table) are downsampled in SQL; the two
  // newest rows are always kept, and anything at or under the cap is returned
  // exactly. A one-day view still gets two rows for its previous-value delta.
  const n = safeDays(days);
  // Date-bounded dashboards need exact rows, including the last two on or before that date.
  const exact = through !== undefined || n <= TREND_MAX_POINTS;
  const trendDays = Math.max(n, 2);
  const recoveryTail = exact ? getRecoveryTrend(userId, trendDays, through) : getRecoveryTrendSampled(userId, days);
  const strainTail = exact ? getStrainTrend(userId, trendDays, through) : getStrainTrendSampled(userId, days);
  const sleepTail = exact ? getSleepTrend(userId, trendDays, through) : getSleepTrendSampled(userId, days);
  const [latestSteps, previousSteps] = getStepsPair(userId, stepsSource, through);
  return {
    ...buildSnapshot(recoveryTail, strainTail, sleepTail, latestSteps, previousSteps),
    recoveryTrend: exact ? recoveryTail.slice(-n) : recoveryTail,
    strainTrend: exact ? strainTail.slice(-n) : strainTail,
    sleepTrend: exact ? sleepTail.slice(-n) : sleepTail,
  };
}


export function getHealthContext(userId: number, days = 30): string {
  const main = getDailySource(userId);
  const lines: string[] = [
    main === "apple_health"
      ? `=== APPLE HEALTH DATA (last ${days} days) ===\n` +
        "Main device is Apple Watch: recovery, strain and sleep scores are Coach's calculations from Apple Health " +
        "(n/a while the baseline forms), not Whoop scores, " +
        "and HRV is SDNN, not Whoop's RMSSD. Judge HRV only against this user's own trend.\n"
      : main === "garmin"
        ? `=== GARMIN DATA (last ${days} days) ===\n` +
          "Main device is Garmin: recovery, strain and sleep scores are Coach's calculations from Garmin data " +
          "(n/a while the baseline forms), not Whoop scores and not Garmin's Body Battery or Sleep Score. " +
          "HRV is Garmin's overnight average; judge it against this user's own trend.\n"
        : `=== WHOOP DATA (last ${days} days) ===\n`,
  ];
  const limit = safeDays(days);

  const recovery = forDaily(userId).all<RecoveryRow>(
    `SELECT date, recovery_score, hrv, rhr, spo2, skin_temp FROM recovery WHERE user_id = ? ORDER BY date DESC LIMIT ${limit}`,
  );

  if (recovery.length) {
    lines.push("RECOVERY (newest first):");
    for (const r of recovery) {
      const score = isFiniteNum(r.recovery_score) ? `${r.recovery_score.toFixed(0)}%` : "n/a";
      const hrv = isFiniteNum(r.hrv) ? `${r.hrv.toFixed(1)}ms` : "n/a";
      const rhr = isFiniteNum(r.rhr) ? `${r.rhr.toFixed(0)}bpm` : "n/a";
      const spo2 = isFiniteNum(r.spo2) ? `, SpO2=${r.spo2}%` : "";
      const temp = isFiniteNum(r.skin_temp) ? `, Skin=${r.skin_temp}°C` : "";
      lines.push(
        `  ${r.date}: Recovery=${score}, HRV=${hrv}, RHR=${rhr}${spo2}${temp}`
      );
    }
    const scores = recovery.map((r) => r.recovery_score).filter(isFiniteNum);
    const hrvs = recovery.map((r) => r.hrv).filter(isFiniteNum);
    const rhrs = recovery.map((r) => r.rhr).filter(isFiniteNum);
    const avgScore = mean(scores);
    const avgHrv = mean(hrvs);
    const avgRhr = mean(rhrs);
    if (avgScore != null || avgHrv != null || avgRhr != null) {
      const parts: string[] = [];
      if (avgScore != null) parts.push(`Recovery=${avgScore.toFixed(1)}%`);
      if (avgHrv != null) parts.push(`HRV=${avgHrv.toFixed(1)}ms`);
      if (avgRhr != null) parts.push(`RHR=${avgRhr.toFixed(1)}bpm`);
      lines.push(`\n  Averages: ${parts.join(", ")}`);
    }
    if (scores.length >= 7) {
      const r7 = mean(scores.slice(0, 7));
      const o7 = mean(scores.slice(7, 14));
      if (r7 != null && o7 != null)
        lines.push(
          `  7-day avg: ${r7.toFixed(1)}% vs prior 7-day: ${o7.toFixed(1)}%`
        );
    }
  }

  const cycles = forDaily(userId).all<CycleRow>(
    `SELECT date, strain, kilojoule, avg_hr, max_hr FROM cycles WHERE user_id = ? ORDER BY date DESC LIMIT ${limit}`,
  );

  if (cycles.length) {
    lines.push("\nDAILY STRAIN (newest first):");
    for (const c of cycles) {
      const strain = isFiniteNum(c.strain) ? c.strain.toFixed(1) : "n/a";
      const kcal = isFiniteNum(c.kilojoule) ? `${(c.kilojoule / 4.184).toFixed(0)}kcal` : "n/a";
      lines.push(`  ${c.date}: Strain=${strain}, Calories=${kcal}`);
    }
  }

  type FullSleepRow = SleepRow & { disturbances: number | null; respiratory_rate: number | null };
  // Same one-row-per-date dedup as the sleep.ts trend/range queries (issue
  // #440 review, WARN 3) — undeduped, a two-sleep date would burn two of
  // `limit`'s rows on one night and hand the model two rows for what every
  // other surface treats as a single day.
  const sleep = forDaily(userId).all<FullSleepRow>(
    `SELECT date, in_bed_ms, light_ms, deep_ms, rem_ms, awake_ms, sleep_need_ms, performance, efficiency, disturbances, respiratory_rate FROM sleep s WHERE COALESCE(s.nap, 0) = 0 AND ${SLEEP_DEDUP_WHERE} AND s.user_id = ? ORDER BY date DESC LIMIT ${limit}`,
  );

  if (sleep.length) {
    lines.push("\nSLEEP (newest first):");
    for (const s of sleep) {
      const inBed = isFiniteNum(s.in_bed_ms) ? s.in_bed_ms : 0;
      const awake = isFiniteNum(s.awake_ms) ? s.awake_ms : 0;
      const actualHrs = (inBed - awake) / 3_600_000;
      const needHrs = (isFiniteNum(s.sleep_need_ms) ? s.sleep_need_ms : 0) / 3_600_000;
      const deepHrs = (isFiniteNum(s.deep_ms) ? s.deep_ms : 0) / 3_600_000;
      const remHrs = (isFiniteNum(s.rem_ms) ? s.rem_ms : 0) / 3_600_000;
      const slept = isFiniteNum(s.in_bed_ms) ? `${actualHrs.toFixed(1)}h` : "n/a";
      const need = isFiniteNum(s.sleep_need_ms) ? `${needHrs.toFixed(1)}h` : "n/a";
      const deep = isFiniteNum(s.deep_ms) ? `${deepHrs.toFixed(1)}h` : "n/a";
      const rem = isFiniteNum(s.rem_ms) ? `${remHrs.toFixed(1)}h` : "n/a";
      const dist = isFiniteNum(s.disturbances) ? `${s.disturbances}` : "n/a";
      const perf = isFiniteNum(s.performance) ? `, Perf=${s.performance.toFixed(0)}%` : "";
      const eff = isFiniteNum(s.efficiency) ? `, Eff=${s.efficiency.toFixed(0)}%` : "";
      const rr = isFiniteNum(s.respiratory_rate) ? `, RespRate=${s.respiratory_rate.toFixed(1)}bpm` : "";
      lines.push(
        `  ${s.date}: Slept=${slept} (need=${need}), Deep=${deep}, REM=${rem}, Disturbances=${dist}${perf}${eff}${rr}`
      );
    }
  }

  const workouts = forUser(userId).all<WorkoutRow>(
    `SELECT id, date, sport, duration_sec, avg_hr, max_hr, strain, kilojoule FROM workouts WHERE user_id = ? ORDER BY date DESC LIMIT ${limit}`,
  );

  if (workouts.length) {
    lines.push("\nWORKOUTS (newest first):");
    for (const w of workouts) {
      const dur = ((w.duration_sec ?? 0) / 60).toFixed(0);
      lines.push(`  ${w.date}: ${w.sport} — ${dur}min, Strain=${w.strain?.toFixed(1)}, AvgHR=${w.avg_hr}bpm`);
    }
  }

  return lines.join("\n");
}
