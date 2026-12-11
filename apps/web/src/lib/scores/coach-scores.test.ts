// @vitest-environment node
//
// Coach's calculated scores for an Apple Watch or Garmin main device: the
// formulas, a real ingest through the apple_* tables and the daily readers,
// and the same days through the garmin_* tables.
import path from "node:path";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import Database from "better-sqlite3";
import { afterAll, beforeAll, describe, expect, it, vi } from "vitest";

vi.mock("server-only", () => ({}));

const tmpRoot = mkdtempSync(path.join(tmpdir(), "apple-scores-"));
const dbFile = path.join(tmpRoot, "test.db");
process.env.WHOOP_DB_PATH = dbFile;
new Database(dbFile).close();

import { openWrite } from "@/lib/db/connection";
import { upsertUserSettings } from "@/lib/db/user_settings";
import { getLatestRecovery, getRecoveryRange } from "@/lib/db/recovery";
import { getSleepRange } from "@/lib/db/sleep";
import { getStrainRange } from "@/lib/db/strain";
import { ingestHealthKitDailyMetrics, refreshAppleDailySummaries } from "@/lib/healthkit/daily-ingest";
import { refreshGarminDailySummaries, writeGarminDays } from "@/lib/garmin/daily-store";
import type { GarminDayRow } from "@/lib/garmin/daily";
import {
  BASE_SLEEP_NEED_MS,
  dayStrain,
  normalCdf,
  recoveryScore,
  sleepConsistency,
  sleepNeed,
  sleepPerformance,
  trimp,
  workoutTrimp,
} from "./coach-scores";

const HOUR = 3_600_000;

describe("formulas", () => {
  it("normal CDF reads 50 at the mean and is symmetric", () => {
    expect(normalCdf(0)).toBeCloseTo(0.5, 6);
    expect(normalCdf(1)).toBeCloseTo(0.8413, 3);
    expect(normalCdf(-1) + normalCdf(1)).toBeCloseTo(1, 6);
  });

  it("strain: a rest day is light, an hour's hard run is high, and it never passes 21", () => {
    const rest = dayStrain({ activeKcal: 350, workouts: [], restHr: 55, maxHr: 190 });
    const run = { duration_sec: 3600, avg_hr: 155, kilojoule: 600 * 4.184, hr_series: null };
    const hard = dayStrain({ activeKcal: 950, workouts: [run], restHr: 55, maxHr: 190 });
    expect(rest).toBeGreaterThan(3);
    expect(rest).toBeLessThan(7);
    expect(hard).toBeGreaterThan(13);
    expect(hard).toBeLessThan(19);
    const absurd = dayStrain({ activeKcal: 9000, workouts: [run, run, run, run], restHr: 55, maxHr: 190 });
    expect(absurd).toBeLessThanOrEqual(21);
    // Nothing measured: no strain rather than a fake 0.
    expect(dayStrain({ activeKcal: null, workouts: [{ duration_sec: 600, avg_hr: null, kilojoule: null, hr_series: null }], restHr: 55, maxHr: 190 })).toBeNull();
  });

  it("strain: a heart-rate series counts each sample, and beats the average when effort varies", () => {
    const steady = { duration_sec: 1200, avg_hr: 150, kilojoule: null, hr_series: null };
    const intervals = {
      ...steady,
      hr_series: JSON.stringify({ interval_sec: 60, start_offset_sec: 0, bpm: [...Array(10).fill(120), ...Array(10).fill(180)] }),
    };
    expect(workoutTrimp(intervals, 55, 190)).toBeGreaterThan(workoutTrimp(steady, 55, 190) as number);
    // A broken series falls back to the average.
    expect(workoutTrimp({ ...steady, hr_series: "{oops" }, 55, 190)).toBeCloseTo(trimp(20, 150, 55, 190), 6);
  });

  it("sleep need: 8 h, plus half of a short night (≤ 1 h), plus up to 45 min after hard strain", () => {
    expect(sleepNeed(null, null).need_ms).toBe(BASE_SLEEP_NEED_MS);
    expect(sleepNeed(7 * HOUR, 5).from_debt_ms).toBe(0.5 * HOUR);
    expect(sleepNeed(3 * HOUR, null).from_debt_ms).toBe(HOUR);
    expect(sleepNeed(9 * HOUR, 8).from_strain_ms).toBe(0);
    expect(sleepNeed(9 * HOUR, 21).from_strain_ms).toBe(45 * 60_000);
    const n = sleepNeed(7 * HOUR, 14.5);
    expect(n.need_ms).toBe(n.from_baseline_ms + n.from_debt_ms + n.from_strain_ms + n.from_nap_ms);
  });

  it("sleep performance is time asleep over need, capped at 100", () => {
    expect(sleepPerformance(6 * HOUR, 8 * HOUR)).toBe(75);
    expect(sleepPerformance(10 * HOUR, 8 * HOUR)).toBe(100);
  });

  it("consistency: identical nights are 100, two hours off is 0, bedtimes wrap past midnight", () => {
    const night = (bed: string, wake: string) => ({ start_local: `2026-03-01T${bed}:00`, end_local: `2026-03-02T${wake}:00` });
    const usual = [night("23:30", "07:00"), night("23:30", "07:00")];
    expect(sleepConsistency(night("23:30", "07:00"), usual)).toBe(100);
    expect(sleepConsistency(night("01:30", "09:00"), usual)).toBe(0);
    // 00:30 is one hour after 23:30, not 23 hours before.
    expect(sleepConsistency(night("00:30", "07:00"), usual)).toBe(75);
    expect(sleepConsistency(night("23:30", "07:00"), usual.slice(0, 1))).toBeNull();
  });

  it("recovery: needs a baseline, reads 50 on a typical day, rises with HRV and falls with resting HR", () => {
    const hrvBaseline = [50, 55, 45, 52, 48, 50];
    const rhrBaseline = [55, 56, 54, 55, 57, 53];
    const at = (hrv: number, rhr: number, sleep: number | null = null) =>
      recoveryScore({ hrv, rhr, hrvBaseline, rhrBaseline, sleepPerformance: sleep });
    expect(recoveryScore({ hrv: 50, rhr: 55, hrvBaseline: [50, 52, 48], rhrBaseline: [55, 54, 56], sleepPerformance: 90 })).toBeNull();
    const typical = at(Math.exp(hrvBaseline.map(Math.log).reduce((a, b) => a + b) / 6), 55);
    expect(typical).toBeGreaterThanOrEqual(48);
    expect(typical).toBeLessThanOrEqual(52);
    expect(at(65, 50)).toBeGreaterThan(80);
    expect(at(35, 62)).toBeLessThan(20);
    expect(at(50, 55, 100)).toBeGreaterThan(at(50, 55, 40) as number);
    for (const [hrv, rhr] of [[500, 30], [5, 120]]) {
      const v = at(hrv, rhr) as number;
      expect(v).toBeGreaterThanOrEqual(1);
      expect(v).toBeLessThanOrEqual(99);
    }
  });
});

