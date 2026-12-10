// @vitest-environment node
//
// POST /api/sync (Sync now) against a real temp SQLite file, one user per
// account shape. Whoop and Garmin pulls are the real functions unless a test
// stubs one result; the network is closed, so nothing here reaches Whoop.
import path from "node:path";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import Database from "better-sqlite3";
import { afterAll, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";
import type { GarminSyncResult } from "@/lib/garmin/sync";
import type { SyncResult } from "@/lib/sync";

vi.mock("server-only", () => ({}));

const auth = vi.hoisted(() => ({ userId: 1 }));
vi.mock("@/lib/auth", () => ({
  requireAuth: vi.fn(async () => ({
    user: { id: auth.userId, email: null, name: null, apple_sub: `sub-${auth.userId}`, timezone: null },
    source: "ios" as const,
  })),
}));

const scheduled = vi.hoisted(() => [] as Array<() => unknown>);
vi.mock("next/server", async (importOriginal) => {
  const actual = await importOriginal<typeof import("next/server")>();
  return { ...actual, after: (fn: () => unknown) => { scheduled.push(fn); } };
});

const spies = vi.hoisted(() => ({
  whoop: null as unknown as import("vitest").Mock,
  garmin: null as unknown as import("vitest").Mock,
}));
vi.mock("@/lib/sync", async (importOriginal) => {
  const actual = await importOriginal<typeof import("@/lib/sync")>();
  spies.whoop = vi.fn(actual.runWhoopSync);
  return { ...actual, runWhoopSync: spies.whoop };
});
vi.mock("@/lib/garmin/sync", async (importOriginal) => {
  const actual = await importOriginal<typeof import("@/lib/garmin/sync")>();
  spies.garmin = vi.fn(actual.runGarminSync);
  return { ...actual, runGarminSync: spies.garmin };
});

const tmpRoot = mkdtempSync(path.join(tmpdir(), "sync-route-"));
const dbFile = path.join(tmpRoot, "test.db");
process.env.WHOOP_DB_PATH = dbFile;
process.env.VAULT_KEY = Buffer.alloc(32, 7).toString("base64");
new Database(dbFile).close();

const APPLE_ONLY = 1; // no Whoop, no Garmin, Apple Health main device (prod user 1)
const WHOOP_LAPSED = 2; // Whoop row whose grant is gone
const WHOOP_OK = 3; // connected Whoop
const GARMIN_ONLY = 4; // no Whoop, Garmin key
const NOTHING = 5; // no Whoop, no Garmin, no main device

type RouteModule = typeof import("./route");
let route: RouteModule;

function exec(sql: string, ...args: unknown[]) {
  const d = new Database(dbFile);
  try {
    d.prepare(sql).run(...args);
  } finally {
    d.close();
  }
}

function syncLogs(userId: number) {
  const d = new Database(dbFile, { readonly: true });
  try {
    return d
      .prepare("SELECT status, source, error_message FROM sync_logs WHERE user_id = ? ORDER BY id")
      .all(userId) as Array<{ status: string; source: string; error_message: string | null }>;
  } finally {
    d.close();
  }
}

const integration = (userId: number, provider: string, needsReauth = 0) =>
  exec(
    `INSERT INTO integrations (user_id, provider, access_token, refresh_token, expires_at, updated_at, needs_reauth)
     VALUES (?, ?, 'not-ciphertext', 'not-ciphertext', '2030-01-01T00:00:00Z', '2026-12-01T00:00:00Z', ?)`,
    userId,
    provider,
    needsReauth,
  );

const counts = (n: number) => ({ recovery: n, sleep: n, cycles: n, workouts: n });

function whoopOk(): SyncResult {
  return {
    success: true,
    latest_recovery_date: "2026-12-10",
    latest_sleep_date: "2026-12-10",
    latest_strain_date: "2026-12-10",
    rows_inserted: counts(1),
    fetched_counts: { recovery: 7, sleep: 8, cycles: 7, workouts: 3 },
    details: {
      window_days: 7,
      fetch_ms: 1,
      sync_db_ms: 1,
      body_ms: 0,
      fetch_breakdown: {},
      page_counts: {},
      summary_dates: 7,
      sleep_missing_end_skipped: 0,
    },
  };
}

function garminResult(extra: Partial<GarminSyncResult>): GarminSyncResult {
  return {
    success: false,
    fetched: 0,
    linked: 0,
    created: 0,
    refreshed: 0,
    hk_merged: 0,
    files_synced: 0,
    files_failed: 0,
    files_pending: 0,
    vo2_synced: 0,
    daily_synced: 0,
    backfill: false,
    duration_ms: 5,
    ...extra,
  };
}

const post = () => route.POST(new Request("http://localhost/api/sync", { method: "POST" }));

beforeAll(async () => {
  const { openWrite } = await import("@/lib/db/connection");
  openWrite();
  for (const u of [APPLE_ONLY, WHOOP_LAPSED, WHOOP_OK, GARMIN_ONLY, NOTHING]) {
    exec("INSERT OR IGNORE INTO users (id) VALUES (?)", u);
  }
  integration(WHOOP_LAPSED, "whoop", 1);
  integration(WHOOP_OK, "whoop");
  integration(GARMIN_ONLY, "garmin");
  const { setPrimaryDevice } = await import("@/lib/db/daily-source");
  setPrimaryDevice(APPLE_ONLY, "apple_health");
  route = await import("./route");
});

afterAll(() => {
  vi.unstubAllGlobals();
  rmSync(tmpRoot, { recursive: true, force: true });
});

beforeEach(() => {
  scheduled.length = 0;
  spies.whoop.mockClear();
  spies.garmin.mockClear();
  exec("DELETE FROM sync_logs");
  vi.stubGlobal(
    "fetch",
    vi.fn(async () => {
      throw new Error("network is closed in this test");
    }),
  );
});

describe("POST /api/sync for an account without Whoop", () => {
  it("answers up to date for Apple Health, runs no Whoop sync and logs no error", async () => {
    auth.userId = APPLE_ONLY;
    const res = await post();
    expect(res.status).toBe(200);
    const body = await res.json();
    // Every shipped iOS build reads ok + skipped as "<time>, already up to date".
    expect(body).toMatchObject({
      ok: true,
      skipped: true,
      reason: "nothing_to_pull",
      message: "Apple Health syncs from your iPhone.",
    });
    expect(Number.isNaN(Date.parse(body.lastSyncAt))).toBe(false);
    expect(spies.whoop).not.toHaveBeenCalled();
    expect(syncLogs(APPLE_ONLY)).toEqual([]);
    expect(scheduled).toEqual([]);
  });

  it("says what to connect when the account has no main device either", async () => {
    auth.userId = NOTHING;
    const body = await (await post()).json();
    expect(body).toMatchObject({ ok: true, skipped: true, message: "Connect Whoop or Garmin to sync here." });
    expect(syncLogs(NOTHING)).toEqual([]);
  });

  it("pulls Garmin inline and reports its activities", async () => {
    auth.userId = GARMIN_ONLY;
    spies.garmin.mockResolvedValueOnce(garminResult({ success: true, fetched: 4, duration_ms: 42 }));
    const res = await post();
    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({ ok: true, durationMs: 42, recovery: 0, sleep: 0, workouts: 4 });
    expect(spies.garmin).toHaveBeenCalledWith({ userId: GARMIN_ONLY });
    expect(spies.whoop).not.toHaveBeenCalled();
    expect(scheduled).toEqual([]);
  });

  it("skips a Garmin pull this account made moments ago, but not another account's", async () => {
    const recent = new Date(Date.now() - 60_000).toISOString();
    exec(
      "INSERT INTO sync_logs (user_id, started_at, duration_ms, status, source, partial) VALUES (?, ?, 1, 'ok', 'garmin', 0)",
      NOTHING,
      recent,
    );
    auth.userId = GARMIN_ONLY;
    spies.garmin.mockResolvedValueOnce(garminResult({ success: true, fetched: 1 }));
    expect((await (await post()).json()).skipped).toBeUndefined();

    exec(
      "INSERT INTO sync_logs (user_id, started_at, duration_ms, status, source, partial) VALUES (?, ?, 1, 'ok', 'garmin', 0)",
      GARMIN_ONLY,
      recent,
    );
    spies.garmin.mockClear();
    expect(await (await post()).json()).toEqual({
      ok: true,
      skipped: true,
      reason: "recent_sync",
      lastSyncAt: recent,
    });
    expect(spies.garmin).not.toHaveBeenCalled();
  });

  it("asks for a Garmin reconnect when the key was rejected", async () => {
    auth.userId = GARMIN_ONLY;
    spies.garmin.mockResolvedValueOnce(garminResult({ skipped: "needs_reauth" }));
    const res = await post();
    expect(res.status).toBe(409);
    expect(await res.json()).toMatchObject({ ok: false, reason: "garmin_needs_reauth" });
    expect(spies.whoop).not.toHaveBeenCalled();
  });

  it("fails when the Garmin pull fails", async () => {
    auth.userId = GARMIN_ONLY;
    spies.garmin.mockResolvedValueOnce(garminResult({ error: "Garmin 503" }));
    const res = await post();
    expect(res.status).toBe(500);
    expect(await res.json()).toMatchObject({ ok: false, error: "garmin: Garmin 503" });
  });
});

describe("POST /api/sync for a Whoop account", () => {
  it("still fails, and logs it, when the Whoop grant is gone", async () => {
    auth.userId = WHOOP_LAPSED;
    const res = await post();
    expect(res.status).toBe(500);
    const body = await res.json();
    expect(body.ok).toBe(false);
    expect(body.error).toMatch(/No valid Whoop token; re-auth required/);
    expect(spies.whoop).toHaveBeenCalledWith(expect.objectContaining({ userId: WHOOP_LAPSED }));
    expect(syncLogs(WHOOP_LAPSED)).toEqual([
      expect.objectContaining({ status: "error", source: "manual" }),
    ]);
  });

  it("syncs Whoop and leaves Garmin to run after the response, as before", async () => {
    auth.userId = WHOOP_OK;
    spies.whoop.mockResolvedValueOnce(whoopOk());
    const res = await post();
    expect(res.status).toBe(200);
    expect(await res.json()).toMatchObject({ ok: true, recovery: 7, sleep: 8, workouts: 3 });
    expect(syncLogs(WHOOP_OK)).toEqual([expect.objectContaining({ status: "ok", source: "manual" })]);
    expect(spies.garmin).not.toHaveBeenCalled();
    expect(scheduled).toHaveLength(1);
    await scheduled[0]();
    expect(spies.garmin).toHaveBeenCalledWith({ userId: WHOOP_OK });
  });

  it("keeps the Whoop cooldown", async () => {
    auth.userId = WHOOP_OK;
    const recent = new Date(Date.now() - 60_000).toISOString();
    exec(
      `INSERT INTO sync_logs (user_id, started_at, duration_ms, status, recovery_count, sleep_count, workouts_count, source, partial)
       VALUES (?, ?, 1, 'ok', 7, 7, 1, 'manual', 0)`,
      WHOOP_OK,
      recent,
    );
    expect(await (await post()).json()).toMatchObject({ ok: true, skipped: true, lastSyncAt: recent });
    expect(spies.whoop).not.toHaveBeenCalled();
  });
});
