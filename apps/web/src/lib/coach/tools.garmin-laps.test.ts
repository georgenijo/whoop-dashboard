// @vitest-environment node
import { mkdtempSync, rmSync } from "node:fs";
import path from "node:path";
import { tmpdir } from "node:os";
import Database from "better-sqlite3";
import { afterAll, afterEach, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";
import { buildSyntheticFit, buildZip, SYNTH_CENTER } from "@/lib/garmin/__fixtures__/synthetic-activity";

vi.mock("server-only", () => ({}));

const tmpRoot = mkdtempSync(path.join(tmpdir(), "coach-garmin-laps-"));
const dbFile = path.join(tmpRoot, "test.db");
process.env.WHOOP_DB_PATH = dbFile;
process.env.VAULT_KEY = Buffer.alloc(32, 7).toString("base64");

type Row = {
  id: string;
  garmin?: { laps?: Record<string, number>[]; lap_count?: number; type_key?: string };
};
type Payload = { rows: Row[] };

let tools: typeof import("./tools");
let sync: typeof import("@/lib/garmin/sync");

beforeAll(async () => {
  new Database(dbFile).close();
  const conn = await import("@/lib/db/connection");
  conn.openWrite()?.close();
  const db = new Database(dbFile);
  for (const id of [1, 2]) db.prepare("INSERT OR IGNORE INTO users (id, timezone) VALUES (?, 'UTC')").run(id);
  db.close();
  tools = await import("./tools");
  sync = await import("@/lib/garmin/sync");
});

beforeEach(() => {
  process.env.GARMIN = "1";
  sync.clearGarminTokenCache();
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

function activity(id: number, daysAgo: number) {
  const start = new Date(Date.UTC(2026, 10, 30, 12, 0, 0) - daysAgo * 86_400_000);
  return {
    activityId: id,
    startTimeGMT: start.toISOString().slice(0, 19).replace("T", " "),
    duration: 1200,
    distance: 3600,
    averageHR: 140,
    maxHR: 160,
    activityType: { typeKey: "running" },
  };
}

function fetchFor(items: unknown[], laps = 4) {
  const exp = Math.floor(Date.now() / 1000) + 86_400;
  const b64 = (o: unknown) => Buffer.from(JSON.stringify(o)).toString("base64url");
  const token = `${b64({ alg: "x" })}.${b64({ exp })}.s`;
  const zip = buildZip("a_ACTIVITY.fit", buildSyntheticFit({ seconds: 400, laps }));
  return vi.fn(async (input: RequestInfo | URL) => {
    const url = String(input);
    if (url.includes("personalapitoken-service")) return new Response(token);
    if (url.includes("/download-service/files/activity/")) return new Response(new Uint8Array(zip));
    return Response.json(items);
  }) as unknown as typeof fetch;
}

async function queryWorkouts(userId = 1): Promise<Payload> {
  const out = await tools.executeTool(
    "query_workouts",
    { start_date: "2026-11-01", end_date: "2026-12-01" },
    { userId, turnState: (await import("./tool-turn-state")).newToolTurnState() },
  );
  return out as Payload;
}

async function ingest(items: unknown[], runs = 1, laps = 4) {
  const fetchImpl = fetchFor(items, laps);
  await sync.saveGarminKey(1, "personal-key", fetchImpl);
  for (let i = 0; i < runs; i++) await sync.runGarminSync({ userId: 1, fetchImpl });
}

describe("query_workouts: Garmin laps", () => {
  it("adds a compact laps array to the garmin object, with no GPS or per-second data", async () => {
    await ingest([activity(1, 1)]);
    const { rows } = await queryWorkouts();
    const g = rows[0].garmin!;
    expect(g.type_key).toBe("running");
    expect(g.lap_count).toBe(4);
    expect(g.laps).toHaveLength(4);
    expect(g.laps![0]).toEqual({
      n: 1,
      distance_m: 300,
      duration_s: 100,
      pace_s_per_km: 333,
      avg_hr: 130,
      max_hr: 135,
      elev_gain_m: 10,
      elev_loss_m: 8,
      avg_cadence_spm: 165,
      avg_power_w: 230,
    });

    const json = JSON.stringify(rows);
    expect(json).not.toMatch(/"(lat|lon|points|route|bbox|series|position)/i);
    expect(json).not.toContain(String(SYNTH_CENTER.lat));
    // Small: four laps cost well under a kilobyte.
    expect(JSON.stringify(g.laps).length).toBeLessThan(700);
  });

  it("limits laps to the 10 most recent Garmin workouts, older rows keep only lap_count", async () => {
    const items = Array.from({ length: 12 }, (_, i) => activity(100 + i, i));
    await ingest(items, 2);
    const { rows } = await queryWorkouts();
    expect(rows).toHaveLength(12);
    const withLaps = rows.filter((r) => r.garmin?.laps);
    expect(withLaps).toHaveLength(10);
    expect(rows.every((r) => r.garmin?.lap_count === 4)).toBe(true);
    // Rows are newest-first, so the two oldest are the ones without laps.
    expect(rows.slice(10).every((r) => r.garmin?.laps === undefined)).toBe(true);
  });

  it("caps laps per workout", async () => {
    await ingest([activity(1, 1)], 1, 100);
    const { rows } = await queryWorkouts();
    expect(rows[0].garmin!.lap_count).toBe(100);
    expect(rows[0].garmin!.laps).toHaveLength(60);
  });

  it("does not leak another user's laps", async () => {
    await ingest([activity(1, 1)]);
    const other = await queryWorkouts(2);
    expect(other.rows).toEqual([]);
  });

  it("flag off: rows carry no garmin object at all", async () => {
    await ingest([activity(1, 1)]);
    process.env.GARMIN = "0";
    const { rows } = await queryWorkouts();
    expect(rows[0].garmin).toBeUndefined();
  });

  it("documents laps in the tool description", () => {
    const d = tools.TOOLS.find((t) => t.name === "query_workouts")!.description;
    expect(d).toContain("laps");
    expect(d).toContain("no GPS");
  });
});
