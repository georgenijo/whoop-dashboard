// @vitest-environment node
import { mkdtempSync, readFileSync, rmSync } from "node:fs";
import path from "node:path";
import { tmpdir } from "node:os";
import Database from "better-sqlite3";
import { afterAll, afterEach, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";
import { buildSyntheticFit, buildZip } from "./__fixtures__/synthetic-activity";

vi.mock("server-only", () => ({}));

const tmpRoot = mkdtempSync(path.join(tmpdir(), "garmin-run-metrics-"));
const dbFile = path.join(tmpRoot, "test.db");
process.env.WHOOP_DB_PATH = dbFile;
process.env.VAULT_KEY = Buffer.alloc(32, 7).toString("base64");

const FILE_PATH = "/download-service/files/activity/";

// A real list item's extras (numbers only), merged into a minimal run.
const RUN = {
  activityId: 7001,
  activityName: "Evening Run",
  startTimeGMT: "2026-12-03 23:10:00",
  duration: 3700,
  distance: 10200,
  averageHR: 150,
  maxHR: 172,
  activityType: { typeKey: "running" },
  aerobicTrainingEffect: 4.6,
  anaerobicTrainingEffect: 2.1,
  trainingEffectLabel: "LACTATE_THRESHOLD",
  aerobicTrainingEffectMessage: "HIGHLY_IMPROVING_LACTATE_THRESHOLD_13",
  activityTrainingLoad: 157.5,
  avgStrideLength: 86.9,
  steps: 10132,
  fastestSplit_1000: 331,
  movingDuration: 3590,
  elapsedDuration: 3700,
  differenceBodyBattery: -20,
  waterEstimated: 380,
};

type Mods = {
  sync: typeof import("./sync");
  garminDb: typeof import("@/lib/db/garmin");
  conn: typeof import("@/lib/db/connection");
};
let m: Mods;

beforeAll(async () => {
  new Database(dbFile).close();
  const conn = await import("@/lib/db/connection");
  conn.openWrite()?.close();
  const db = new Database(dbFile);
  for (const id of [1, 2]) db.prepare("INSERT OR IGNORE INTO users (id, timezone) VALUES (?, 'UTC')").run(id);
  db.close();
  m = { conn, sync: await import("./sync"), garminDb: await import("@/lib/db/garmin") };
});

beforeEach(() => {
  process.env.GARMIN = "1";
  m.sync.clearGarminTokenCache();
  const db = new Database(dbFile);
  for (const t of [
    "workouts",
    "garmin_activities",
    "garmin_activity_files",
    "garmin_activity_streams",
    "daily_summary",
    "sync_logs",
    "integrations",
  ]) {
    db.prepare(`DELETE FROM ${t}`).run();
  }
  db.close();
});

afterEach(() => {
  delete process.env.GARMIN;
});

afterAll(() => {
  rmSync(tmpRoot, { recursive: true, force: true });
});

function garminFetch(items: unknown[], fit = buildSyntheticFit({ seconds: 300, laps: 2, stepLengthMm: 870, workoutFeel: 75, workoutRpe: 70 })) {
  const exp = Math.floor(Date.now() / 1000) + 86_400;
  const b64 = (o: unknown) => Buffer.from(JSON.stringify(o)).toString("base64url");
  const token = `${b64({ alg: "x" })}.${b64({ exp })}.s`;
  const zip = buildZip("x_ACTIVITY.fit", fit);
  const fileCalls: string[] = [];
  const fetchImpl = vi.fn(async (input: RequestInfo | URL) => {
    const url = String(input);
    if (url.includes("personalapitoken-service")) return new Response(token);
    if (url.includes(FILE_PATH)) {
      fileCalls.push(url.split(FILE_PATH)[1]);
      return new Response(new Uint8Array(zip));
    }
    if (url.includes("/maxmet/")) return Response.json([]);
    return Response.json(items);
  }) as unknown as typeof fetch;
  return { fetchImpl, fileCalls };
}

const workoutId = () =>
  (new Database(dbFile, { readonly: true }).prepare("SELECT workout_id FROM garmin_activities").get() as {
    workout_id: string;
  }).workout_id;

describe("Garmin run metrics read path", () => {
  it("reads the extras from the stored list item, per user", async () => {
    const g = garminFetch([RUN]);
    await m.sync.saveGarminKey(1, "personal-key", g.fetchImpl);
    await m.sync.runGarminSync({ userId: 1, fetchImpl: g.fetchImpl });
    const wid = workoutId();

    const metrics = m.garminDb.getGarminMetricsForWorkout(1, wid)!;
    expect(metrics.extras).toEqual({
      aerobic_te: 4.6,
      anaerobic_te: 2.1,
      te_label: "Lactate threshold",
      aerobic_te_message: "Highly improving lactate threshold",
      anaerobic_te_message: null,
      training_load: 157.5,
      avg_stride_length_cm: 86.9,
      steps: 10132,
      fastest_1k_s: 331,
      fastest_mile_s: null,
      fastest_5k_s: null,
      moving_duration_s: 3590,
      elapsed_duration_s: 3700,
      body_battery_delta: -20,
      water_ml: 380,
      vo2max: null,
    });
    // The raw item never leaks through the metrics shape.
    expect(JSON.stringify(metrics)).not.toContain("activityName");
    expect(m.garminDb.getGarminMetricsForWorkout(2, wid)).toBeNull();
  });

  it("backfills extras for rows stored before this feature, with no re-fetch", async () => {
    const g = garminFetch([RUN]);
    await m.sync.saveGarminKey(1, "personal-key", g.fetchImpl);
    await m.sync.runGarminSync({ userId: 1, fetchImpl: g.fetchImpl });
    const calls = (g.fetchImpl as unknown as { mock: { calls: unknown[] } }).mock.calls.length;
    // Nothing else is needed: the read derives everything from the stored `raw`.
    expect(m.garminDb.getGarminMetricsForWorkout(1, workoutId())!.extras.training_load).toBe(157.5);
    expect((g.fetchImpl as unknown as { mock: { calls: unknown[] } }).mock.calls.length).toBe(calls);
  });

  it("returns all-null extras for an activity whose list item carries none", async () => {
    const { activityId, startTimeGMT, duration, activityType } = RUN;
    const g = garminFetch([{ activityId, startTimeGMT, duration, activityType }]);
    await m.sync.saveGarminKey(1, "personal-key", g.fetchImpl);
    await m.sync.runGarminSync({ userId: 1, fetchImpl: g.fetchImpl });
    const { extras } = m.garminDb.getGarminMetricsForWorkout(1, workoutId())!;
    expect(Object.values(extras).every((v) => v === null)).toBe(true);
  });

  it("stores feel / RPE and the stride series from the FIT file", async () => {
    const g = garminFetch([RUN]);
    await m.sync.saveGarminKey(1, "personal-key", g.fetchImpl);
    await m.sync.runGarminSync({ userId: 1, fetchImpl: g.fetchImpl });
    const wid = workoutId();

    const streams = m.garminDb.getGarminStreamsForWorkout(1, wid)!;
    expect(streams.session).toEqual({ feel: 75, rpe: 7 });
    expect(streams.series!.stride!.find((v) => v != null)).toBe(870);
    expect(m.garminDb.getGarminSessionsForWorkouts(1, [wid]).get(wid)).toEqual({ feel: 75, rpe: 7 });
    expect(m.garminDb.getGarminSessionsForWorkouts(2, [wid]).size).toBe(0);
    expect(m.garminDb.getGarminSessionsForWorkouts(1, []).size).toBe(0);
  });

  it("has no session when the athlete rated nothing", async () => {
    const g = garminFetch([RUN], buildSyntheticFit({ seconds: 300, laps: 2 }));
    await m.sync.saveGarminKey(1, "personal-key", g.fetchImpl);
    await m.sync.runGarminSync({ userId: 1, fetchImpl: g.fetchImpl });
    const wid = workoutId();
    expect(m.garminDb.getGarminStreamsForWorkout(1, wid)!.session).toBeNull();
    expect(m.garminDb.getGarminSessionsForWorkouts(1, [wid]).size).toBe(0);
  });

  it("re-derives feel / RPE / stride for streams parsed by the older parser, from the stored file", async () => {
    const g = garminFetch([RUN]);
    await m.sync.saveGarminKey(1, "personal-key", g.fetchImpl);
    await m.sync.runGarminSync({ userId: 1, fetchImpl: g.fetchImpl });
    const wid = workoutId();
    // Make the row look like one written before this feature.
    const db = new Database(dbFile);
    db.prepare("UPDATE garmin_activity_streams SET parser_version = 1, session = NULL").run();
    const old = JSON.parse((db.prepare("SELECT series FROM garmin_activity_streams").get() as { series: string }).series);
    delete old.stride;
    db.prepare("UPDATE garmin_activity_streams SET series = ?").run(JSON.stringify(old));
    db.close();
    // An old stream still reads: no stride channel, no session, no crash.
    const before = m.garminDb.getGarminStreamsForWorkout(1, wid)!;
    expect(before.series!.stride ?? null).toBeNull();
    expect(before.session).toBeNull();

    await m.sync.runGarminSync({ userId: 1, fetchImpl: g.fetchImpl });
    expect(g.fileCalls).toEqual(["7001"]); // the original is re-parsed, not re-downloaded
    const after = m.garminDb.getGarminStreamsForWorkout(1, wid)!;
    expect(after.session).toEqual({ feel: 75, rpe: 7 });
    expect(after.series!.stride!.some((v) => v === 870)).toBe(true);
  });
});

describe("schema: garmin_activity_streams.session", () => {
  it("is added to a database whose streams table predates the column, and replays safely", async () => {
    const file = path.join(tmpRoot, "legacy.db");
    const legacy = new Database(file);
    // The frozen pre-Garmin-streams schema, plus a streams table as it first shipped.
    legacy.exec(readFileSync(path.join(__dirname, "../db/__fixtures__/schema-baseline.sql"), "utf8"));
    legacy.exec(`
      DROP TABLE IF EXISTS garmin_activity_streams;
      CREATE TABLE garmin_activity_streams (
        user_id INTEGER NOT NULL REFERENCES users(id), activity_id TEXT NOT NULL,
        parser_version INTEGER NOT NULL, status TEXT NOT NULL, error TEXT, record_count INTEGER,
        series JSON, route JSON, laps JSON, parsed_at TEXT NOT NULL, PRIMARY KEY (user_id, activity_id));
      INSERT INTO users (id, timezone) VALUES (1, 'UTC');
      INSERT INTO garmin_activity_streams VALUES (1, 'a', 1, 'ok', NULL, 3, NULL, NULL, '[]', '2026-12-01T00:00:00Z');
    `);
    legacy.close();
    const prev = process.env.WHOOP_DB_PATH;
    process.env.WHOOP_DB_PATH = file;
    try {
      m.conn.openWrite()?.close();
      m.conn.openWrite()?.close(); // replay
    } finally {
      m.conn.closeConnections();
      process.env.WHOOP_DB_PATH = prev;
    }
    const check = new Database(file, { readonly: true });
    const cols = (check.prepare("PRAGMA table_info(garmin_activity_streams)").all() as { name: string }[]).map(
      (c) => c.name,
    );
    expect(cols).toContain("session");
    expect(check.prepare("SELECT activity_id, session FROM garmin_activity_streams").all()).toEqual([
      { activity_id: "a", session: null },
    ]);
    expect(
      check.prepare("SELECT name FROM sqlite_master WHERE name = 'garmin_vo2max'").all(),
    ).toHaveLength(1);
    check.close();
  });
});
