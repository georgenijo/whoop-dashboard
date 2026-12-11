import "server-only";
import { openWrite, type DB } from "@/lib/db/connection";
import { recomputeCoachScores } from "@/lib/scores/coach-scores";

// HealthKit daily-metrics ingestion (Apple Watch as a main device). The phone
// aggregates raw HealthKit samples into one record per local calendar day and
// posts them; this module validates and upserts them into the `apple_*` daily
// tables (same column shapes as the Whoop ones, see migrateSchema). Every
// write binds `user_id`. On the scoped.test.ts allowlist as a domain write
// helper; reads of these tables go through `forDaily()`.
//
// Mapping to the Whoop-shaped tables:
//   apple_sleep     one row per wake day (`sleep_id` = `apple:<date>`), stage
//                   totals in light/deep/rem/awake/in_bed ms. Disturbance count
//                   stays NULL (Apple has none).
//   apple_recovery  hrv (SDNN, NOT Whoop's RMSSD), rhr, spo2 (percent).
//                   skin_temp stays NULL.
//   apple_cycles    kilojoule (active energy), avg_hr, max_hr.
//   apple_daily_summary  recomputed from the three above plus the workouts table.
//
// Apple has no recovery, strain, sleep need, performance or consistency score.
// Coach calculates its own from these rows after every upload
// (lib/scores/coach-scores.ts) and stores them in the same columns, labelled on screen as
// calculated by Coach from Apple Health.

const DATE_RE = /^\d{4}-\d{2}-\d{2}$/;
const LOCAL_RE = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}$/;
const DAY_MS = 86_400_000;
const KJ_PER_KCAL = 4.184;
const MIN_DATE = "2015-01-01";
// A phone in a timezone ahead of the server's clock may send "tomorrow".
const FUTURE_SLACK_DAYS = 2;

export const MAX_DAILY_METRICS_BATCH = 120;

export type HealthKitDailySleepInput = {
  start: string;
  end: string;
  start_local: string | null;
  end_local: string | null;
  in_bed_ms: number;
  light_ms: number;
  deep_ms: number;
  rem_ms: number;
  awake_ms: number;
};

export type HealthKitDailyMetricsInput = {
  date: string;
  sleep: HealthKitDailySleepInput | null;
  /** Mean SDNN in milliseconds. */
  hrv_sdnn_ms: number | null;
  resting_hr: number | null;
  respiratory_rate: number | null;
  /** Blood oxygen as a percentage (0-100), not HealthKit's 0-1 fraction. */
  spo2_pct: number | null;
  active_energy_kcal: number | null;
  avg_hr: number | null;
  max_hr: number | null;
};

export type DailyMetricsIngestResult = {
  upserted: number;
  skipped: number;
};

function isRealDate(date: string): boolean {
  if (!DATE_RE.test(date)) return false;
  const ms = Date.parse(`${date}T00:00:00.000Z`);
  return Number.isFinite(ms) && new Date(ms).toISOString().slice(0, 10) === date;
}

function dateInRange(date: string, now: number): boolean {
  if (!isRealDate(date) || date < MIN_DATE) return false;
  const latest = new Date(now + FUTURE_SLACK_DAYS * DAY_MS).toISOString().slice(0, 10);
  return date <= latest;
}

/** A finite number within [min, max], else null. Wrong type is "absent". */
function bounded(value: unknown, min: number, max: number): number | null {
  return typeof value === "number" && Number.isFinite(value) && value >= min && value <= max
    ? value
    : null;
}

/** Present-but-invalid numbers reject the row; absent/null is fine. */
function optional(
  o: Record<string, unknown>,
  key: string,
  min: number,
  max: number,
): { ok: true; value: number | null } | { ok: false } {
  const raw = o[key];
  if (raw === undefined || raw === null) return { ok: true, value: null };
  const v = bounded(raw, min, max);
  return v === null ? { ok: false } : { ok: true, value: v };
}

