// @vitest-environment node
import { createHash } from "node:crypto";
import { mkdtempSync, rmSync } from "node:fs";
import path from "node:path";
import { tmpdir } from "node:os";
import Database from "better-sqlite3";
import { afterAll, afterEach, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";
import { buildSyntheticFit, buildZip, SYNTH_CENTER } from "./__fixtures__/synthetic-activity";
import { GARMIN_STREAMS_PARSER_VERSION } from "./streams";

vi.mock("server-only", () => ({}));

const tmpRoot = mkdtempSync(path.join(tmpdir(), "garmin-streams-"));
const dbFile = path.join(tmpRoot, "test.db");
process.env.WHOOP_DB_PATH = dbFile;
process.env.VAULT_KEY = Buffer.alloc(32, 7).toString("base64");

const TZ = "America/New_York";
const FILE_PATH = "/download-service/files/activity/";

type Mods = {
  sync: typeof import("./sync");
  garminDb: typeof import("@/lib/db/garmin");
  upsert: typeof import("@/lib/whoop/upsert");
};
let m: Mods;

beforeAll(async () => {
  new Database(dbFile).close();
  const conn = await import("@/lib/db/connection");
  conn.openWrite()?.close();
  const db = new Database(dbFile);
  for (const id of [1, 2]) {
    db.prepare("INSERT OR IGNORE INTO users (id, timezone) VALUES (?, ?)").run(id, TZ);
  }
  db.close();
  m = {
    sync: await import("./sync"),
    garminDb: await import("@/lib/db/garmin"),
    upsert: await import("@/lib/whoop/upsert"),
  };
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

// --- helpers -----------------------------------------------------------------

function rows<T = Record<string, unknown>>(sql: string, ...params: unknown[]): T[] {
  const db = new Database(dbFile, { readonly: true });
  try {
    return db.prepare(sql).all(...params) as T[];
  } finally {
    db.close();
  }
}

function activity(id: number, daysAgo: number) {
  const start = new Date(Date.UTC(2026, 10, 30, 12, 0, 0) - daysAgo * 86_400_000);
  return {
    activityId: id,
    activityName: `Run ${id}`,
    startTimeGMT: start.toISOString().slice(0, 19).replace("T", " "),
    duration: 1200,
    distance: 3600,
    averageHR: 140,
    maxHR: 160,
    activityType: { typeKey: "running" },
  };
}

type FileReply = "zip" | "fit" | 404 | 500 | 401 | "garbage" | "network";

/** Fetch mock: token + list endpoints, and a per-activity reply for the file endpoint. */
function garminFetch(items: unknown[], replies: Record<string, FileReply> = {}, def: FileReply = "zip") {
  const exp = Math.floor(Date.now() / 1000) + 86_400;
  const b64 = (o: unknown) => Buffer.from(JSON.stringify(o)).toString("base64url");
  const token = `${b64({ alg: "RS256" })}.${b64({ exp })}.sig`;
  const fit = buildSyntheticFit({ seconds: 300, laps: 2 });
  const zip = buildZip("x_ACTIVITY.fit", fit);
  const fileCalls: string[] = [];
  const impl = vi.fn(async (input: RequestInfo | URL, init?: RequestInit) => {
    const url = String(input);
    if (url.includes("personalapitoken-service")) {
      return new Response(token, { headers: { "content-type": "text/plain" } });
    }
    if (url.includes(FILE_PATH)) {
      const id = url.split(FILE_PATH)[1];
      fileCalls.push(id);
      expect((init?.headers as Record<string, string>).Authorization).toMatch(/^Bearer /);
      const reply = replies[id] ?? def;
      if (reply === "network") throw new TypeError("fetch failed");
      if (typeof reply === "number") return new Response("nope", { status: reply });
      if (reply === "garbage") {
        return new Response(new Uint8Array(Buffer.from("PK\x03\x04 definitely not a zip")), {
          headers: { "content-type": "application/x-zip-compressed" },
        });
      }
      return new Response(new Uint8Array(reply === "zip" ? zip : fit), {
        headers: { "content-type": "application/x-zip-compressed" },
      });
    }
    return Response.json(items);
  });
  return { fetchImpl: impl as unknown as typeof fetch, fileCalls, zip, fit };
}

async function connect(fetchImpl: typeof fetch, userId = 1): Promise<void> {
  await m.sync.saveGarminKey(userId, "personal-key", fetchImpl);
}

const streamRows = () =>
  rows<{ activity_id: string; status: string; parser_version: number }>(
    "SELECT activity_id, status, parser_version FROM garmin_activity_streams WHERE user_id = 1 ORDER BY activity_id",
  );

// --- tests -------------------------------------------------------------------

describe("Garmin original file ingest", () => {
  it("downloads a new activity's file, keeps the original bytes and derives streams", async () => {
    const g = garminFetch([activity(501, 1)]);
    await connect(g.fetchImpl);
    const result = await m.sync.runGarminSync({ userId: 1, fetchImpl: g.fetchImpl });

    expect(result).toMatchObject({ success: true, fetched: 1, files_synced: 1, files_failed: 0, files_pending: 0 });
    expect(g.fileCalls).toEqual(["501"]);

    const [file] = rows<{ format: string; bytes: Buffer; sha256: string; size_bytes: number }>(
      "SELECT format, bytes, sha256, size_bytes FROM garmin_activity_files WHERE user_id = 1 AND activity_id = '501'",
    );
    expect(file.format).toBe("zip");
    expect(Buffer.from(file.bytes).equals(g.zip)).toBe(true); // nothing is lost
    expect(file.sha256).toBe(createHash("sha256").update(g.zip).digest("hex"));
    expect(file.size_bytes).toBe(g.zip.length);
    expect(streamRows()).toEqual([{ activity_id: "501", status: "ok", parser_version: GARMIN_STREAMS_PARSER_VERSION }]);

    const wid = rows<{ workout_id: string }>("SELECT workout_id FROM garmin_activities")[0].workout_id;
    const s = m.garminDb.getGarminStreamsForWorkout(1, wid)!;
    expect(s.activity_id).toBe("501");
    expect(s.series!.step_sec).toBe(5);
    expect(s.series!.hr).toHaveLength(60);
    expect(s.route!.bbox[0]).toBeCloseTo(SYNTH_CENTER.lat - 0.0027, 3);
    expect(s.laps).toHaveLength(2);
  });

  it("downloads at most 10 files per run, newest first, and finishes the backlog on later runs", async () => {
    const items = Array.from({ length: 25 }, (_, i) => activity(1000 + i, i)); // 1000 is newest
    const g = garminFetch(items);
    await connect(g.fetchImpl);

    const r1 = await m.sync.runGarminSync({ userId: 1, fetchImpl: g.fetchImpl });
    expect(r1).toMatchObject({ success: true, fetched: 25, files_synced: 10, files_pending: 15 });
    expect(g.fileCalls).toHaveLength(10);
    expect(g.fileCalls).toEqual(Array.from({ length: 10 }, (_, i) => String(1000 + i)));

    const r2 = await m.sync.runGarminSync({ userId: 1, fetchImpl: g.fetchImpl });
    expect(r2).toMatchObject({ files_synced: 10, files_pending: 5 });
    const r3 = await m.sync.runGarminSync({ userId: 1, fetchImpl: g.fetchImpl });
    expect(r3).toMatchObject({ files_synced: 5, files_pending: 0 });
    expect(g.fileCalls).toHaveLength(25);
    expect(new Set(g.fileCalls).size).toBe(25); // no file is fetched twice

    const r4 = await m.sync.runGarminSync({ userId: 1, fetchImpl: g.fetchImpl });
    expect(r4).toMatchObject({ files_synced: 0, files_pending: 0 });
    expect(g.fileCalls).toHaveLength(25);
  });

  it("backfills an activity stored before this feature, even when the list has nothing new", async () => {
    const first = garminFetch([activity(77, 2)], {}, 404);
    await connect(first.fetchImpl);
    await m.sync.runGarminSync({ userId: 1, fetchImpl: first.fetchImpl });
    // Simulate the pre-feature state: activity present, no streams or file rows.
    const db = new Database(dbFile);
    db.prepare("DELETE FROM garmin_activity_streams").run();
    db.close();

    const later = garminFetch([]); // Garmin lists nothing in the window now
    const r = await m.sync.runGarminSync({ userId: 1, fetchImpl: later.fetchImpl });
    expect(r).toMatchObject({ success: true, fetched: 0, files_synced: 1 });
    expect(later.fileCalls).toEqual(["77"]);
    expect(streamRows()).toEqual([{ activity_id: "77", status: "ok", parser_version: GARMIN_STREAMS_PARSER_VERSION }]);
  });

  it("a file failure does not fail the sync; a transient one is retried, a 404 is not", async () => {
    const items = [activity(1, 1), activity(2, 2), activity(3, 3), activity(4, 4)];
    const g = garminFetch(items, { "1": 500, "2": 404, "3": "network", "4": "zip" });
    await connect(g.fetchImpl);
    const r = await m.sync.runGarminSync({ userId: 1, fetchImpl: g.fetchImpl });

    expect(r).toMatchObject({ success: true, fetched: 4, files_synced: 1, files_failed: 3, files_pending: 2 });
    // The activities themselves are stored regardless.
    expect(rows("SELECT activity_id FROM garmin_activities")).toHaveLength(4);
    expect(streamRows()).toEqual([
      { activity_id: "2", status: "no_file", parser_version: GARMIN_STREAMS_PARSER_VERSION },
      { activity_id: "4", status: "ok", parser_version: GARMIN_STREAMS_PARSER_VERSION },
    ]);

    const again = await m.sync.runGarminSync({ userId: 1, fetchImpl: g.fetchImpl });
    expect(g.fileCalls.slice(4).sort()).toEqual(["1", "3"]); // 2 (404) is not retried, 4 is done
    expect(again).toMatchObject({ success: true, files_failed: 2, files_pending: 2 });
  });

  it("tombstones an undecodable file (and keeps no streams) instead of retrying it every tick", async () => {
    const g = garminFetch([activity(9, 1)], { "9": "garbage" });
    await connect(g.fetchImpl);
    const r = await m.sync.runGarminSync({ userId: 1, fetchImpl: g.fetchImpl });
    expect(r).toMatchObject({ success: true, files_failed: 1, files_pending: 0 });
    expect(streamRows()).toEqual([{ activity_id: "9", status: "parse_error", parser_version: GARMIN_STREAMS_PARSER_VERSION }]);
    await m.sync.runGarminSync({ userId: 1, fetchImpl: g.fetchImpl });
    expect(g.fileCalls).toEqual(["9"]);
    const wid = rows<{ workout_id: string }>("SELECT workout_id FROM garmin_activities")[0].workout_id;
    expect(m.garminDb.getGarminStreamsForWorkout(1, wid)).toBeNull(); // only status 'ok' is served
  });

  it("stops the file phase quietly when Garmin rejects the credential, without failing the sync", async () => {
    const g = garminFetch([activity(1, 1), activity(2, 2)], {}, 401);
    await connect(g.fetchImpl);
    const r = await m.sync.runGarminSync({ userId: 1, fetchImpl: g.fetchImpl });
    expect(r).toMatchObject({ success: true, fetched: 2, files_synced: 0, files_failed: 0, files_pending: 2 });
    expect(g.fileCalls).toHaveLength(1); // did not hammer the API after the first 401
    expect(streamRows()).toEqual([]);
  });

  it("stores a bare FIT (non-zip) download as format 'fit'", async () => {
    const g = garminFetch([activity(5, 1)], { "5": "fit" });
    await connect(g.fetchImpl);
    await m.sync.runGarminSync({ userId: 1, fetchImpl: g.fetchImpl });
    expect(rows("SELECT format FROM garmin_activity_files")).toEqual([{ format: "fit" }]);
    expect(streamRows()[0].status).toBe("ok");
  });

  it("re-derives from the stored file when the parser version is older, without downloading", async () => {
    const g = garminFetch([activity(5, 1)]);
    await connect(g.fetchImpl);
    await m.sync.runGarminSync({ userId: 1, fetchImpl: g.fetchImpl });
    const db = new Database(dbFile);
    db.prepare("UPDATE garmin_activity_streams SET parser_version = 0, series = NULL").run();
    db.close();

    const r = await m.sync.runGarminSync({ userId: 1, fetchImpl: g.fetchImpl });
    expect(r).toMatchObject({ files_synced: 1, files_pending: 0 });
    expect(g.fileCalls).toEqual(["5"]); // still only the original download
    expect(streamRows()).toEqual([{ activity_id: "5", status: "ok", parser_version: GARMIN_STREAMS_PARSER_VERSION }]);
    expect(rows<{ series: string }>("SELECT series FROM garmin_activity_streams")[0].series).toContain("step_sec");
  });

  it("flag off = a no-op: no request, no rows", async () => {
    const g = garminFetch([activity(1, 1)]);
    await connect(g.fetchImpl);
    process.env.GARMIN = "0";
    const r = await m.sync.runGarminSync({ userId: 1, fetchImpl: g.fetchImpl });
    expect(r).toMatchObject({ success: false, skipped: "disabled", files_synced: 0 });
    expect(g.fileCalls).toEqual([]);
    expect(rows("SELECT * FROM garmin_activity_files")).toEqual([]);
    expect(rows("SELECT * FROM garmin_activity_streams")).toEqual([]);
  });

  it("bounds the file phase by wall-clock budget as well", async () => {
    const g = garminFetch([activity(1, 1), activity(2, 2)]);
    await connect(g.fetchImpl);
    await m.sync.runGarminSync({ userId: 1, fetchImpl: g.fetchImpl });
    const db = new Database(dbFile);
    db.prepare("DELETE FROM garmin_activity_streams").run();
    db.prepare("DELETE FROM garmin_activity_files").run();
    db.close();
    g.fileCalls.length = 0;
    const out = await m.sync.syncActivityFiles({ userId: 1, accessToken: "t", fetchImpl: g.fetchImpl, budgetMs: -1 });
    expect(out).toEqual({ synced: 0, failed: 0, pending: 2 });
    expect(g.fileCalls).toEqual([]);
  });
});

describe("tenant isolation", () => {
  it("never serves one user's streams or laps to another, and keeps files per user", async () => {
    const g = garminFetch([activity(900, 1)]);
    await connect(g.fetchImpl, 1);
    await m.sync.runGarminSync({ userId: 1, fetchImpl: g.fetchImpl });
    const wid = rows<{ workout_id: string }>("SELECT workout_id FROM garmin_activities WHERE user_id = 1")[0].workout_id;

    expect(m.garminDb.getGarminStreamsForWorkout(1, wid)).not.toBeNull();
    expect(m.garminDb.getGarminStreamsForWorkout(2, wid)).toBeNull();
    expect(m.garminDb.getGarminLapsForWorkouts(1, [wid]).get(wid)).toHaveLength(2);
    expect(m.garminDb.getGarminLapsForWorkouts(2, [wid]).size).toBe(0);

    // The same Garmin activity id synced by user 2 is its own row (PK is per user).
    const g2 = garminFetch([activity(900, 1)]);
    await connect(g2.fetchImpl, 2);
    await m.sync.runGarminSync({ userId: 2, fetchImpl: g2.fetchImpl });
    expect(rows("SELECT user_id FROM garmin_activity_files ORDER BY user_id")).toEqual([
      { user_id: 1 },
      { user_id: 2 },
    ]);
    expect(rows("SELECT user_id FROM garmin_activity_streams ORDER BY user_id")).toEqual([
      { user_id: 1 },
      { user_id: 2 },
    ]);
    // User 2's run does not pick up user 1's pending work (and vice versa).
    expect(g2.fileCalls).toEqual(["900"]);
  });
});

describe("Whoop re-sync does not wipe Garmin streams", () => {
  it("keeps the streams after the Whoop sync's INSERT OR REPLACE rewrites the workout", async () => {
    const start = "2026-11-30T12:00:00.000Z";
    const whoop = {
      id: "whoop-run-1",
      start,
      end: "2026-11-30T12:20:00.000Z",
      sport_name: "activity",
      score_state: "SCORED",
      score: {
        average_heart_rate: 140,
        max_heart_rate: 160,
        strain: 10,
        kilojoule: 1000,
        distance_meter: null,
        zone_durations: {
          zone_zero_milli: 0,
          zone_one_milli: 1,
          zone_two_milli: 1,
          zone_three_milli: 1,
          zone_four_milli: 1,
          zone_five_milli: 1,
        },
      },
    };
    m.upsert.upsertWorkout(whoop, 1, TZ);
    const g = garminFetch([activity(321, 0)]);
    await connect(g.fetchImpl);
    await m.sync.runGarminSync({ userId: 1, fetchImpl: g.fetchImpl });
    expect(m.garminDb.getGarminStreamsForWorkout(1, "whoop-run-1")).not.toBeNull();

    m.upsert.upsertWorkout(whoop, 1, TZ);
    m.upsert.upsertWorkout(whoop, 1, TZ);
    const s = m.garminDb.getGarminStreamsForWorkout(1, "whoop-run-1");
    expect(s?.series?.hr).toHaveLength(60);
    expect(s?.route).not.toBeNull();
  });
});