// ---- Real ingest ---------------------------------------------------------

const ORDERED = 1;
const SHUFFLED = 2;
const GARMIN = 3;
const GARMIN_RUNNER = 4;

/** Ten days: steady HRV ~50 / RHR ~55, then a great day 9 and a poor day 10, a hard run on day 8. */
function day(n: number, overrides: Record<string, unknown> = {}) {
  const date = `2026-04-${String(n).padStart(2, "0")}`;
  const prev = new Date(Date.UTC(2026, 3, n - 1)).toISOString().slice(0, 10);
  const hrv = [50, 53, 47, 51, 49, 52, 48, 50, 66, 36][n - 1];
  const rhr = [55, 54, 56, 55, 55, 54, 56, 55, 50, 62][n - 1];
  return {
    date,
    sleep: {
      start: `${prev}T23:30:00.000Z`,
      end: `${date}T07:00:00.000Z`,
      start_local: `${prev}T23:30:00`,
      end_local: `${date}T07:00:00`,
      in_bed_ms: 7.5 * HOUR,
      light_ms: 3.5 * HOUR,
      deep_ms: 1.5 * HOUR,
      rem_ms: 1.75 * HOUR,
      awake_ms: 0.75 * HOUR,
    },
    hrv_sdnn_ms: hrv,
    resting_hr: rhr,
    active_energy_kcal: n === 8 ? 1100 : 400,
    avg_hr: 72,
    max_hr: n === 8 ? 186 : 150,
    ...overrides,
  };
}
const DAYS = Array.from({ length: 10 }, (_, i) => day(i + 1));

function scores(userId: number, device: "apple" | "garmin" = "apple") {
  const db = new Database(dbFile, { readonly: true });
  try {
    return {
      recovery: db.prepare(`SELECT date, recovery_score FROM ${device}_recovery WHERE user_id = ? ORDER BY date`).all(userId),
      strain: db.prepare(`SELECT date, strain FROM ${device}_cycles WHERE user_id = ? ORDER BY date`).all(userId),
      sleep: db
        .prepare(`SELECT date, sleep_need_ms, performance, consistency FROM ${device}_sleep WHERE user_id = ? ORDER BY date`)
        .all(userId),
      summary: db
        .prepare(
          `SELECT date, recovery_score, sleep_performance, day_strain FROM ${device}_daily_summary WHERE user_id = ? ORDER BY date`,
        )
        .all(userId),
    };
  } finally {
    db.close();
  }
}

