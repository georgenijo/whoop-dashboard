// @vitest-environment node
//
// Garmin as a main device: the daily sync into the garmin_* tables, the forDaily
// branch that serves them, and the connected-devices read model. Real temp
// SQLite file, several users, synthetic fixtures shaped like the Personal API.
import { readFileSync, mkdtempSync, rmSync } from "node:fs";
import path from "node:path";
import { tmpdir } from "node:os";
import Database from "better-sqlite3";
import { afterAll, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";

vi.mock("server-only", () => ({}));

const tmpRoot = mkdtempSync(path.join(tmpdir(), "garmin-daily-"));
const dbFile = path.join(tmpRoot, "test.db");
process.env.WHOOP_DB_PATH = dbFile;
process.env.VAULT_KEY = Buffer.alloc(32, 7).toString("base64");
new Database(dbFile).close();

import { closeConnections, openWrite } from "@/lib/db/connection";
import { forDaily, getDailySource, setPrimaryDevice, toGarminDailySql } from "@/lib/db/daily-source";
import { getConnectedDevices, setMainDevice } from "@/lib/db/connected-devices";
import { upsertIntegration } from "@/lib/db/integrations";
import { getLatestRecovery, getRecoveryRange, getRecoveryTrend } from "@/lib/db/recovery";
import { getLatestSleep } from "@/lib/db/sleep";
import { getLatestCycle } from "@/lib/db/strain";
import { getDailySummary, getHealthContext } from "@/lib/db/summary";
import { buildMorningBrief } from "@/lib/db/morning-brief";
import { ingestHealthKitDailyMetrics } from "@/lib/healthkit/daily-ingest";
import { mainDeviceDirective } from "@/lib/coach/prompts";
import { upsertUserSettings } from "@/lib/db/user_settings";
import { clearGarminDailyState, GARMIN_DAILY_INCREMENTAL_DAYS, syncGarminDaily } from "./daily-sync";
import { clearGarminTokenCache, runGarminSync, saveGarminKey } from "./sync";

const GARMIN_A = 1; // garmin main
const GARMIN_B = 2; // garmin main, different data
const WHOOP_USER = 3; // whoop main, also has Garmin rows (must never be served)
const APPLE_USER = 4; // apple main, also has Garmin rows (must never be served)
const NOBODY = 5;
const NOW = new Date("2025-03-18T12:00:00Z");

const fixture = (name: string): unknown =>
  JSON.parse(readFileSync(path.join(__dirname, "__fixtures__", "daily", name), "utf8"));

type Served = { [kind in "sleep" | "hrv" | "summaries" | "bb"]?: unknown };

/** A fetch that answers the four daily endpoints, and records every URL. */
function garminFetch(served: Served = {}, status: Partial<Record<string, number>> = {}) {
  const urls: string[] = [];
  const exp = Math.floor(Date.now() / 1000) + 86_400;
  const b64 = (o: unknown) => Buffer.from(JSON.stringify(o)).toString("base64url");
  const token = `${b64({ alg: "RS256" })}.${b64({ exp })}.sig`;
  const body: Required<Served> = {
    sleep: served.sleep ?? fixture("sleep-summaries.json"),
    hrv: served.hrv ?? fixture("hrv-summaries.json"),
    summaries: served.summaries ?? fixture("daily-summaries.json"),
    bb: served.bb ?? fixture("body-battery.json"),
  };
  const impl = vi.fn(async (input: RequestInfo | URL) => {
    const url = String(input);
    urls.push(url);
    if (url.includes("personalapitoken-service")) {
      return new Response(token, { headers: { "content-type": "text/plain" } });
    }
    const kind = url.includes("dailySleepSummariesByDate")
      ? "sleep"
      : url.includes("/hrv-service/")
        ? "hrv"
        : url.includes("dailysummaries")
          ? "summaries"
          : url.includes("bodyBattery")
            ? "bb"
            : null;
    if (!kind) return Response.json([]); // activities, VO2 max
    const code = status[kind];
    if (code && code >= 400) return new Response("{}", { status: code });
    return Response.json(body[kind]);
  });
  return { fetchImpl: impl as unknown as typeof fetch, urls };
}

const rows = <T = Record<string, unknown>>(sql: string, ...p: unknown[]) => {
  const db = new Database(dbFile, { readonly: true });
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

const TABLES = ["garmin_recovery", "garmin_cycles", "garmin_sleep", "garmin_daily_summary"] as const;
const snapshot = (userId: number) =>
  TABLES.map((t) =>
    rows<Record<string, unknown>>(`SELECT * FROM ${t} WHERE user_id = ? ORDER BY date`, userId).map((r) => ({
      ...r,
      computed_at: undefined,
    })),
  );

function resetGarmin() {
  const db = new Database(dbFile);
  try {
    for (const t of TABLES) db.prepare(`DELETE FROM ${t}`).run();
    db.prepare("DELETE FROM integrations WHERE provider = 'garmin'").run();
  } finally {
    db.close();
  }
  clearGarminDailyState();
  clearGarminTokenCache();
}

beforeAll(() => {
  openWrite()?.close();
  const db = new Database(dbFile);
  try {
    for (const u of [GARMIN_A, GARMIN_B, WHOOP_USER, APPLE_USER, NOBODY]) {
      db.prepare("INSERT OR IGNORE INTO users (id, timezone) VALUES (?, 'America/New_York')").run(u);
    }
    for (const u of [GARMIN_A, WHOOP_USER]) {
      db.prepare("INSERT INTO recovery (user_id, date, recovery_score, hrv, rhr) VALUES (?, '2025-03-10', 81, 70, 45)").run(u);
      db.prepare("INSERT INTO cycles (user_id, date, strain, kilojoule) VALUES (?, '2025-03-10', 12, 9000)").run(u);
      db.prepare(
        "INSERT INTO sleep (user_id, sleep_id, date, in_bed_ms, light_ms, deep_ms, rem_ms, performance, nap) VALUES (?, ?, '2025-03-10', 28000000, 12000000, 6000000, 6000000, 90, 0)",
      ).run(u, `w-${u}`);
    }
    db.prepare(
      "INSERT INTO integrations (user_id, provider, access_token, refresh_token, expires_at, updated_at) VALUES (?, 'whoop', 'a', 'r', '2030-01-01T00:00:00Z', '2025-03-10T00:00:00Z')",
    ).run(WHOOP_USER);
  } finally {
    db.close();
  }
});

afterAll(() => {
  rmSync(tmpRoot, { recursive: true, force: true });
});

beforeEach(() => {
  resetGarmin();
});

async function sync(userId: number, served?: Served, now = NOW) {
  const f = garminFetch(served);
  const res = await syncGarminDaily({ userId, accessToken: "tok", fetchImpl: f.fetchImpl, now });
  return { res, urls: f.urls };
}

describe("syncGarminDaily", () => {
  it("backfills 90 days on the first run and maps the fixtures into the four tables", async () => {
    const { res, urls } = await sync(GARMIN_A);
    expect(res).toEqual({ days: expect.any(Number), backfill: true });
    expect(res.days).toBeGreaterThanOrEqual(5);

    // One summaries and one HRV request over the whole 90 days; sleep and Body
    // Battery in chunks of at most 31 days, newest first.
    expect(urls.filter((u) => u.includes("dailysummaries"))).toEqual([
      "https://personal.connectapi.garmin.com/usersummary-service/v2/dailysummaries?startDate=2024-12-19&endDate=2025-03-18",
    ]);
    expect(urls.filter((u) => u.includes("/hrv-service/"))).toHaveLength(1);
    const sleepUrls = urls.filter((u) => u.includes("dailySleepSummariesByDate"));
    expect(sleepUrls).toHaveLength(3);
    for (const u of sleepUrls) {
      const [from, to] = [/startDate=([\d-]+)/.exec(u)![1], /endDate=([\d-]+)/.exec(u)![1]];
      expect((Date.parse(to) - Date.parse(from)) / 86_400_000).toBeLessThanOrEqual(30);
    }
    expect(sleepUrls[0]).toContain("endDate=2025-03-18");

    const sleep = rows<Record<string, number | string | null>>(
      "SELECT * FROM garmin_sleep WHERE user_id = ? AND date = '2025-03-10'",
      GARMIN_A,
    )[0];
    expect(sleep).toMatchObject({
      sleep_id: "garmin:2025-03-10",
      deep_ms: 5_400_000,
      light_ms: 14_400_000,
      rem_ms: 5_400_000,
      awake_ms: 1_800_000,
      // Coach's: 7 h asleep against 8 h plus an hour of debt from the 3.5 h night before.
      sleep_need_ms: 32_400_000,
      performance: 78,
      respiratory_rate: 15,
      disturbances: 2,
      nap: 0,
    });
    // Garmin's own Sleep Score and sleep need are kept, under their own names.
    expect(JSON.parse(String(sleep.raw))).toMatchObject({
      source: "garmin",
      garmin_sleep_score: 80,
      garmin_sleep_need_ms: 28_800_000,
    });
    const recovery = rows<Record<string, number | string | null>>(
      "SELECT * FROM garmin_recovery WHERE user_id = ? AND date = '2025-03-10'",
      GARMIN_A,
    )[0];
    // Two days of history: no baseline yet, so no recovery score. Body Battery is not one.
    expect(recovery).toMatchObject({ hrv: 55, rhr: 58, recovery_score: null, spo2: null, skin_temp: null });
    expect(JSON.parse(String(recovery.raw))).toMatchObject({ source: "garmin", body_battery_at_wake: 85 });
    const cycle = rows<{ strain: number | null; max_hr: number }>(
      "SELECT strain, max_hr FROM garmin_cycles WHERE user_id = ? AND date = '2025-03-10'",
      GARMIN_A,
    )[0];
    expect(cycle).toEqual({ strain: null, max_hr: 100 });
    const summary = rows<Record<string, number | null>>(
      "SELECT * FROM garmin_daily_summary WHERE user_id = ? AND date = '2025-03-10'",
      GARMIN_A,
    )[0];
    expect(summary).toMatchObject({
      recovery_score: null,
      hrv_ms: 55,
      resting_hr: 58,
      sleep_performance: 78,
      day_strain: null,
    });
    expect(summary.sleep_hours).toBeCloseTo((5_400_000 + 14_400_000 + 5_400_000) / 3_600_000, 5);
  });

  it("gives a day with active energy a strain, and a day with nothing measured none", async () => {
    await sync(GARMIN_A);
    const cycles = rows<{ date: string; strain: number | null; kilojoule: number | null }>(
      "SELECT date, strain, kilojoule FROM garmin_cycles WHERE user_id = ? ORDER BY date",
      GARMIN_A,
    );
    expect(cycles.some((c) => c.kilojoule !== null)).toBe(true);
    for (const c of cycles) {
      if (c.kilojoule === null) expect(c.strain).toBeNull();
      else {
        expect(c.strain).toBeGreaterThan(0);
        expect(c.strain).toBeLessThanOrEqual(21);
      }
    }
    const summaries = new Map(
      rows<{ date: string; day_strain: number | null }>(
        "SELECT date, day_strain FROM garmin_daily_summary WHERE user_id = ?",
        GARMIN_A,
      ).map((s) => [s.date, s.day_strain]),
    );
    for (const c of cycles) expect(summaries.get(c.date)).toBe(c.strain);
  });

  it("is idempotent, and later runs re-read only the rolling window", async () => {
    const first = await sync(GARMIN_A);
    const before = snapshot(GARMIN_A);
    const again = await sync(GARMIN_A);
    expect(again.res.backfill).toBe(false);
    expect(snapshot(GARMIN_A)).toEqual(before);
    expect(again.urls.filter((u) => u.includes("dailysummaries"))[0]).toContain("startDate=2025-03-05&endDate=2025-03-18");
    expect(again.urls.filter((u) => u.includes("dailySleepSummariesByDate"))).toHaveLength(1);
    expect(GARMIN_DAILY_INCREMENTAL_DAYS).toBe(14);
    expect(first.res.days).toBeGreaterThan(0);
  });

  it("a replay that omits a value keeps the stored one; a sent value wins", async () => {
    await sync(GARMIN_A);
    // The second pull has no HRV, a revised Sleep Score and half an hour less deep sleep.
    const sleepBody = fixture("sleep-summaries.json") as {
      sleepScores?: { overall: { value: number } };
      calendarDate?: string;
      deepSleepSeconds?: number;
    }[];
    for (const n of sleepBody) {
      if (n.calendarDate !== "2025-03-10" || !n.sleepScores) continue;
      n.sleepScores.overall.value = 75;
      n.deepSleepSeconds = 3600;
    }
    await sync(GARMIN_A, { hrv: { hrvSummaries: [] }, sleep: sleepBody }, new Date("2025-03-19T12:00:00Z"));
    expect(rows<{ hrv: number }>("SELECT hrv FROM garmin_recovery WHERE user_id = ? AND date = '2025-03-10'", GARMIN_A)[0].hrv).toBe(55);
    const night = rows<{ deep_ms: number; performance: number; raw: string }>(
      "SELECT deep_ms, performance, raw FROM garmin_sleep WHERE user_id = ? AND date = '2025-03-10'",
      GARMIN_A,
    )[0];
    expect(night.deep_ms).toBe(3_600_000);
    expect(JSON.parse(night.raw).garmin_sleep_score).toBe(75);
    // Coach's sleep performance follows the stages (6.5 h asleep of a 9 h need), not Garmin's Sleep Score.
    expect(night.performance).toBe(72);
  });

  it("keeps tenants apart", async () => {
    await sync(GARMIN_A);
    await sync(GARMIN_B, {
      hrv: { hrvSummaries: [{ calendarDate: "2025-03-10", lastNightAvg: 99 }] },
      sleep: [],
      summaries: { data: [{ calendarDate: "2025-03-10", heartRate: { restingValue: 44, maxValue: 150 } }] },
      bb: [],
    });
    expect(rows("SELECT user_id FROM garmin_sleep GROUP BY user_id")).toEqual([{ user_id: GARMIN_A }]);
    const b = rows<{ hrv: number; rhr: number }>(
      "SELECT hrv, rhr FROM garmin_recovery WHERE user_id = ? AND date = '2025-03-10'",
      GARMIN_B,
    )[0];
    expect(b).toEqual({ hrv: 99, rhr: 44 });
    expect(rows<{ hrv: number }>("SELECT hrv FROM garmin_recovery WHERE user_id = ? AND date = '2025-03-10'", GARMIN_A)[0].hrv).toBe(55);
  });

  it("never throws and writes nothing when Garmin rejects the credential", async () => {
    const f = garminFetch({}, { summaries: 401 });
    await expect(
      syncGarminDaily({ userId: GARMIN_A, accessToken: "tok", fetchImpl: f.fetchImpl, now: NOW }),
    ).resolves.toEqual({ days: 0, backfill: true });
    expect(snapshot(GARMIN_A).flat()).toEqual([]);
  });

  it("a failed older chunk keeps the newer ones and is retried by the next backfill", async () => {
    const f = garminFetch({}, { bb: 500 });
    const res = await syncGarminDaily({ userId: GARMIN_A, accessToken: "tok", fetchImpl: f.fetchImpl, now: NOW });
    expect(res.days).toBe(0); // the newest chunk failed first, so nothing is half-written
    // A day later the pull works and backfills again (history is still short).
    const next = await sync(GARMIN_A, undefined, new Date("2025-03-19T12:00:00Z"));
    expect(next.res.backfill).toBe(true);
    expect(next.res.days).toBeGreaterThan(0);
  });
});

describe("runGarminSync", () => {
  it("writes the daily wellness for a connected user and reports it", async () => {
    const f = garminFetch();
    await saveGarminKey(GARMIN_A, "personal-key", f.fetchImpl);
    const result = await runGarminSync({ userId: GARMIN_A, fetchImpl: f.fetchImpl, now: NOW });
    expect(result.success).toBe(true);
    expect(result.daily_synced).toBeGreaterThan(0);
    expect(rows("SELECT 1 FROM garmin_sleep WHERE user_id = ?", GARMIN_A).length).toBe(2);
    const log = rows<{ details: string }>("SELECT details FROM sync_logs WHERE user_id = ? AND source = 'garmin' ORDER BY id DESC", GARMIN_A)[0];
    expect(JSON.parse(log.details).daily_synced).toBe(result.daily_synced);
  });

  it("counts the day's workouts in its summary", async () => {
    run(
      "INSERT OR REPLACE INTO workouts (user_id, id, date, sport, duration_sec, source, raw) VALUES (?, 'g:1', '2025-03-10', 'Running', 1800, 'garmin', '{}')",
      GARMIN_A,
    );
    await sync(GARMIN_A);
    expect(
      rows<{ workouts_count: number }>("SELECT workouts_count FROM garmin_daily_summary WHERE user_id = ? AND date = '2025-03-10'", GARMIN_A)[0]
        .workouts_count,
    ).toBe(1);
    run("DELETE FROM workouts WHERE id = 'g:1'");
  });
});

describe("days stored before Coach calculated Garmin's scores", () => {
  /** The tables with `raw` parsed: the move into `raw` reorders its keys. */
  const stored = (userId: number) =>
    snapshot(userId).map((table) =>
      table.map((row) => {
        const r: Record<string, unknown> = row;
        return { ...r, raw: typeof r.raw === "string" ? JSON.parse(r.raw) : r.raw };
      }),
    );

  /** Put the 03-10 rows back the way the earlier mapping wrote them. */
  function makeLegacy(userId: number) {
    run(
      `UPDATE garmin_recovery SET recovery_score = 85,
         raw = json_set(json_remove(raw, '$.body_battery_at_wake'), '$.score_source', 'body_battery_at_wake')
       WHERE user_id = ? AND date = '2025-03-10'`,
      userId,
    );
    run(
      `UPDATE garmin_sleep SET performance = 80, sleep_need_ms = 28800000, consistency = NULL,
         raw = json_set(json_remove(raw, '$.garmin_sleep_score', '$.garmin_sleep_need_ms'),
                        '$.performance_source', 'garmin_sleep_score')
       WHERE user_id = ? AND date = '2025-03-10'`,
      userId,
    );
    run("UPDATE garmin_cycles SET strain = NULL WHERE user_id = ?", userId);
    run(
      "UPDATE garmin_daily_summary SET recovery_score = 85, sleep_performance = 80, day_strain = NULL WHERE user_id = ?",
      userId,
    );
    run("DELETE FROM app_settings WHERE key = 'garmin_coach_scores'");
  }

  it("are recalculated once when the database is next opened, keeping Garmin's own figures", async () => {
    await sync(GARMIN_A);
    await sync(WHOOP_USER);
    const calculated = [stored(GARMIN_A), stored(WHOOP_USER)];
    makeLegacy(GARMIN_A);
    makeLegacy(WHOOP_USER);
    expect(stored(GARMIN_A)).not.toEqual(calculated[0]);

    closeConnections();
    openWrite()?.close();

    // Every user's stored days, not only a main-device user's.
    expect([stored(GARMIN_A), stored(WHOOP_USER)]).toEqual(calculated);
    const recovery = rows<{ recovery_score: number | null; raw: string }>(
      "SELECT recovery_score, raw FROM garmin_recovery WHERE user_id = ? AND date = '2025-03-10'",
      GARMIN_A,
    )[0];
    expect(recovery.recovery_score).toBeNull();
    expect(JSON.parse(recovery.raw)).toMatchObject({ body_battery_at_wake: 85 });
    expect(JSON.parse(recovery.raw)).not.toHaveProperty("score_source");
    expect(rows("SELECT value FROM app_settings WHERE key = 'garmin_coach_scores'")).toEqual([{ value: "1" }]);
  });

  it("are left alone on every later open", async () => {
    await sync(GARMIN_A);
    closeConnections();
    openWrite()?.close();
    // A row that looks like the old kind, written after the recalculation ran.
    run(
      "UPDATE garmin_recovery SET recovery_score = 85, raw = json_set(raw, '$.score_source', 'body_battery_at_wake') WHERE user_id = ? AND date = '2025-03-10'",
      GARMIN_A,
    );
    closeConnections();
    openWrite()?.close();
    expect(
      rows<{ recovery_score: number }>(
        "SELECT recovery_score FROM garmin_recovery WHERE user_id = ? AND date = '2025-03-10'",
        GARMIN_A,
      )[0].recovery_score,
    ).toBe(85);
  });
});

describe("forDaily and the readers", () => {
  beforeEach(async () => {
    upsertUserSettings({ user_id: GARMIN_A, primary_device: "garmin" });
    upsertUserSettings({ user_id: GARMIN_B, primary_device: "garmin" });
    upsertUserSettings({ user_id: WHOOP_USER, primary_device: "whoop" });
    upsertUserSettings({ user_id: APPLE_USER, primary_device: "apple_health" });
    ingestHealthKitDailyMetrics([{ date: "2025-03-10", hrv_sdnn_ms: 33, resting_hr: 59 }], APPLE_USER);
    await sync(GARMIN_A);
    // Garmin rows for the Whoop and Apple users: present, but never served.
    await sync(WHOOP_USER);
    await sync(APPLE_USER);
  });

  it("the SQL rewrite targets only the garmin tables", () => {
    expect(toGarminDailySql("SELECT date FROM daily_summary WHERE user_id = ?")).toBe(
      "SELECT date FROM garmin_daily_summary WHERE user_id = ?",
    );
    expect(toGarminDailySql("SELECT 1 FROM whoop_cycle_steps WHERE user_id = ?")).toBe(
      "SELECT 1 FROM whoop_cycle_steps WHERE user_id = ?",
    );
    expect(toGarminDailySql("SELECT s.cycles, recovery_score FROM sleep s JOIN recovery r ON 1 WHERE s.user_id = ?")).toBe(
      "SELECT s.cycles, recovery_score FROM garmin_sleep s JOIN garmin_recovery r ON 1 WHERE s.user_id = ?",
    );
  });

  it("serves a Garmin main user Garmin rows, never their Whoop ones", () => {
    expect(getDailySource(GARMIN_A)).toBe("garmin");
    // The newest day only has a resting heart rate, which Coach scores against
    // the earlier days' (a high one, so a low recovery). 03-10 has too little
    // history before it for a score.
    expect(getLatestRecovery(GARMIN_A)).toMatchObject({ date: "2025-03-17", rhr: 62, hrv: null, recovery_score: 12 });
    expect(getRecoveryRange(GARMIN_A, "2025-03-10", "2025-03-10")[0]).toMatchObject({
      hrv: 55,
      rhr: 58,
      recovery_score: null,
    });
    expect(getLatestSleep(GARMIN_A)).toMatchObject({ date: "2025-03-10", performance: 78, deep_ms: 5_400_000 });
    // Their Whoop cycle has strain 12; the Garmin day is Coach's own figure.
    const cycle = getLatestCycle(GARMIN_A);
    expect(cycle?.strain).not.toBe(12);
    expect(getRecoveryTrend(GARMIN_A, 30).every((r) => r.hrv !== 70)).toBe(true);
    expect(getDailySummary(GARMIN_A, "2025-02-08", "2025-04-09").find((d) => d.date === "2025-03-10")).toMatchObject({
      hrv_ms: 55,
      recovery_score: null,
      sleep_performance: 78,
    });
  });

  it("serves a Whoop main user Whoop rows and an Apple main user Apple rows, never Garmin's", () => {
    expect(getLatestRecovery(WHOOP_USER)).toMatchObject({ recovery_score: 81, hrv: 70 });
    expect(getLatestSleep(WHOOP_USER)?.performance).toBe(90);
    expect(getLatestRecovery(APPLE_USER)).toMatchObject({ hrv: 33, rhr: 59, recovery_score: null });
    expect(getLatestSleep(APPLE_USER)).toBeNull();
  });

  it("a Garmin main user with no data and a user with no main device get nothing", () => {
    expect(getLatestRecovery(GARMIN_B)).toBeNull();
    expect(getLatestRecovery(NOBODY)).toBeNull();
    expect(forDaily(NOBODY).all("SELECT date FROM recovery WHERE user_id = ?")).toEqual([]);
  });

  it("switching the main device switches the source, with no copying", () => {
    setPrimaryDevice(WHOOP_USER, "garmin");
    expect(getRecoveryRange(WHOOP_USER, "2025-03-10", "2025-03-10")[0]).toMatchObject({ hrv: 55 });
    setPrimaryDevice(WHOOP_USER, "whoop");
    expect(getLatestRecovery(WHOOP_USER)).toMatchObject({ hrv: 70 });
  });

  it("the health context and Morning Brief name Garmin", () => {
    const ctx = getHealthContext(GARMIN_A, 30);
    expect(ctx).toContain("GARMIN DATA");
    expect(ctx).toContain("Coach's calculations from Garmin data");
    expect(ctx).not.toContain("WHOOP DATA");
    run("UPDATE users SET apple_sub = 'sub-garmin', timezone = 'UTC' WHERE id = ?", GARMIN_A);
    const { brief } = buildMorningBrief({
      userId: GARMIN_A,
      binding: { kind: "account_subject", value: "sub-garmin" },
      now: new Date("2025-03-11T12:00:00Z"),
    });
    expect(brief.metrics.hrv).toMatchObject({ value: 55, source: "garmin" });
    expect(brief.metrics.resting_heart_rate).toMatchObject({ value: 60, source: "garmin" });
    expect(brief.metrics.strain.source).not.toBe("whoop");
    expect(Object.values(brief.metrics).map((m) => m.source)).not.toContain("whoop");
  });
});

describe("connected devices", () => {
  it("Garmin is connected once a key is stored, is main-capable, and reports RMSSD HRV", async () => {
    const before = getConnectedDevices(GARMIN_B).devices.find((d) => d.id === "garmin")!;
    expect(before).toMatchObject({ connected: false, can_be_main: true });
    expect(setMainDevice(GARMIN_B, "garmin")).toEqual({ ok: false, reason: "not_connected" });

    upsertIntegration({
      user_id: GARMIN_B,
      provider: "garmin",
      access_token: "key",
      refresh_token: "none",
      expires_at: "2030-01-01T00:00:00Z",
      scope: "activities",
      token_type: "personal_api_key",
    });
    const res = setMainDevice(GARMIN_B, "garmin");
    expect(res.ok).toBe(true);
    const after = getConnectedDevices(GARMIN_B);
    expect(after.main_device).toBe("garmin");
    expect(after.hrv_metric).toBe("rmssd");
    expect(after.devices.find((d) => d.id === "garmin")).toMatchObject({ connected: true, is_main: true });
    expect(after.devices.find((d) => d.id === "whoop")).toMatchObject({ is_main: false });
  });

  it("last_data_date follows the daily rows", async () => {
    upsertIntegration({
      user_id: GARMIN_A,
      provider: "garmin",
      access_token: "key",
      refresh_token: "none",
      expires_at: "2030-01-01T00:00:00Z",
      scope: "activities",
      token_type: "personal_api_key",
    });
    await sync(GARMIN_A);
    expect(getConnectedDevices(GARMIN_A).devices.find((d) => d.id === "garmin")?.last_data_date).toBe("2025-03-17");
  });

  it("another user's key never connects Garmin for you", () => {
    upsertIntegration({
      user_id: GARMIN_A,
      provider: "garmin",
      access_token: "key",
      refresh_token: "none",
      expires_at: "2030-01-01T00:00:00Z",
      scope: "activities",
      token_type: "personal_api_key",
    });
    expect(getConnectedDevices(NOBODY).devices.find((d) => d.id === "garmin")?.connected).toBe(false);
    expect(setMainDevice(NOBODY, "garmin")).toEqual({ ok: false, reason: "not_connected" });
  });
});

describe("Coach note", () => {
  it("tells the model the scores are Coach's calculations, not Garmin's or Whoop's", () => {
    const note = mainDeviceDirective("garmin");
    expect(note).toContain("calculated by Coach from their Garmin data");
    expect(note).toContain("they are not Body Battery, Training Readiness or Garmin's Sleep Score");
    expect(note).not.toMatch(/strain is always null/);
    expect(mainDeviceDirective("whoop")).toBe("");
    const apple = mainDeviceDirective("apple_health");
    expect(apple).toContain("Apple");
    // One description of the formulas, shared by both devices.
    const formulas = "strain is the heart-rate load of their workouts plus active calories";
    expect(note).toContain(formulas);
    expect(apple).toContain(formulas);
  });
});