function parseSleep(raw: unknown): HealthKitDailySleepInput | null | "invalid" {
  if (raw === undefined || raw === null) return null;
  if (typeof raw !== "object" || Array.isArray(raw)) return "invalid";
  const o = raw as Record<string, unknown>;
  const start = typeof o.start === "string" ? o.start : "";
  const end = typeof o.end === "string" ? o.end : "";
  const startMs = Date.parse(start);
  const endMs = Date.parse(end);
  if (!Number.isFinite(startMs) || !Number.isFinite(endMs) || endMs <= startMs) return "invalid";
  if (endMs - startMs > DAY_MS) return "invalid";
  const ms = (key: string) => bounded(o[key], 0, DAY_MS);
  const inBed = ms("in_bed_ms");
  const light = ms("light_ms");
  const deep = ms("deep_ms");
  const rem = ms("rem_ms");
  const awake = ms("awake_ms");
  if (inBed === null || light === null || deep === null || rem === null || awake === null) {
    return "invalid";
  }
  // Stage time can't exceed the time in bed (small rounding slack).
  if (light + deep + rem > inBed + 1000) return "invalid";
  const local = (key: string): string | null | "bad" => {
    const v = o[key];
    if (v === undefined || v === null) return null;
    return typeof v === "string" && LOCAL_RE.test(v) ? v : "bad";
  };
  const startLocal = local("start_local");
  const endLocal = local("end_local");
  if (startLocal === "bad" || endLocal === "bad") return "invalid";
  return {
    start,
    end,
    start_local: startLocal,
    end_local: endLocal,
    in_bed_ms: Math.round(inBed),
    light_ms: Math.round(light),
    deep_ms: Math.round(deep),
    rem_ms: Math.round(rem),
    awake_ms: Math.round(awake),
  };
}

/** Validate one incoming day. Returns the parsed shape, or null to skip it. */
export function validateDailyMetrics(row: unknown, now = Date.now()): HealthKitDailyMetricsInput | null {
  if (!row || typeof row !== "object" || Array.isArray(row)) return null;
  const o = row as Record<string, unknown>;
  const date = typeof o.date === "string" ? o.date.trim() : "";
  if (!dateInRange(date, now)) return null;

  const sleep = parseSleep(o.sleep);
  if (sleep === "invalid") return null;

  const hrv = optional(o, "hrv_sdnn_ms", 0.1, 500);
  const rhr = optional(o, "resting_hr", 20, 250);
  const resp = optional(o, "respiratory_rate", 4, 60);
  const spo2 = optional(o, "spo2_pct", 50, 100);
  const energy = optional(o, "active_energy_kcal", 0, 20_000);
  const avgHr = optional(o, "avg_hr", 20, 250);
  const maxHr = optional(o, "max_hr", 20, 250);
  for (const r of [hrv, rhr, resp, spo2, energy, avgHr, maxHr]) if (!r.ok) return null;
  const val = (r: ReturnType<typeof optional>) => (r.ok ? r.value : null);

  const parsed: HealthKitDailyMetricsInput = {
    date,
    sleep,
    hrv_sdnn_ms: val(hrv),
    resting_hr: val(rhr),
    respiratory_rate: val(resp),
    spo2_pct: val(spo2),
    active_energy_kcal: val(energy),
    avg_hr: val(avgHr),
    max_hr: val(maxHr),
  };
  const hasAny =
    parsed.sleep !== null ||
    parsed.hrv_sdnn_ms !== null ||
    parsed.resting_hr !== null ||
    parsed.respiratory_rate !== null ||
    parsed.spo2_pct !== null ||
    parsed.active_energy_kcal !== null ||
    parsed.avg_hr !== null ||
    parsed.max_hr !== null;
  return hasAny ? parsed : null;
}

const UPSERT_RECOVERY = `
  INSERT INTO apple_recovery (user_id, date, hrv, rhr, spo2, raw)
  VALUES (@user_id, @date, @hrv, @rhr, @spo2, @raw)
  ON CONFLICT(user_id, date) DO UPDATE SET
    hrv = COALESCE(excluded.hrv, hrv),
    rhr = COALESCE(excluded.rhr, rhr),
    spo2 = COALESCE(excluded.spo2, spo2),
    raw = excluded.raw
`;

