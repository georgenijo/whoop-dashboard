// @vitest-environment node
//
// Apple Health (Apple Watch) as a main device: ingest of per-day aggregates,
// the forDaily branch that serves them, and the existing daily readers on top.
// Real temp SQLite file, several users.
import path from "node:path";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import Database from "better-sqlite3";
import { afterAll, afterEach, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";

vi.mock("server-only", () => ({}));

const tmpRoot = mkdtempSync(path.join(tmpdir(), "apple-daily-"));
const dbFile = path.join(tmpRoot, "test.db");
process.env.WHOOP_DB_PATH = dbFile;
new Database(dbFile).close();

import { openWrite } from "./connection";
import { forDaily, getDailySource, setPrimaryDevice, toAppleDailySql } from "./daily-source";
import { getConnectedDevices } from "./connected-devices";
import { getLatestRecovery, getRecoveryRange, getRecoveryTrend } from "./recovery";
import { getLatestSleep, getNaps, getSleepRange, getSleepTrend } from "./sleep";
import { getLatestCycle, getStrainTrend } from "./strain";
import { getDailySummary, getHealthContext, getOverview } from "./summary";
import { getPRStats, getRecordSeries } from "./prs";
import { getRecoveryLinksRange } from "./recovery-drivers";
import { buildMorningBrief } from "./morning-brief";
import { upsertUserSettings } from "./user_settings";
import {
  ingestHealthKitDailyMetrics,
  refreshAppleDailySummaries,
  validateDailyMetrics,
} from "@/lib/healthkit/daily-ingest";
import { buildCursorSystemPrompt, buildSystemPrompt, mainDeviceDirective } from "@/lib/coach/prompts";
import { executeTool } from "@/lib/coach/tools";
import { newToolTurnState } from "@/lib/coach/tool-turn-state";

const APPLE_A = 1; // apple main, also has Whoop rows (must never be served)
const APPLE_B = 2; // apple main, different data
const WHOOP_USER = 3; // whoop main, also pushed Apple rows (must never be served)
const NOBODY = 4;

const SLEEP_1 = {
  start: "2026-03-01T23:10:00.000Z",
  end: "2026-03-02T06:40:00.000Z",
  start_local: "2026-03-01T23:10:00",
  end_local: "2026-03-02T06:40:00",
  in_bed_ms: 27_000_000,
  light_ms: 13_000_000,
  deep_ms: 5_000_000,
  rem_ms: 6_000_000,
  awake_ms: 3_000_000,
};

const DAY_1 = {
  date: "2026-03-02",
  sleep: SLEEP_1,
  hrv_sdnn_ms: 48.5,
  resting_hr: 52,
  respiratory_rate: 14.2,
  spo2_pct: 96.5,
  active_energy_kcal: 620,
  avg_hr: 71,
  max_hr: 168,
};
const DAY_0 = { date: "2026-03-01", resting_hr: 55, hrv_sdnn_ms: 41, active_energy_kcal: 480 };

const rows = <T,>(sql: string, ...p: unknown[]) => {
  const db = new Database(dbFile);
  try {
    return db.prepare(sql).all(...p) as T[];
  } finally {
    db.close();
  }
};

const run = (sql: string, ...p: unknown[]) => {
  const db = new Database(dbFile);
  try {
    db.prepare(sql).run(...p);
  } finally {
    db.close();
  }
};

beforeAll(() => {
  openWrite()?.close();
  const db = new Database(dbFile);
  try {
    for (const u of [APPLE_A, APPLE_B, WHOOP_USER, NOBODY]) {
      db.prepare("INSERT OR IGNORE INTO users (id) VALUES (?)").run(u);
    }
    for (const u of [APPLE_A, WHOOP_USER]) {
      db.prepare(
        "INSERT INTO recovery (user_id, date, recovery_score, hrv, rhr) VALUES (?, '2026-03-02', 81, 70, 45)",
      ).run(u);
      db.prepare("INSERT INTO cycles (user_id, date, strain, kilojoule) VALUES (?, '2026-03-02', 12, 9000)").run(u);
      db.prepare(
        "INSERT INTO sleep (user_id, sleep_id, date, in_bed_ms, light_ms, deep_ms, rem_ms, performance, nap) VALUES (?, ?, '2026-03-02', 28000000, 12000000, 6000000, 6000000, 90, 0)",
      ).run(u, `w-${u}`);
      db.prepare("INSERT INTO daily_summary (user_id, date, recovery_score, hrv_ms) VALUES (?, '2026-03-02', 81, 70)").run(u);
    }
    db.prepare(
      "INSERT INTO integrations (user_id, provider, access_token, refresh_token, expires_at, updated_at) VALUES (?, 'whoop', 'a', 'r', '2030-01-01T00:00:00Z', '2026-03-02T00:00:00Z')",
    ).run(WHOOP_USER);
    db.prepare(
      "INSERT INTO workouts (user_id, id, date, sport, duration_sec, source, raw) VALUES (?, 'hk:1', '2026-03-02', 'Running', 1800, 'healthkit', '{}')",
    ).run(APPLE_A);
  } finally {
    db.close();
  }
  upsertUserSettings({ user_id: APPLE_A, primary_device: "apple_health" });
  upsertUserSettings({ user_id: APPLE_B, primary_device: "apple_health" });
  upsertUserSettings({ user_id: WHOOP_USER, primary_device: "whoop" });
  expect(ingestHealthKitDailyMetrics([DAY_0, DAY_1], APPLE_A)).toEqual({ upserted: 2, skipped: 0 });
  expect(
    ingestHealthKitDailyMetrics(
      [{ date: "2026-03-02", hrv_sdnn_ms: 99, resting_hr: 40, active_energy_kcal: 100 }],
      APPLE_B,
    ),
  ).toEqual({ upserted: 1, skipped: 0 });
  ingestHealthKitDailyMetrics([{ date: "2026-03-02", hrv_sdnn_ms: 33, resting_hr: 61 }], WHOOP_USER);
});

afterAll(() => {
  rmSync(tmpRoot, { recursive: true, force: true });
});

beforeEach(() => {
  process.env.MULTI_DEVICE = "1";
});
afterEach(() => {
  delete process.env.MULTI_DEVICE;
});

describe("validateDailyMetrics", () => {
  const now = Date.parse("2026-03-10T12:00:00Z");
  const bad: [string, unknown][] = [
    ["not an object", "x"],
    ["array", []],
    ["null", null],
    ["missing date", { resting_hr: 50 }],
    ["malformed date", { date: "03/02/2026", resting_hr: 50 }],
    ["impossible date", { date: "2026-02-30", resting_hr: 50 }],
    ["far future", { date: "2027-01-01", resting_hr: 50 }],
    ["before 2015", { date: "2010-01-01", resting_hr: 50 }],
    ["no metric at all", { date: "2026-03-02" }],
    ["only nulls", { date: "2026-03-02", resting_hr: null, sleep: null }],
    ["string metric", { date: "2026-03-02", resting_hr: "52" }],
    ["NaN metric", { date: "2026-03-02", resting_hr: Number.NaN }],
    ["resting hr too high", { date: "2026-03-02", resting_hr: 400 }],
    ["hrv negative", { date: "2026-03-02", hrv_sdnn_ms: -3 }],
    ["spo2 as fraction", { date: "2026-03-02", spo2_pct: 0.96 }],
    ["negative energy", { date: "2026-03-02", active_energy_kcal: -1 }],
    ["sleep not an object", { date: "2026-03-02", sleep: 5 }],
    ["sleep ends before it starts", { date: "2026-03-02", sleep: { ...SLEEP_1, end: SLEEP_1.start } }],
    ["sleep longer than a day", { date: "2026-03-02", sleep: { ...SLEEP_1, start: "2026-02-28T00:00:00Z" } }],
    ["stages exceed in-bed", { date: "2026-03-02", sleep: { ...SLEEP_1, light_ms: 99_000_000 } }],
    ["negative stage", { date: "2026-03-02", sleep: { ...SLEEP_1, deep_ms: -1 } }],
    ["missing stage", { date: "2026-03-02", sleep: { ...SLEEP_1, rem_ms: undefined } }],
    ["bad local time", { date: "2026-03-02", sleep: { ...SLEEP_1, start_local: "last night" } }],
  ];
  it.each(bad)("rejects %s", (_name, input) => {
    expect(validateDailyMetrics(input, now)).toBeNull();
  });

  it("accepts a full day and a minimal one", () => {
    expect(validateDailyMetrics(DAY_1, now)?.sleep?.light_ms).toBe(13_000_000);
    expect(validateDailyMetrics({ date: "2026-03-02", resting_hr: 50 }, now)).toMatchObject({
      date: "2026-03-02",
      resting_hr: 50,
      sleep: null,
      hrv_sdnn_ms: null,
    });
  });

  it("ignores unknown fields instead of storing them", () => {
    const v = validateDailyMetrics({ date: "2026-03-02", resting_hr: 50, user_id: 99, recovery_score: 100 }, now);
    expect(v).not.toBeNull();
    expect(v).not.toHaveProperty("user_id");
    expect(v).not.toHaveProperty("recovery_score");
  });
});

describe("ingestHealthKitDailyMetrics", () => {
  it("skips invalid rows, writes valid ones, and gives no recovery score without a baseline", () => {
    const res = ingestHealthKitDailyMetrics(
      [{ date: "2026-03-05", resting_hr: 50 }, { date: "nope", resting_hr: 50 }, { date: "2026-03-06" }],
      NOBODY,
    );
    expect(res).toEqual({ upserted: 1, skipped: 2 });
    const r = rows<{ recovery_score: number | null; skin_temp: number | null; rhr: number }>(
      "SELECT recovery_score, skin_temp, rhr FROM apple_recovery WHERE user_id = ?",
      NOBODY,
    );
    expect(r).toEqual([{ recovery_score: null, skin_temp: null, rhr: 50 }]);
    run("DELETE FROM apple_recovery WHERE user_id = ?", NOBODY);
    run("DELETE FROM apple_daily_summary WHERE user_id = ?", NOBODY);
  });

  it("maps a day onto the Whoop-shaped tables", () => {
    const sleep = rows<Record<string, unknown>>(
      "SELECT * FROM apple_sleep WHERE user_id = ? AND date = '2026-03-02'",
      APPLE_A,
    );
    expect(sleep).toHaveLength(1);
    expect(sleep[0]).toMatchObject({
      sleep_id: "apple:2026-03-02",
      in_bed_ms: 27_000_000,
      light_ms: 13_000_000,
      deep_ms: 5_000_000,
      rem_ms: 6_000_000,
      awake_ms: 3_000_000,
      respiratory_rate: 14.2,
      nap: 0,
      // Coach's calculated scores: 6.7 h asleep against an 8 h need (no debt,
      // and the day before was a light 6.3 strain); no earlier nights to
      // measure consistency against.
      performance: 83,
      sleep_need_ms: 28_800_000,
      need_from_baseline_ms: 28_800_000,
      need_from_debt_ms: 0,
      need_from_strain_ms: 0,
      consistency: null,
      start_local: "2026-03-01T23:10:00",
    });
    expect(sleep[0].efficiency).toBeCloseTo((24 / 27) * 100, 5);
    const cycle = rows<{ strain: number | null; kilojoule: number; avg_hr: number; max_hr: number }>(
      "SELECT strain, kilojoule, avg_hr, max_hr FROM apple_cycles WHERE user_id = ? AND date = '2026-03-02'",
      APPLE_A,
    )[0];
    // 620 active kcal and a run with no heart rate: everyday load only.
    expect(cycle.strain).toBe(7.8);
    expect(cycle.kilojoule).toBeCloseTo(620 * 4.184, 3);
    expect([cycle.avg_hr, cycle.max_hr]).toEqual([71, 168]);
    const summary = rows<Record<string, number | null>>(
      "SELECT * FROM apple_daily_summary WHERE user_id = ? AND date = '2026-03-02'",
      APPLE_A,
    )[0];
    expect(summary).toMatchObject({
      // Two days are not a baseline yet, so recovery is still calibrating.
      recovery_score: null,
      day_strain: 7.8,
      sleep_performance: 83,
      hrv_ms: 48.5,
      resting_hr: 52,
      workouts_count: 1,
    });
    expect(summary.sleep_hours).toBeCloseTo(24_000_000 / 3_600_000, 5);
  });

  it("is idempotent: replaying the same payload changes nothing", () => {
    const snapshot = () =>
      ["apple_recovery", "apple_cycles", "apple_sleep"].map((t) =>
        rows(`SELECT * FROM ${t} WHERE user_id = ? ORDER BY date`, APPLE_A),
      );
    const summary = () =>
      rows<Record<string, unknown>>("SELECT * FROM apple_daily_summary WHERE user_id = ? ORDER BY date", APPLE_A).map(
        (r) => ({ ...r, computed_at: undefined }),
      );
    const before = [snapshot(), summary()];
    expect(ingestHealthKitDailyMetrics([DAY_0, DAY_1, DAY_1], APPLE_A)).toEqual({ upserted: 2, skipped: 0 });
    expect([snapshot(), summary()]).toEqual(before);
  });

  it("a replay that omits a value keeps the stored one; a sent value wins", () => {
    ingestHealthKitDailyMetrics([{ date: "2026-03-02", resting_hr: 50 }], APPLE_A);
    const r = rows<{ hrv: number; rhr: number; spo2: number }>(
      "SELECT hrv, rhr, spo2 FROM apple_recovery WHERE user_id = ? AND date = '2026-03-02'",
      APPLE_A,
    )[0];
    expect(r).toEqual({ hrv: 48.5, rhr: 50, spo2: 96.5 });
    ingestHealthKitDailyMetrics([{ date: "2026-03-02", resting_hr: 52 }], APPLE_A);
    expect(
      rows<{ rhr: number }>("SELECT rhr FROM apple_recovery WHERE user_id = ? AND date = '2026-03-02'", APPLE_A)[0].rhr,
    ).toBe(52);
  });

  it("is tenant-scoped: each user only ever writes their own rows", () => {
    const owners = (t: string) => rows<{ user_id: number }>(`SELECT DISTINCT user_id FROM ${t} ORDER BY user_id`).map((r) => r.user_id);
    expect(owners("apple_recovery")).toEqual([APPLE_A, APPLE_B, WHOOP_USER]);
    expect(rows<{ hrv: number }>("SELECT hrv FROM apple_recovery WHERE user_id = ? AND date = '2026-03-02'", APPLE_B)[0].hrv).toBe(99);
    expect(rows<{ hrv: number }>("SELECT hrv FROM apple_recovery WHERE user_id = ? AND date = '2026-03-02'", APPLE_A)[0].hrv).toBe(48.5);
  });

  it("does not touch the Whoop tables", () => {
    expect(rows<{ recovery_score: number; hrv: number }>("SELECT recovery_score, hrv FROM recovery WHERE user_id = ?", APPLE_A)).toEqual([
      { recovery_score: 81, hrv: 70 },
    ]);
    expect(rows("SELECT 1 FROM daily_summary WHERE user_id = ? AND date = '2026-03-01'", APPLE_A)).toEqual([]);
  });

  it("refreshAppleDailySummaries refreshes only existing rows", () => {
    const db = new Database(dbFile);
    db.prepare(
      "INSERT INTO workouts (user_id, id, date, sport, duration_sec, source, raw) VALUES (?, 'hk:2', '2026-03-02', 'Cycling', 900, 'healthkit', '{}')",
    ).run(APPLE_A);
    db.close();
    refreshAppleDailySummaries(["2026-03-02", "2026-03-20"], APPLE_A);
    expect(
      rows<{ workouts_count: number }>("SELECT workouts_count FROM apple_daily_summary WHERE user_id = ? AND date = '2026-03-02'", APPLE_A)[0]
        .workouts_count,
    ).toBe(2);
    expect(rows("SELECT 1 FROM apple_daily_summary WHERE user_id = ? AND date = '2026-03-20'", APPLE_A)).toEqual([]);
    const cleanup = new Database(dbFile);
    cleanup.prepare("DELETE FROM workouts WHERE id = 'hk:2'").run();
    cleanup.close();
    refreshAppleDailySummaries(["2026-03-02"], APPLE_A);
  });
});

describe("toAppleDailySql", () => {
  it("renames only tables after FROM/JOIN, never columns or lookalike names", () => {
    expect(toAppleDailySql("SELECT cycles, recovery_score FROM sleep s WHERE s.user_id = ?")).toBe(
      "SELECT cycles, recovery_score FROM apple_sleep s WHERE s.user_id = ?",
    );
    expect(toAppleDailySql("SELECT 1 FROM recovery r JOIN cycles c ON c.date = r.date WHERE r.user_id = ?")).toBe(
      "SELECT 1 FROM apple_recovery r JOIN apple_cycles c ON c.date = r.date WHERE r.user_id = ?",
    );
    expect(toAppleDailySql("SELECT date FROM daily_summary WHERE user_id = ?")).toContain("FROM apple_daily_summary");
    expect(toAppleDailySql("SELECT 1 FROM workouts WHERE user_id = ?")).toBe("SELECT 1 FROM workouts WHERE user_id = ?");
    expect(toAppleDailySql("SELECT 1 FROM whoop_cycle_steps WHERE user_id = ?")).toBe(
      "SELECT 1 FROM whoop_cycle_steps WHERE user_id = ?",
    );
  });
});

describe("forDaily for an Apple Health main device", () => {
  it("serves Apple rows and never the same user's Whoop rows", () => {
    expect(getDailySource(APPLE_A)).toBe("apple_health");
    const rec = forDaily(APPLE_A).all<{ recovery_score: number | null; hrv: number }>(
      "SELECT recovery_score, hrv FROM recovery WHERE date = '2026-03-02' AND user_id = ?",
    );
    expect(rec).toEqual([{ recovery_score: null, hrv: 48.5 }]);
    // The Whoop row is still there, untouched, for a Whoop-main read.
    expect(rows("SELECT recovery_score FROM recovery WHERE user_id = ?", APPLE_A)).toEqual([{ recovery_score: 81 }]);
  });

  it("serves Whoop rows and never Apple rows to a Whoop main device", () => {
    expect(getDailySource(WHOOP_USER)).toBe("whoop");
    expect(getLatestRecovery(WHOOP_USER)).toMatchObject({ recovery_score: 81, hrv: 70 });
    expect(getRecoveryRange(WHOOP_USER, "2026-01-01", "2026-12-31")).toHaveLength(1);
    expect(getLatestSleep(WHOOP_USER)?.performance).toBe(90);
    expect(getDailySummary(WHOOP_USER, "2026-01-01", "2026-12-31")[0].hrv_ms).toBe(70);
  });

  it("never mixes tenants", () => {
    expect(getLatestRecovery(APPLE_B)).toMatchObject({ hrv: 99, rhr: 40 });
    expect(getRecoveryRange(APPLE_B, "2026-01-01", "2026-12-31")).toHaveLength(1);
    expect(getLatestRecovery(NOBODY)).toBeNull();
    expect(getLatestSleep(APPLE_B)).toBeNull();
  });

  it("does not expose the raw handle that could bypass the table rewrite", () => {
    expect(forDaily(APPLE_A).read(() => "x")).toBeNull();
  });

  it("with the flag off every user is Whoop-sourced, as before", () => {
    delete process.env.MULTI_DEVICE;
    expect(getDailySource(APPLE_A)).toBe("whoop");
    expect(getLatestRecovery(APPLE_A)).toMatchObject({ recovery_score: 81, hrv: 70 });
    expect(getLatestSleep(APPLE_A)?.performance).toBe(90);
    expect(getLatestCycle(APPLE_A)?.strain).toBe(12);
    // And with it off, a user with no Whoop data still reads nothing.
    expect(getLatestRecovery(APPLE_B)).toBeNull();
  });
});

describe("existing daily readers on an Apple Health main device", () => {
  it("recovery readers: no score while calibrating, HRV and RHR are Apple's", () => {
    expect(getLatestRecovery(APPLE_A)).toEqual({
      date: "2026-03-02",
      recovery_score: null,
      hrv: 48.5,
      rhr: 52,
      spo2: 96.5,
      skin_temp: null,
    });
    expect(getRecoveryTrend(APPLE_A, 30).map((r) => r.date)).toEqual(["2026-03-01", "2026-03-02"]);
  });

  it("sleep readers: stages, efficiency and Coach's performance, no naps", () => {
    const s = getLatestSleep(APPLE_A);
    expect(s).toMatchObject({
      date: "2026-03-02",
      in_bed_ms: 27_000_000,
      light_ms: 13_000_000,
      deep_ms: 5_000_000,
      rem_ms: 6_000_000,
      awake_ms: 3_000_000,
      performance: 83,
      sleep_need_ms: 28_800_000,
      respiratory_rate: 14.2,
      start_local: "2026-03-01T23:10:00",
    });
    expect(getSleepTrend(APPLE_A, 30)).toHaveLength(1);
    expect(getSleepRange(APPLE_A, "2026-03-01", "2026-03-03")).toHaveLength(1);
    expect(getNaps(APPLE_A, "2026-01-01", "2026-12-31")).toEqual([]);
  });

  it("strain readers: activity energy, heart rate and Coach's strain", () => {
    expect(getLatestCycle(APPLE_A)).toMatchObject({ date: "2026-03-02", strain: 7.8, avg_hr: 71, max_hr: 168 });
    expect(getStrainTrend(APPLE_A, 30)).toHaveLength(2);
  });

  it("summary, overview, PRs, record series and recovery links", () => {
    const sum = getDailySummary(APPLE_A, "2026-03-01", "2026-03-02");
    expect(sum.map((d) => d.date)).toEqual(["2026-03-01", "2026-03-02"]);
    expect(sum[1]).toMatchObject({ recovery_score: null, day_strain: 7.8, hrv_ms: 48.5, resting_hr: 52 });
    expect(getOverview(APPLE_A, 30).hasData).toBe(true);
    const prs = getPRStats(APPLE_A);
    expect(prs.bestHRV?.value).toBe(48.5);
    expect(prs.lowestRHR?.value).toBe(52);
    expect(prs.loggingStreak).toBeTruthy();
    expect(getRecordSeries(APPLE_A).hrv.length).toBeGreaterThan(0);
    const links = getRecoveryLinksRange(APPLE_A, "2026-03-01", "2026-03-03");
    expect(links.length).toBeGreaterThan(0);
  });

  it("PR stats follow a new ingest (the cache counter is bumped by the Apple tables)", () => {
    expect(getPRStats(APPLE_A).bestHRV?.value).toBe(48.5);
    ingestHealthKitDailyMetrics([{ date: "2026-03-03", hrv_sdnn_ms: 77 }], APPLE_A);
    expect(getPRStats(APPLE_A).bestHRV?.value).toBe(77);
  });

  it("the Coach health context names Apple Health and flags SDNN, with no Whoop numbers", () => {
    const ctx = getHealthContext(APPLE_A, 30);
    expect(ctx).toContain("APPLE HEALTH DATA");
    expect(ctx).toContain("SDNN");
    expect(ctx).not.toContain("WHOOP DATA");
    expect(ctx).not.toContain("81%");
    expect(getHealthContext(WHOOP_USER, 30)).toContain("WHOOP DATA");
  });

  it("the morning brief reports Apple Health as the source", () => {
    const db = new Database(dbFile);
    db.prepare("UPDATE users SET apple_sub = 'sub-apple', timezone = 'UTC' WHERE id = ?").run(APPLE_A);
    db.close();
    const { brief } = buildMorningBrief({
      userId: APPLE_A,
      binding: { kind: "account_subject", value: "sub-apple" },
      now: new Date("2026-03-02T12:00:00Z"),
    });
    expect(brief.metrics.hrv).toMatchObject({ value: 48.5, source: "apple_health" });
    expect(brief.metrics.resting_heart_rate).toMatchObject({ value: 52, source: "apple_health" });
    expect(brief.metrics.sleep_duration.source).toBe("apple_health");
    expect(brief.metrics.recovery_score.value).toBeNull();
    expect(brief.metrics.strain).toMatchObject({ value: 7.8, source: "apple_health" });
    const sources = Object.values(brief.metrics).map((m) => m.source);
    expect(sources).not.toContain("whoop");
  });
});

describe("connected devices", () => {
  it("counts a daily-metrics row alone as Apple Health connected, and names the HRV statistic", () => {
    const only = getConnectedDevices(APPLE_B);
    const apple = only.devices.find((d) => d.id === "apple_health");
    expect(apple).toMatchObject({ connected: true, is_main: true, last_data_date: "2026-03-02" });
    expect(only.main_device).toBe("apple_health");
    expect(only.hrv_metric).toBe("sdnn");
    expect(getConnectedDevices(WHOOP_USER).hrv_metric).toBe("rmssd");
    expect(getConnectedDevices(NOBODY).devices.find((d) => d.id === "apple_health")?.connected).toBe(false);
    expect(getConnectedDevices(NOBODY).hrv_metric).toBeNull();
  });

  it("can be chosen as main once a daily row exists", () => {
    setPrimaryDevice(WHOOP_USER, "apple_health");
    try {
      expect(getConnectedDevices(WHOOP_USER).main_device).toBe("apple_health");
      expect(getLatestRecovery(WHOOP_USER)).toMatchObject({ hrv: 33, rhr: 61, recovery_score: null });
    } finally {
      setPrimaryDevice(WHOOP_USER, "whoop");
    }
    expect(getLatestRecovery(WHOOP_USER)?.recovery_score).toBe(81);
  });
});

describe("Coach prompt", () => {
  it("tells the model about an Apple Health main device and only then", () => {
    expect(mainDeviceDirective("whoop")).toBe("");
    expect(mainDeviceDirective(null)).toBe("");
    const note = mainDeviceDirective("apple_health");
    expect(note).toMatch(/SDNN/);
    expect(note).toMatch(/null/);
    const withApple = buildSystemPrompt(new Date("2026-03-02T12:00:00Z"), null, null, "km", "UTC", "apple_health");
    const withWhoop = buildSystemPrompt(new Date("2026-03-02T12:00:00Z"), null, null, "km", "UTC", "whoop");
    expect(withApple.some((b) => b.text.includes("Apple Watch (Apple Health)"))).toBe(true);
    expect(withWhoop.some((b) => b.text.includes("Apple Watch (Apple Health)"))).toBe(false);
    expect(withApple.at(-1)).toEqual(withWhoop.at(-1));
    expect(buildCursorSystemPrompt(new Date(), null, null, "km", "UTC", "apple_health")).toContain("SDNN");
    expect(buildCursorSystemPrompt(new Date(), null, null, "km", "UTC")).not.toContain("SDNN");
  });
});

describe("Coach steps follow the device the user actually has", () => {
  const STEPS_ONLY = 5; // no main device, only Apple Health steps

  type StepsResult = { rows: { date: string; steps: number; source: string }[]; _meta: { source: string } };
  const ask = async (userId: number, tool: "query_steps" | "query_daily_snapshot", source?: string | null) => {
    const input = { start_date: "2026-03-01", end_date: "2026-03-02", ...(source === undefined ? {} : { source }) };
    const result = (await executeTool(tool, input, { userId, turnState: newToolTurnState() })) as
      StepsResult | { steps: StepsResult };
    return "steps" in result ? result.steps : result;
  };

  beforeAll(() => {
    run("INSERT OR IGNORE INTO users (id) VALUES (?)", STEPS_ONLY);
    for (const [user, steps] of [[APPLE_A, 8400], [WHOOP_USER, 1111], [STEPS_ONLY, 5000]]) {
      run("INSERT INTO daily_steps (user_id, date, steps, source) VALUES (?, '2026-03-02', ?, 'apple_health')", user, steps);
    }
    // APPLE_A also has old Whoop steps; the main device still wins.
    for (const [user, steps] of [[APPLE_A, 999], [WHOOP_USER, 7200]]) {
      run(
        "INSERT INTO whoop_cycle_steps (user_id, cycle_id, date, cycle_start, cycle_end, step_count) VALUES (?, ?, '2026-03-02', '2026-03-02T06:00:00Z', '2026-03-03T06:00:00Z', ?)",
        user, 100 + user, steps,
      );
    }
  });

  it("reads Apple Health for an Apple Watch user, in both tools", async () => {
    for (const tool of ["query_steps", "query_daily_snapshot"] as const) {
      const steps = await ask(APPLE_A, tool);
      expect(steps._meta.source).toBe("apple_health");
      expect(steps.rows.map((r) => r.steps)).toEqual([8400]);
    }
    expect((await ask(APPLE_A, "query_steps", null))._meta.source).toBe("apple_health");
  });

  it("keeps WHOOP for a Whoop user, who can still ask for Apple Health by name", async () => {
    for (const tool of ["query_steps", "query_daily_snapshot"] as const) {
      const steps = await ask(WHOOP_USER, tool);
      expect(steps._meta.source).toBe("whoop");
      expect(steps.rows.map((r) => r.steps)).toEqual([7200]);
    }
    expect((await ask(WHOOP_USER, "query_steps", "apple_health")).rows.map((r) => r.steps)).toEqual([1111]);
  });

  it("uses whatever source holds the steps when there is no main device", async () => {
    const steps = await ask(STEPS_ONLY, "query_steps");
    expect(steps._meta.source).toBe("apple_health");
    expect(steps.rows.map((r) => r.steps)).toEqual([5000]);
  });
});