/** The same day as `day(n)`, as Garmin's payloads map it, with Garmin's own figures alongside. */
function garminDay(n: number): GarminDayRow {
  const d = day(n);
  return {
    date: d.date,
    sleep: {
      date: d.date,
      start_ms: Date.parse(d.sleep.start),
      end_ms: Date.parse(d.sleep.end),
      start_local: d.sleep.start_local,
      end_local: d.sleep.end_local,
      in_bed_ms: d.sleep.in_bed_ms,
      light_ms: d.sleep.light_ms,
      deep_ms: d.sleep.deep_ms,
      rem_ms: d.sleep.rem_ms,
      awake_ms: d.sleep.awake_ms,
      sleep_need_ms: 7.25 * HOUR,
      score: 91,
      efficiency: 90,
      respiratory_rate: null,
      disturbances: null,
    },
    hrv: d.hrv_sdnn_ms,
    resting_hr: d.resting_hr,
    body_battery_at_wake: 88,
    max_hr: d.max_hr,
    active_kj: d.active_energy_kcal * 4.184,
    stress_avg: null,
    body_battery_min: null,
    body_battery_max: null,
    steps: null,
  };
}

function write<T>(fn: (db: NonNullable<ReturnType<typeof openWrite>>) => T): T {
  const db = openWrite();
  if (!db) throw new Error("no database");
  try {
    return fn(db);
  } finally {
    db.close();
  }
}

beforeAll(() => {
  openWrite()?.close();
  const db = new Database(dbFile);
  try {
    for (const u of [ORDERED, SHUFFLED, GARMIN, GARMIN_RUNNER]) {
      db.prepare("INSERT OR IGNORE INTO users (id) VALUES (?)").run(u);
    }
  } finally {
    db.close();
  }
  for (const u of [ORDERED, SHUFFLED]) upsertUserSettings({ user_id: u, primary_device: "apple_health" });
  // The hard run on day 8 arrives as a HealthKit workout with a heart-rate series.
  const db2 = new Database(dbFile);
  try {
    for (const u of [ORDERED, SHUFFLED, GARMIN]) {
      db2.prepare(
        `INSERT INTO workouts (user_id, id, date, sport, duration_sec, avg_hr, max_hr, kilojoule, source, hr_series, raw)
         VALUES (?, ?, '2026-04-08', 'Running', 3600, 160, 186, ?, 'healthkit', ?, '{}')`,
      ).run(u, `hk:run-${u}`, 700 * 4.184, JSON.stringify({ interval_sec: 60, start_offset_sec: 0, bpm: Array(60).fill(160) }));
    }
  } finally {
    db2.close();
  }
  // One user uploads in order; the other newest batch first, then the rest
  // scrambled (the phone's backfill batches can land in any order).
  expect(ingestHealthKitDailyMetrics(DAYS, ORDERED).upserted).toBe(10);
  ingestHealthKitDailyMetrics(DAYS.slice(5), SHUFFLED);
  ingestHealthKitDailyMetrics([DAYS[2], DAYS[0], DAYS[4], DAYS[1], DAYS[3]], SHUFFLED);
  // A Garmin user with the same ten days, the newest chunk first as the backfill writes them.
  upsertUserSettings({ user_id: GARMIN, primary_device: "garmin" });
  const garminDays = DAYS.map((_, i) => garminDay(i + 1));
  write((db) => {
    writeGarminDays(db, GARMIN, garminDays.slice(5));
    writeGarminDays(db, GARMIN, garminDays.slice(0, 5));
  });
});

afterAll(() => {
  rmSync(tmpRoot, { recursive: true, force: true });
});