const UPSERT_CYCLE = `
  INSERT INTO apple_cycles (user_id, date, kilojoule, avg_hr, max_hr, raw)
  VALUES (@user_id, @date, @kilojoule, @avg_hr, @max_hr, @raw)
  ON CONFLICT(user_id, date) DO UPDATE SET
    kilojoule = COALESCE(excluded.kilojoule, kilojoule),
    avg_hr = COALESCE(excluded.avg_hr, avg_hr),
    max_hr = COALESCE(excluded.max_hr, max_hr),
    raw = excluded.raw
`;

const UPSERT_SLEEP = `
  INSERT OR REPLACE INTO apple_sleep
    (user_id, sleep_id, date, in_bed_ms, light_ms, deep_ms, rem_ms, awake_ms,
     efficiency, respiratory_rate, nap, start_local, end_local, raw)
  VALUES
    (@user_id, @sleep_id, @date, @in_bed_ms, @light_ms, @deep_ms, @rem_ms, @awake_ms,
     @efficiency, @respiratory_rate, 0, @start_local, @end_local, @raw)
`;

// Mirrors the Whoop rollup (sync.ts / whoop/upsert.ts): sleep_hours is light +
// deep + REM, the day's workouts_count counts every source's workouts for the
// date. Recovery, strain and sleep performance are Coach's calculated scores
// (lib/scores/coach-scores.ts), NULL until they can be calculated.
const SELECT_SUMMARY = `
  SELECT
    CAST(ROUND(r.recovery_score) AS INTEGER) AS recovery_score,
    CAST(ROUND(s.performance) AS INTEGER) AS sleep_performance,
    c.strain AS day_strain,
    r.hrv AS hrv_ms,
    CAST(r.rhr AS INTEGER) AS resting_hr,
    CASE WHEN s.date IS NULL THEN NULL
         ELSE (COALESCE(s.light_ms, 0) + COALESCE(s.deep_ms, 0) + COALESCE(s.rem_ms, 0)) / 3600000.0
    END AS sleep_hours,
    s.efficiency AS sleep_efficiency,
    c.max_hr AS max_hr,
    c.avg_hr AS avg_hr,
    c.kilojoule AS kilojoules,
    (SELECT COUNT(*) FROM workouts w WHERE w.date = @date AND w.user_id = @user_id) AS workouts_count
  FROM (SELECT @date AS date) d
  LEFT JOIN apple_recovery r ON r.date = d.date AND r.user_id = @user_id
  LEFT JOIN apple_cycles c ON c.date = d.date AND c.user_id = @user_id
  LEFT JOIN apple_sleep s ON s.date = d.date AND s.user_id = @user_id
    AND COALESCE(s.nap, 0) = 0
`;

const UPSERT_SUMMARY = `
  INSERT OR REPLACE INTO apple_daily_summary (
    user_id, date, recovery_score, hrv_ms, resting_hr, sleep_hours, sleep_efficiency,
    sleep_performance, day_strain, max_hr, avg_hr, kilojoules, workouts_count
  ) VALUES (
    @user_id, @date, @recovery_score, @hrv_ms, @resting_hr, @sleep_hours, @sleep_efficiency,
    @sleep_performance, @day_strain, @max_hr, @avg_hr, @kilojoules, @workouts_count
  )
`;

function recomputeInDb(db: DB, date: string, userId: number): void {
  const row = db.prepare(SELECT_SUMMARY).get({ date, user_id: userId }) as Record<string, unknown>;
  db.prepare(UPSERT_SUMMARY).run({ ...row, date, user_id: userId });
}

/**
 * A workout landed on these dates: recalculate Coach's Apple scores from the
 * earliest (the workout changes that day's strain, and so the next night's
 * sleep need and the recovery after it), then refresh the Apple daily summary
 * rows that already exist. Never creates a summary row, so a Whoop-main user
 * with HealthKit workouts gets no Apple summary rows.
 */
export function refreshAppleDailySummaries(dates: Iterable<string>, userId: number): void {
  const list = [...new Set(dates)].sort();
  if (list.length === 0) return;
  const db = openWrite();
  if (!db) return;
  try {
    const exists = db.prepare("SELECT 1 FROM apple_daily_summary WHERE date = ? AND user_id = ?");
    db.transaction(() => {
      const touched = new Set([...list, ...recomputeCoachScores(db, userId, list[0], "apple_health")]);
      for (const date of touched) {
        if (exists.get(date, userId)) recomputeInDb(db, date, userId);
      }
    })();
  } finally {
    db.close();
  }
}

