// @vitest-environment node
import { mkdtempSync, rmSync } from "node:fs";
import path from "node:path";
import { tmpdir } from "node:os";
import Database from "better-sqlite3";
import { afterAll, afterEach, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";

vi.mock("server-only", () => ({}));

// The bulk Whoop sync (`runWhoopSync` -> persistAll) is the path that re-upserts
// the last 7 days of workouts with INSERT OR REPLACE on every run. These tests
// drive it for real against a temp DB, with only the Whoop HTTP client mocked.

const tmpRoot = mkdtempSync(path.join(tmpdir(), "garmin-whoop-sync-"));
const dbFile = path.join(tmpRoot, "test.db");
process.env.WHOOP_DB_PATH = dbFile;
process.env.VAULT_KEY = Buffer.alloc(32, 9).toString("base64");
new Database(dbFile).close();

const whoopGetMock = vi.fn();
const whoopGetAllMock = vi.fn();
vi.mock("@/lib/whoop/client", async () => {
  const actual = await vi.importActual<typeof import("@/lib/whoop/client")>("@/lib/whoop/client");
  return {
    ...actual,
    whoopGet: (...a: unknown[]) => whoopGetMock(...a),
    whoopGetAll: (...a: unknown[]) => whoopGetAllMock(...a),
  };
});
vi.mock("@/lib/whoop/token", () => ({ getValidAccessToken: async () => "stub-token" }));

const TZ = "America/New_York";
const RUN_ID = "99aabc24-ef23-41c2-a48f-bf4b2846f3a9";
const START = "2026-11-30T22:49:00.550Z";
const END = "2026-12-01T01:06:00.550Z";

const whoopWorkout = () => ({
  id: RUN_ID,
  start: START,
  end: END,
  sport_name: "activity",
  score_state: "SCORED",
  score: {
    average_heart_rate: 143,
    max_heart_rate: 171,
    strain: 14.2,
    kilojoule: 5400,
    distance_meter: null,
    zone_durations: {
      zone_zero_milli: 0,
      zone_one_milli: 1,
      zone_two_milli: 2,
      zone_three_milli: 3,
      zone_four_milli: 4,
      zone_five_milli: 5,
    },
  },
});

const GARMIN_RUN = {
  activityId: 25251408343,
  startTimeGMT: "2026-11-30 22:51:40",
  duration: 7670.09521484375,
  distance: 13063.3896484375,
  averageHR: 144,
  activityType: { typeKey: "running" },
};

let syncMod: typeof import("@/lib/sync");
let garminSync: typeof import("./sync");

beforeAll(async () => {
  const conn = await import("@/lib/db/connection");
  conn.openWrite()?.close();
  const db = new Database(dbFile);
  db.prepare("INSERT OR IGNORE INTO users (id, timezone) VALUES (1, ?)").run(TZ);
  db.close();
  syncMod = await import("@/lib/sync");
  garminSync = await import("./sync");
});

beforeEach(() => {
  process.env.GARMIN = "1";
  garminSync.clearGarminTokenCache();
  whoopGetMock.mockReset();
  whoopGetAllMock.mockReset();
  whoopGetMock.mockImplementation(async () => ({ height_meter: 1.8, weight_kilogram: 75, max_heart_rate: 195 }));
  whoopGetAllMock.mockImplementation(async (endpoint: string) =>
    endpoint === "/v2/activity/workout"
      ? { records: [whoopWorkout()], pageCount: 1 }
      : { records: [], pageCount: 1 },
  );
  const db = new Database(dbFile);
  for (const t of ["workouts", "garmin_activities", "daily_summary", "sync_logs", "integrations"]) {
    db.prepare(`DELETE FROM ${t}`).run();
  }
  db.close();
});

afterEach(() => {
  delete process.env.GARMIN;
});

afterAll(() => rmSync(tmpRoot, { recursive: true, force: true }));

function workouts() {
  const db = new Database(dbFile, { readonly: true });
  try {
    return db.prepare("SELECT id, sport, distance_m, strain, source FROM workouts ORDER BY id").all() as {
      id: string;
      sport: string;
      distance_m: number | null;
      strain: number | null;
      source: string;
    }[];
  } finally {
    db.close();
  }
}

function garminFetch(items: unknown[]): typeof fetch {
  const exp = Math.floor(Date.now() / 1000) + 86_400;
  const b64 = (o: unknown) => Buffer.from(JSON.stringify(o)).toString("base64url");
  const token = `${b64({ alg: "x" })}.${b64({ exp })}.s`;
  return (async (input: RequestInfo | URL) =>
    String(input).includes("personalapitoken-service")
      ? new Response(token)
      : Response.json(items)) as unknown as typeof fetch;
}

describe("runWhoopSync (persistAll) with Garmin", () => {
  it("re-syncing the 7-day window keeps Garmin's sport and distance, and Whoop keeps strain", async () => {
    // Garmin first: a Garmin-only row exists when Whoop's workout lands.
    const f = garminFetch([GARMIN_RUN]);
    await garminSync.saveGarminKey(1, "k", f);
    await garminSync.runGarminSync({ userId: 1, fetchImpl: f });
    expect(workouts()).toEqual([expect.objectContaining({ id: "garmin:25251408343", source: "garmin" })]);

    const first = await syncMod.runWhoopSync({ userId: 1 });
    expect(first.success).toBe(true);
    expect(workouts()).toEqual([
      expect.objectContaining({ id: RUN_ID, sport: "running", distance_m: 13063.3896484375, strain: 14.2 }),
    ]);

    // Second and third syncs re-upsert the identical Whoop record.
    await syncMod.runWhoopSync({ userId: 1 });
    await syncMod.runWhoopSync({ userId: 1 });
    expect(workouts()).toEqual([
      expect.objectContaining({ id: RUN_ID, sport: "running", distance_m: 13063.3896484375, strain: 14.2 }),
    ]);
  });

  it("GARMIN off: Whoop's values are written untouched", async () => {
    const f = garminFetch([GARMIN_RUN]);
    await garminSync.saveGarminKey(1, "k", f);
    await garminSync.runGarminSync({ userId: 1, fetchImpl: f });
    process.env.GARMIN = "0";
    await syncMod.runWhoopSync({ userId: 1 });
    // Whoop's workout is written as-is and the Garmin-only row is left alone.
    expect(workouts().find((w) => w.id === RUN_ID)).toMatchObject({ sport: "activity", distance_m: null });
  });
});

describe("runWhoopSync (persistAll) HealthKit duplicates", () => {
  it("folds a HealthKit 'workout' duplicate into the Whoop 'activity' row — with Garmin off", async () => {
    process.env.GARMIN = "0";
    const db = new Database(dbFile);
    db.prepare(
      `INSERT INTO workouts (user_id, id, external_id, source, date, sport, duration_sec, raw)
       VALUES (1, 'hk:13B9', '13B9', 'healthkit', '2026-11-30', 'workout', 8220, ?)`,
    ).run(JSON.stringify({ source: "healthkit", start: START, end: END }));
    db.close();

    await syncMod.runWhoopSync({ userId: 1 });
    expect(workouts().map((w) => w.id)).toEqual([RUN_ID]);

    const check = new Database(dbFile, { readonly: true });
    const row = check.prepare("SELECT workouts_count FROM daily_summary WHERE date = '2026-11-30'").get() as
      | { workouts_count: number }
      | undefined;
    check.close();
    expect(row?.workouts_count).toBe(1);
  });
});