describe("calculated on ingest", () => {
  it("recovery waits for four earlier days, then scores every day", () => {
    const recovery = scores(ORDERED).recovery as { date: string; recovery_score: number | null }[];
    expect(recovery.slice(0, 4).map((r) => r.recovery_score)).toEqual([null, null, null, null]);
    expect(recovery.slice(4).every((r) => typeof r.recovery_score === "number")).toBe(true);
  });

  it("a high-HRV, low-resting-HR morning scores far above a poor one", () => {
    const byDate = new Map(
      (scores(ORDERED).recovery as { date: string; recovery_score: number }[]).map((r) => [r.date, r.recovery_score]),
    );
    expect(byDate.get("2026-04-09")).toBeGreaterThan(75);
    expect(byDate.get("2026-04-10")).toBeLessThan(25);
    const typical = byDate.get("2026-04-08") as number;
    expect(typical).toBeGreaterThan(35);
    expect(typical).toBeLessThan(75);
  });

  it("the hard run raises that day's strain and the next night's sleep need", () => {
    const { strain, sleep } = scores(ORDERED) as {
      strain: { date: string; strain: number }[];
      sleep: { date: string; sleep_need_ms: number; performance: number; consistency: number | null }[];
    };
    const s = new Map(strain.map((r) => [r.date, r.strain]));
    expect(s.get("2026-04-08")).toBeGreaterThan(14);
    expect(s.get("2026-04-07")).toBeLessThan(8);
    const need = new Map(sleep.map((r) => [r.date, r.sleep_need_ms]));
    expect(need.get("2026-04-09")).toBeGreaterThan(need.get("2026-04-08") as number);
    // Same bed and wake times every night: fully consistent once there is history.
    expect(sleep[0].consistency).toBeNull();
    expect(sleep.at(-1)?.consistency).toBe(100);
    // 6.75 h asleep against a need of at least 8 h.
    expect(sleep.every((r) => r.performance > 0 && r.performance <= 85)).toBe(true);
  });

  it("the daily summary carries the scores", () => {
    const { summary, recovery } = scores(ORDERED) as {
      summary: { date: string; recovery_score: number | null; sleep_performance: number; day_strain: number }[];
      recovery: { date: string; recovery_score: number | null }[];
    };
    expect(summary.map((r) => r.recovery_score)).toEqual(recovery.map((r) => r.recovery_score));
    expect(summary.every((r) => typeof r.sleep_performance === "number" && typeof r.day_strain === "number")).toBe(true);
  });

  it("upload order does not matter: a scrambled backfill ends in the same scores", () => {
    expect(scores(SHUFFLED)).toEqual(scores(ORDERED));
  });

  it("the existing readers serve the scores to an Apple Watch main device", () => {
    expect(getLatestRecovery(ORDERED)?.recovery_score).toBeLessThan(25);
    expect(getRecoveryRange(ORDERED, "2026-04-09", "2026-04-09")[0]?.recovery_score).toBeGreaterThan(75);
    expect(getSleepRange(ORDERED, "2026-04-10", "2026-04-10")[0]?.performance).toBeGreaterThan(0);
    expect(getStrainRange(ORDERED, "2026-04-08", "2026-04-08")[0]?.strain).toBeGreaterThan(14);
  });

  it("a workout that lands later updates that day's strain and what follows", () => {
    const before = scores(ORDERED) as { strain: { date: string; strain: number }[]; sleep: { date: string; sleep_need_ms: number }[] };
    const db = new Database(dbFile);
    try {
      db.prepare(
        `INSERT INTO workouts (user_id, id, date, sport, duration_sec, avg_hr, max_hr, kilojoule, source, raw)
         VALUES (?, 'hk:late', '2026-04-03', 'Cycling', 5400, 165, 180, 0, 'healthkit', '{}')`,
      ).run(ORDERED);
    } finally {
      db.close();
    }
    refreshAppleDailySummaries(["2026-04-03"], ORDERED);
    const after = scores(ORDERED) as typeof before;
    const strainOn = (s: typeof before, d: string) => s.strain.find((r) => r.date === d)?.strain as number;
    const needOn = (s: typeof before, d: string) => s.sleep.find((r) => r.date === d)?.sleep_need_ms as number;
    expect(strainOn(after, "2026-04-03")).toBeGreaterThan(strainOn(before, "2026-04-03"));
    expect(needOn(after, "2026-04-04")).toBeGreaterThan(needOn(before, "2026-04-04"));
  });
});

