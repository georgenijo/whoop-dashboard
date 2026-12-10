// @vitest-environment node
//
// The main-device seam: forDaily / getPrimaryDevice / the connected-devices
// read model, against a real temp SQLite file with several users. Flag off must
// be the legacy behaviour for everyone; flag on must route daily reads by the
// user's own main device and never let one user's choice touch another's.
import path from "node:path";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import Database from "better-sqlite3";
import { afterAll, afterEach, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";

vi.mock("server-only", () => ({}));

const tmpRoot = mkdtempSync(path.join(tmpdir(), "daily-source-"));
const dbFile = path.join(tmpRoot, "test.db");
process.env.WHOOP_DB_PATH = dbFile;
new Database(dbFile).close();

import { openWrite } from "./connection";
import { forDaily, getDailySource, getPrimaryDevice, setPrimaryDevice } from "./daily-source";
import { getConnectedDevices, setMainDevice } from "./connected-devices";
import { getLatestRecovery, getRecoveryRange, getRecoveryTrend } from "./recovery";
import { getLatestSleep, getNaps, getSleepTrend } from "./sleep";
import { getLatestCycle, getStrainTrend } from "./strain";
import { getDailySummary, getHealthContext, getOverview } from "./summary";
import { getPRStats, getRecordSeries } from "./prs";
import { getRecoveryLinksRange } from "./recovery-drivers";
import { buildMorningBrief } from "./morning-brief";
import { getWorkoutRowsRange } from "./workouts";
import { getUserSettings, upsertUserSettings } from "./user_settings";

const WHOOP_INFERRED = 1; // whoop integration + rows, no stored choice
const OURA_CHOSEN = 2; //    whoop rows, but chose oura
const NOTHING = 3; //        no data at all
const APPLE_ONLY = 4; //     healthkit rows only
const WHOOP_CHOSEN = 5; //   whoop rows, explicitly whoop (shares dates with user 2)
const ROWS_NO_INTEGRATION = 6; // whoop rows without an integration row

const ALL_USERS = [1, 2, 3, 4, 5, 6];

beforeAll(() => {
  const w = openWrite();
  expect(w).not.toBeNull();
  w!.close();
  const db = new Database(dbFile);
  try {
    for (const u of ALL_USERS) db.prepare("INSERT OR IGNORE INTO users (id) VALUES (?)").run(u);
    for (const u of [WHOOP_INFERRED, OURA_CHOSEN, WHOOP_CHOSEN, ROWS_NO_INTEGRATION]) {
      db.prepare(
        "INSERT INTO recovery (user_id, date, recovery_score, hrv, rhr, spo2, skin_temp) VALUES (?, '2026-03-01', ?, ?, ?, 96, 34)",
      ).run(u, 50 + u, 60 + u, 50 + u);
      db.prepare(
        "INSERT INTO recovery (user_id, date, recovery_score, hrv, rhr, spo2, skin_temp) VALUES (?, '2026-03-02', ?, ?, ?, 96, 34)",
      ).run(u, 80 + u, 70 + u, 45 + u);
      db.prepare("INSERT INTO cycles (user_id, date, strain, kilojoule, avg_hr, max_hr) VALUES (?, '2026-03-02', ?, 9000, 70, 170)").run(u, 10 + u);
      db.prepare(
        "INSERT INTO sleep (user_id, sleep_id, date, in_bed_ms, light_ms, deep_ms, rem_ms, performance, nap) VALUES (?, ?, '2026-03-02', 28000000, 12000000, 6000000, 6000000, 90, 0)",
      ).run(u, `s-${u}`);
      db.prepare(
        "INSERT INTO sleep (user_id, sleep_id, date, in_bed_ms, performance, nap) VALUES (?, ?, '2026-03-02', 1800000, 60, 1)",
      ).run(u, `n-${u}`);
      db.prepare("INSERT INTO daily_summary (user_id, date, recovery_score, hrv_ms, resting_hr, day_strain) VALUES (?, '2026-03-02', ?, 70, 45, 12)").run(u, 80 + u);
    }
    for (const u of [WHOOP_INFERRED, OURA_CHOSEN, WHOOP_CHOSEN]) {
      db.prepare(
        "INSERT INTO integrations (user_id, provider, access_token, refresh_token, expires_at, updated_at) VALUES (?, 'whoop', 'a', 'r', '2030-01-01T00:00:00Z', '2026-03-02T00:00:00Z')",
      ).run(u);
    }
    db.prepare(
      "INSERT INTO integrations (user_id, provider, access_token, refresh_token, expires_at, updated_at) VALUES (?, 'garmin', 'a', 'r', '2030-01-01T00:00:00Z', '2026-03-02T00:00:00Z')",
    ).run(WHOOP_INFERRED);
    // Workouts from a non-main device must still show up.
    for (const u of [OURA_CHOSEN, APPLE_ONLY]) {
      db.prepare(
        "INSERT INTO workouts (user_id, id, date, sport, duration_sec, avg_hr, max_hr, strain, kilojoule, source, raw) VALUES (?, ?, '2026-03-02', 'Running', 1800, 150, 180, 8, 800, ?, '{}')",
      ).run(u, `w-${u}`, u === APPLE_ONLY ? "healthkit" : "whoop");
    }
    db.prepare("INSERT INTO daily_steps (user_id, date, steps, source) VALUES (?, '2026-03-04', 4321, 'apple_health')").run(APPLE_ONLY);
  } finally {
    db.close();
  }
  upsertUserSettings({ user_id: OURA_CHOSEN, primary_device: "oura" });
  upsertUserSettings({ user_id: WHOOP_CHOSEN, primary_device: "whoop" });
  upsertUserSettings({ user_id: APPLE_ONLY, primary_device: "apple_health" });
});

afterAll(() => {
  rmSync(tmpRoot, { recursive: true, force: true });
});

beforeEach(() => {
  delete process.env.MULTI_DEVICE;
});
afterEach(() => {
  delete process.env.MULTI_DEVICE;
});

const on = () => {
  process.env.MULTI_DEVICE = "1";
};

/** Every daily reader, for one user, as one comparable snapshot. */
function dailySnapshot(uid: number) {
  return {
    latestRecovery: getLatestRecovery(uid),
    recoveryTrend: getRecoveryTrend(uid, 30),
    recoveryRange: getRecoveryRange(uid, "2026-01-01", "2026-12-31"),
    latestSleep: getLatestSleep(uid),
    sleepTrend: getSleepTrend(uid, 30),
    naps: getNaps(uid, "2026-01-01", "2026-12-31"),
    latestCycle: getLatestCycle(uid),
    strainTrend: getStrainTrend(uid, 30),
    summary: getDailySummary(uid, "2026-01-01", "2026-12-31"),
    overview: getOverview(uid, 30),
    prs: getPRStats(uid),
    links: getRecoveryLinksRange(uid, "2026-01-01", "2026-12-31"),
    health: getHealthContext(uid, 30),
  };
}

const EMPTY_DAILY = (uid: number) => {
  const s = dailySnapshot(uid);
  return (
    s.latestRecovery === null &&
    s.recoveryTrend.length === 0 &&
    s.recoveryRange.length === 0 &&
    s.latestSleep === null &&
    s.sleepTrend.length === 0 &&
    s.naps.length === 0 &&
    s.latestCycle === null &&
    s.strainTrend.length === 0 &&
    s.summary.length === 0 &&
    !s.overview.hasData &&
    s.prs.bestHRV === null &&
    s.prs.lowestRHR === null &&
    s.links.length === 0
  );
};

describe("primary device setting", () => {
  it("is null on disk until chosen, and validates on write", () => {
    expect(getUserSettings(WHOOP_INFERRED)).toBeNull();
    expect(getUserSettings(OURA_CHOSEN)?.primary_device).toBe("oura");
    expect(() =>
      upsertUserSettings({ user_id: WHOOP_INFERRED, primary_device: "fitbit" as never }),
    ).toThrow(/primary_device/);
    expect(getUserSettings(WHOOP_INFERRED)).toBeNull();
  });

  it("infers whoop from an integration or from daily rows, else none", () => {
    expect(getPrimaryDevice(WHOOP_INFERRED)).toBe("whoop");
    expect(getPrimaryDevice(ROWS_NO_INTEGRATION)).toBe("whoop");
    expect(getPrimaryDevice(NOTHING)).toBeNull();
    // Only HealthKit rows: no Whoop footprint, so nothing is inferred.
    const probe = new Database(dbFile);
    probe.prepare("INSERT OR IGNORE INTO users (id) VALUES (7)").run();
    probe.close();
    expect(getPrimaryDevice(7)).toBeNull();
  });

  it("stored choice wins and is per user", () => {
    expect(getPrimaryDevice(OURA_CHOSEN)).toBe("oura");
    expect(getPrimaryDevice(WHOOP_CHOSEN)).toBe("whoop");
    expect(getPrimaryDevice(APPLE_ONLY)).toBe("apple_health");
  });
});

describe("flag off: legacy behaviour for everyone", () => {
  it("every user is Whoop-sourced, whatever they stored", () => {
    for (const u of ALL_USERS) expect(getDailySource(u)).toBe("whoop");
    expect(getLatestRecovery(OURA_CHOSEN)?.recovery_score).toBe(82);
    expect(getLatestRecovery(NOTHING)).toBeNull();
    expect(getLatestSleep(OURA_CHOSEN)).not.toBeNull();
  });
});

describe("flag on: daily reads follow the main device", () => {
  it("whoop users (inferred or chosen) read exactly what they read with the flag off", () => {
    const off = [WHOOP_INFERRED, WHOOP_CHOSEN, ROWS_NO_INTEGRATION].map((u) => dailySnapshot(u));
    on();
    const onSnap = [WHOOP_INFERRED, WHOOP_CHOSEN, ROWS_NO_INTEGRATION].map((u) => dailySnapshot(u));
    expect(onSnap).toEqual(off);
    expect(onSnap[0].latestRecovery?.recovery_score).toBe(81);
    expect(onSnap[0].naps).toHaveLength(1);
  });

  it("a user whose main device is not whoop gets empty daily data, not Whoop rows", () => {
    on();
    expect(getDailySource(OURA_CHOSEN)).toBe("oura");
    expect(EMPTY_DAILY(OURA_CHOSEN)).toBe(true);
    expect(EMPTY_DAILY(APPLE_ONLY)).toBe(true);
    expect(getRecordSeries(OURA_CHOSEN).hrv).toEqual([]);
  });

  it("a user with no main device gets empty daily data", () => {
    on();
    expect(getDailySource(NOTHING)).toBeNull();
    expect(EMPTY_DAILY(NOTHING)).toBe(true);
  });

  it("workouts and steps still come from non-main devices", () => {
    on();
    expect(getWorkoutRowsRange(OURA_CHOSEN, "2026-03-01", "2026-03-03")).toHaveLength(1);
    expect(getWorkoutRowsRange(APPLE_ONLY, "2026-03-01", "2026-03-03")).toHaveLength(1);
    expect(getRecordSeries(OURA_CHOSEN).workoutDuration).toHaveLength(1);
    expect(getOverview(APPLE_ONLY, 30).latestSteps?.steps).toBe(4321);
  });

  it("the morning brief takes no Whoop numbers for a non-whoop main device", () => {
    const db = new Database(dbFile);
    for (const u of [OURA_CHOSEN, WHOOP_CHOSEN]) {
      db.prepare("UPDATE users SET apple_sub = ?, timezone = 'UTC' WHERE id = ?").run(`sub-${u}`, u);
      const raw = JSON.stringify({ updated_at: "2026-03-02T11:00:00Z" });
      db.prepare("UPDATE recovery SET raw = ? WHERE user_id = ?").run(raw, u);
      db.prepare("UPDATE sleep SET raw = ? WHERE user_id = ?").run(raw, u);
      db.prepare("UPDATE cycles SET raw = ? WHERE user_id = ?").run(raw, u);
      db.prepare("UPDATE integrations SET provider_user_id = ? WHERE user_id = ? AND provider = 'whoop'").run(`w-${u}`, u);
    }
    db.close();
    const brief = (uid: number) =>
      buildMorningBrief({
        userId: uid,
        binding: { kind: "account_subject", value: `sub-${uid}` },
        now: new Date("2026-03-02T12:00:00Z"),
      });
    const sources = (uid: number) =>
      Object.values(brief(uid).brief.metrics).map((m) => (m as { source?: string }).source);
    // Flag off: the Oura-choosing user is still Whoop-sourced (legacy).
    expect(sources(OURA_CHOSEN)).toContain("whoop");
    on();
    expect(sources(WHOOP_CHOSEN)).toContain("whoop");
    expect(sources(OURA_CHOSEN)).not.toContain("whoop");
  });

  it("one user's choice never changes another user's reads", () => {
    on();
    const before = dailySnapshot(WHOOP_CHOSEN);
    setPrimaryDevice(WHOOP_INFERRED, "oura");
    try {
      expect(EMPTY_DAILY(WHOOP_INFERRED)).toBe(true);
      expect(dailySnapshot(WHOOP_CHOSEN)).toEqual(before);
      expect(getPrimaryDevice(WHOOP_CHOSEN)).toBe("whoop");
      expect(getPrimaryDevice(OURA_CHOSEN)).toBe("oura");
    } finally {
      setPrimaryDevice(WHOOP_INFERRED, null);
    }
    expect(getPrimaryDevice(WHOOP_INFERRED)).toBe("whoop");
  });

  it("PR stats are not served stale across a main-device switch", () => {
    on();
    expect(getPRStats(ROWS_NO_INTEGRATION).bestHRV).not.toBeNull();
    setPrimaryDevice(ROWS_NO_INTEGRATION, "apple_health");
    try {
      expect(getPRStats(ROWS_NO_INTEGRATION).bestHRV).toBeNull();
    } finally {
      setPrimaryDevice(ROWS_NO_INTEGRATION, null);
    }
    expect(getPRStats(ROWS_NO_INTEGRATION).bestHRV).not.toBeNull();
  });

  it("forDaily keeps forUser's placeholder contract on the whoop path", () => {
    on();
    expect(() => forDaily(WHOOP_CHOSEN).all("SELECT date FROM recovery")).toThrow(/user_id/);
    expect(() => forDaily(0)).toThrow();
  });
});

describe("connected devices read model", () => {
  it("reports each device for the caller only", () => {
    const d = getConnectedDevices(WHOOP_INFERRED);
    expect(d.main_device).toBe("whoop");
    expect(d.devices.map((x) => x.id)).toEqual(["whoop", "garmin", "apple_health", "oura"]);
    const by = Object.fromEntries(d.devices.map((x) => [x.id, x]));
    expect(by.whoop).toMatchObject({ connected: true, can_be_main: true, is_main: true, last_data_date: "2026-03-02" });
    expect(by.garmin).toMatchObject({ connected: true, can_be_main: true, is_main: false });
    expect(by.apple_health).toMatchObject({ connected: false, can_be_main: true, last_data_date: null });
    expect(by.oura).toMatchObject({ connected: false, can_be_main: true, is_main: false, last_data_date: null });
  });

  it("counts any HealthKit-sourced row as Apple Health connected", () => {
    const d = getConnectedDevices(APPLE_ONLY);
    const ah = d.devices.find((x) => x.id === "apple_health")!;
    expect(ah).toMatchObject({ connected: true, is_main: true, last_data_date: "2026-03-04" });
    expect(d.devices.find((x) => x.id === "whoop")!.connected).toBe(false);
    // A Whoop-sourced workout alone is not Apple Health.
    expect(getConnectedDevices(OURA_CHOSEN).devices.find((x) => x.id === "apple_health")!.connected).toBe(false);
  });

  it("a user with nothing sees every device disconnected and no main", () => {
    const d = getConnectedDevices(NOTHING);
    expect(d.main_device).toBeNull();
    expect(d.devices.every((x) => !x.connected && !x.is_main)).toBe(true);
  });
});

describe("setMainDevice", () => {
  it("rejects unknown, non-main-capable and unconnected devices without writing", () => {
    expect(setMainDevice(WHOOP_INFERRED, "fitbit")).toEqual({ ok: false, reason: "unknown_device" });
    expect(setMainDevice(WHOOP_INFERRED, 5)).toEqual({ ok: false, reason: "unknown_device" });
    // Garmin is main-capable now; a user without a key is rejected as not connected.
    expect(setMainDevice(NOTHING, "garmin")).toEqual({ ok: false, reason: "not_connected" });
    expect(setMainDevice(WHOOP_CHOSEN, "garmin")).toEqual({ ok: false, reason: "not_connected" });
    expect(setMainDevice(WHOOP_INFERRED, "oura")).toEqual({ ok: false, reason: "not_connected" });
    expect(setMainDevice(WHOOP_INFERRED, "apple_health")).toEqual({ ok: false, reason: "not_connected" });
    expect(setMainDevice(NOTHING, "whoop")).toEqual({ ok: false, reason: "not_connected" });
    expect(getUserSettings(WHOOP_INFERRED)?.primary_device ?? null).toBeNull();
    expect(getUserSettings(NOTHING)?.primary_device ?? null).toBeNull();
  });

  it("switches a connected device and only for that user", () => {
    // WHOOP_CHOSEN has no HealthKit rows; give it some, then switch.
    const db = new Database(dbFile);
    db.prepare("INSERT INTO daily_steps (user_id, date, steps, source) VALUES (?, '2026-03-05', 100, 'apple_health')").run(WHOOP_CHOSEN);
    db.close();
    const r = setMainDevice(WHOOP_CHOSEN, "apple_health");
    expect(r.ok).toBe(true);
    expect(getPrimaryDevice(WHOOP_CHOSEN)).toBe("apple_health");
    expect(getPrimaryDevice(WHOOP_INFERRED)).toBe("whoop");
    expect(getPrimaryDevice(OURA_CHOSEN)).toBe("oura");
    setMainDevice(WHOOP_CHOSEN, "whoop");
    expect(getPrimaryDevice(WHOOP_CHOSEN)).toBe("whoop");
  });
});