/**
 * Upsert daily Apple Health metrics for `userId`. Idempotent on replay: the
 * same payload twice leaves identical rows. A value the phone omits keeps the
 * stored one (a rolling window never blanks history); a value it sends wins.
 */
export function ingestHealthKitDailyMetrics(
  rows: unknown[],
  userId: number,
  now = Date.now(),
): DailyMetricsIngestResult {
  const result: DailyMetricsIngestResult = { upserted: 0, skipped: 0 };
  if (!Array.isArray(rows) || rows.length === 0) return result;

  const valid = new Map<string, HealthKitDailyMetricsInput>();
  for (const row of rows) {
    const parsed = validateDailyMetrics(row, now);
    if (!parsed) result.skipped += 1;
    else valid.set(parsed.date, parsed); // a repeated date: the last one wins
  }
  if (valid.size === 0) return result;

  const db = openWrite();
  if (!db) throw new Error("DB unavailable (no whoop_data.db at expected path)");
  try {
    const recovery = db.prepare(UPSERT_RECOVERY);
    const cycle = db.prepare(UPSERT_CYCLE);
    const sleep = db.prepare(UPSERT_SLEEP);
    const tx = db.transaction((batch: HealthKitDailyMetricsInput[]) => {
      for (const d of batch) {
        const base = { user_id: userId, date: d.date };
        if (d.hrv_sdnn_ms !== null || d.resting_hr !== null || d.spo2_pct !== null) {
          recovery.run({
            ...base,
            hrv: d.hrv_sdnn_ms,
            rhr: d.resting_hr,
            spo2: d.spo2_pct,
            raw: JSON.stringify({ source: "apple_health", hrv_metric: "sdnn" }),
          });
        }
        if (d.active_energy_kcal !== null || d.avg_hr !== null || d.max_hr !== null) {
          cycle.run({
            ...base,
            kilojoule: d.active_energy_kcal === null ? null : d.active_energy_kcal * KJ_PER_KCAL,
            avg_hr: d.avg_hr === null ? null : Math.round(d.avg_hr),
            max_hr: d.max_hr === null ? null : Math.round(d.max_hr),
            raw: JSON.stringify({ source: "apple_health" }),
          });
        }
        if (d.sleep) {
          const asleep = d.sleep.light_ms + d.sleep.deep_ms + d.sleep.rem_ms;
          sleep.run({
            ...base,
            sleep_id: `apple:${d.date}`,
            in_bed_ms: d.sleep.in_bed_ms,
            light_ms: d.sleep.light_ms,
            deep_ms: d.sleep.deep_ms,
            rem_ms: d.sleep.rem_ms,
            awake_ms: d.sleep.awake_ms,
            efficiency: d.sleep.in_bed_ms > 0 ? Math.min(100, (asleep / d.sleep.in_bed_ms) * 100) : null,
            respiratory_rate: d.respiratory_rate,
            start_local: d.sleep.start_local,
            end_local: d.sleep.end_local,
            raw: JSON.stringify({
              source: "apple_health",
              start: d.sleep.start,
              end: d.sleep.end,
            }),
          });
        } else if (d.respiratory_rate !== null) {
          // Respiratory rate rides on the night's sleep row; with no sleep in
          // this payload, add it to the row already stored for the date.
          db.prepare(
            "UPDATE apple_sleep SET respiratory_rate = ? WHERE sleep_id = ? AND user_id = ?",
          ).run(d.respiratory_rate, `apple:${d.date}`, userId);
        }
        result.upserted += 1;
      }
      // Scores depend on earlier days (baselines, last night's sleep, yesterday's
      // strain), so recalculate from the earliest uploaded day forward, then
      // roll every touched day into the summary.
      const earliest = batch.map((d) => d.date).sort()[0];
      const touched = new Set([...batch.map((d) => d.date), ...recomputeCoachScores(db, userId, earliest, "apple_health")]);
      for (const date of touched) recomputeInDb(db, date, userId);
    });
    tx([...valid.values()]);
  } finally {
    db.close();
  }
  return result;
}