describe("a Garmin main device", () => {
  it("is scored with the same formulas: the same days give the same recovery, strain and sleep as an Apple Watch", () => {
    expect(scores(GARMIN, "garmin")).toEqual(scores(SHUFFLED));
  });

  it("never passes Garmin's own figures off as a score", () => {
    const db = new Database(dbFile, { readonly: true });
    try {
      const recovery = db
        .prepare("SELECT recovery_score, raw FROM garmin_recovery WHERE user_id = ? ORDER BY date")
        .all(GARMIN) as { recovery_score: number | null; raw: string }[];
      // Body Battery was 88 every morning; the first four days still have no score.
      expect(recovery.slice(0, 4).map((r) => r.recovery_score)).toEqual([null, null, null, null]);
      expect(recovery.every((r) => JSON.parse(r.raw).body_battery_at_wake === 88)).toBe(true);
      const sleep = db
        .prepare("SELECT sleep_need_ms, performance, raw FROM garmin_sleep WHERE user_id = ? ORDER BY date")
        .all(GARMIN) as { sleep_need_ms: number; performance: number; raw: string }[];
      for (const night of sleep) {
        // Garmin said 91 and a 7.25 h need; Coach's are asleep over its own need of at least 8 h.
        expect(night.sleep_need_ms).toBeGreaterThanOrEqual(BASE_SLEEP_NEED_MS);
        expect(night.performance).toBeLessThanOrEqual(85);
        expect(JSON.parse(night.raw)).toMatchObject({ garmin_sleep_score: 91, garmin_sleep_need_ms: 7.25 * HOUR });
      }
    } finally {
      db.close();
    }
  });

  it("the existing readers serve the scores", () => {
    expect(getLatestRecovery(GARMIN)?.recovery_score).toBeLessThan(25);
    expect(getRecoveryRange(GARMIN, "2026-04-09", "2026-04-09")[0]?.recovery_score).toBeGreaterThan(75);
    expect(getSleepRange(GARMIN, "2026-04-10", "2026-04-10")[0]?.performance).toBeGreaterThan(0);
    expect(getStrainRange(GARMIN, "2026-04-08", "2026-04-08")[0]?.strain).toBeGreaterThan(14);
  });

  it("a workout that lands later updates that day's strain and what follows", () => {
    const before = scores(GARMIN, "garmin") as {
      strain: { date: string; strain: number }[];
      sleep: { date: string; sleep_need_ms: number }[];
      summary: { date: string; day_strain: number }[];
    };
    write((db) => {
      db.prepare(
        `INSERT INTO workouts (user_id, id, date, sport, duration_sec, avg_hr, max_hr, kilojoule, source, raw)
         VALUES (?, 'garmin:late', '2026-04-03', 'Cycling', 5400, 165, 180, 0, 'garmin', '{}')`,
      ).run(GARMIN);
      refreshGarminDailySummaries(db, ["2026-04-03"], GARMIN);
    });
    const after = scores(GARMIN, "garmin") as typeof before;
    const strainOn = (s: typeof before, d: string) => s.strain.find((r) => r.date === d)?.strain as number;
    const needOn = (s: typeof before, d: string) => s.sleep.find((r) => r.date === d)?.sleep_need_ms as number;
    expect(strainOn(after, "2026-04-03")).toBeGreaterThan(strainOn(before, "2026-04-03"));
    expect(needOn(after, "2026-04-04")).toBeGreaterThan(needOn(before, "2026-04-04"));
    expect(after.summary.find((r) => r.date === "2026-04-03")?.day_strain).toBe(strainOn(after, "2026-04-03"));
  });

  it("takes a Garmin activity's calories out of the day's active energy, so a run is not counted twice", () => {
    const run = { duration_sec: 3600, avg_hr: 160, hr_series: null };
    write((db) => {
      // A Garmin-only run: its calories are on garmin_activities, not on the workout row.
      db.prepare(
        `INSERT INTO workouts (user_id, id, date, sport, duration_sec, avg_hr, max_hr, source, raw)
         VALUES (?, 'garmin:77', '2026-04-08', 'Running', ?, ?, 186, 'garmin', '{}')`,
      ).run(GARMIN_RUNNER, run.duration_sec, run.avg_hr);
      db.prepare(
        `INSERT INTO garmin_activities (user_id, activity_id, start_utc, duration_sec, calories, workout_id, synced_at)
         VALUES (?, '77', '2026-04-08T12:00:00Z', ?, 700, 'garmin:77', '2026-04-08T14:00:00Z')`,
      ).run(GARMIN_RUNNER, run.duration_sec);
      writeGarminDays(db, GARMIN_RUNNER, [garminDay(8)]);
    });
    const db = new Database(dbFile, { readonly: true });
    try {
      const { strain } = db
        .prepare("SELECT strain FROM garmin_cycles WHERE user_id = ? AND date = '2026-04-08'")
        .get(GARMIN_RUNNER) as { strain: number };
      const day8 = garminDay(8);
      const expected = (kilojoule: number | null) =>
        dayStrain({
          activeKcal: 1100,
          workouts: [{ ...run, kilojoule }],
          restHr: day8.resting_hr as number,
          maxHr: day8.max_hr as number,
        });
      expect(strain).toBe(expected(700 * 4.184));
      expect(strain).toBeLessThan(expected(null) as number);
    } finally {
      db.close();
    }
  });
});
