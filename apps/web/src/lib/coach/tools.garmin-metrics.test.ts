// @vitest-environment node
import { mkdtempSync, rmSync } from "node:fs";
import path from "node:path";
import { tmpdir } from "node:os";
import Database from "better-sqlite3";
import { afterAll, afterEach, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";
import { buildSyntheticFit, buildZip } from "@/lib/garmin/__fixtures__/synthetic-activity";

vi.mock("server-only", () => ({}));

const tmpRoot = mkdtempSync(path.join(tmpdir(), "coach-garmin-metrics-"));
const dbFile = path.join(tmpRoot, "test.db");
process.env.WHOOP_DB_PATH = dbFile;
process.env.VAULT_KEY = Buffer.alloc(32, 7).toString("base64");

type Vo2 = { label: string; unit: string; rows: { date: string; sport: string; vo2max: number }[]; truncated?: true };
type Row = { id: string; garmin?: Record<string, unknown> };
type Payload = { rows: Row[]; garmin_vo2max?: Vo2 };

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
    "garmin_vo2max",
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

const RUN = {
  activityId: 9001,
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
  differenceBodyBattery: -20,
  waterEstimated: 380,
  vO2MaxValue: 44,
};

function fetchFor(items: unknown[], fit: Uint8Array) {
  const exp = Math.floor(Date.now() / 1000) + 86_400;
  const b64 = (o: unknown) => Buffer.from(JSON.stringify(o)).toString("base64url");
  const token = `${b64({ alg: "x" })}.${b64({ exp })}.s`;
  const zip = buildZip("a_ACTIVITY.fit", fit);
  return vi.fn(async (input: RequestInfo | URL) => {
    const url = String(input);
    if (url.includes("personalapitoken-service")) return new Response(token);
    if (url.includes("/download-service/files/activity/")) return new Response(new Uint8Array(zip));
    if (url.includes("/maxmet/")) return Response.json([]);
    return Response.json(items);
  }) as unknown as typeof fetch;
}

async function ingest(items: unknown[], fit = buildSyntheticFit({ seconds: 300, workoutFeel: 75, workoutRpe: 70 })) {
  const fetchImpl = fetchFor(items, fit);
  await sync.saveGarminKey(1, "personal-key", fetchImpl);
  await sync.runGarminSync({ userId: 1, fetchImpl });
}

function seedVo2(rows: [string, string, number | null, number | null][], userId = 1) {
  const db = new Database(dbFile);
  const ins = db.prepare(
    "INSERT INTO garmin_vo2max (user_id, calendar_date, sport, value_precise, value, synced_at) VALUES (?, ?, ?, ?, ?, '2026-12-04T00:00:00Z')",
  );
  for (const [d, sport, precise, rounded] of rows) ins.run(userId, d, sport, precise, rounded);
  db.close();
}

async function call(name: "query_workouts" | "query_daily_snapshot", start = "2026-11-01", end = "2026-12-04", userId = 1) {
  const out = await tools.executeTool(
    name,
    { start_date: start, end_date: end },
    { userId, turnState: (await import("./tool-turn-state")).newToolTurnState() },
  );
  return out as Payload & { workouts?: Payload };
}

describe("query_workouts: Garmin run metrics", () => {
  it("adds run_metrics (nulls dropped, texts humanised) and the athlete's feel / RPE", async () => {
    await ingest([RUN]);
    const { rows } = await call("query_workouts");
    const g = rows[0].garmin!;
    expect(g.run_metrics).toEqual({
      aerobic_te: 4.6,
      anaerobic_te: 2.1,
      te_label: "Lactate threshold",
      aerobic_te_message: "Highly improving lactate threshold",
      training_load: 157.5,
      avg_stride_length_cm: 86.9,
      steps: 10132,
      body_battery_delta: -20,
      water_ml: 380,
      vo2max: 44,
    });
    expect(g.feel).toBe(75);
    expect(g.feel_label).toBe("Strong");
    expect(g.rpe).toBe(7);
    // Existing fields are untouched, and nothing raw or positional leaks.
    expect(g.type_key).toBe("running");
    expect(g.extras).toBeUndefined();
    const json = JSON.stringify(rows);
    expect(json).not.toContain("activityName");
    expect(json).not.toMatch(/"(lat|lon|points|route|bbox|series|position)/i);
  });

  it("omits feel / RPE when the athlete entered none, and run_metrics when Garmin reported none", async () => {
    const { activityId, startTimeGMT, duration, activityType } = RUN;
    await ingest([{ activityId, startTimeGMT, duration, activityType }], buildSyntheticFit({ seconds: 300 }));
    const g = (await call("query_workouts")).rows[0].garmin!;
    expect(g.run_metrics).toBeUndefined();
    expect(g.feel).toBeUndefined();
    expect(g.feel_label).toBeUndefined();
    expect(g.rpe).toBeUndefined();
  });

  it("is unchanged with the flag off: no garmin object, no VO2 max", async () => {
    await ingest([RUN]);
    seedVo2([["2026-12-02", "running", 44.9, 45]]);
    process.env.GARMIN = "0";
    const out = await call("query_workouts");
    expect(out.rows[0].garmin).toBeUndefined();
    expect(out.garmin_vo2max).toBeUndefined();
  });
});

describe("query_workouts: Garmin VO2 max", () => {
  it("returns the labelled daily estimates inside the date range, oldest first", async () => {
    seedVo2([
      ["2026-12-02", "running", 44.94, 45],
      ["2026-11-20", "running", 44.04, 44],
      ["2026-10-01", "running", 43.0, 43], // outside the range
      ["2026-12-02", "cycling", 50.46, 50],
      ["2026-11-25", "running", null, 44], // only the rounded value
    ]);
    const { garmin_vo2max } = await call("query_workouts");
    expect(garmin_vo2max).toEqual({
      label: "Garmin VO2 max (est.)",
      unit: "ml/kg/min",
      rows: [
        { date: "2026-11-20", sport: "running", vo2max: 44 },
        { date: "2026-11-25", sport: "running", vo2max: 44 },
        { date: "2026-12-02", sport: "cycling", vo2max: 50.5 },
        { date: "2026-12-02", sport: "running", vo2max: 44.9 },
      ],
    });
  });

  it("also rides along in query_daily_snapshot's workouts, and is absent when nothing is stored", async () => {
    expect((await call("query_workouts")).garmin_vo2max).toBeUndefined();
    seedVo2([["2026-12-02", "running", 44.9, 45]]);
    const snap = await call("query_daily_snapshot");
    expect(snap.workouts?.garmin_vo2max?.rows).toEqual([{ date: "2026-12-02", sport: "running", vo2max: 44.9 }]);
  });

  it("never returns another user's estimates", async () => {
    seedVo2([["2026-12-02", "running", 44.9, 45]], 2);
    expect((await call("query_workouts", "2026-11-01", "2026-12-04", 1)).garmin_vo2max).toBeUndefined();
    expect((await call("query_workouts", "2026-11-01", "2026-12-04", 2)).garmin_vo2max?.rows).toHaveLength(1);
  });

  it("caps a very long series at the newest rows and says so", async () => {
    const rows: [string, string, number, number][] = [];
    for (let i = 0; i < 450; i++) {
      const d = new Date(Date.UTC(2025, 0, 1) + i * 86_400_000).toISOString().slice(0, 10);
      rows.push([d, "running", 40 + i / 100, 40]);
    }
    seedVo2(rows);
    const { garmin_vo2max } = await call("query_workouts", "2025-01-01", "2026-12-04");
    expect(garmin_vo2max!.rows).toHaveLength(400);
    expect(garmin_vo2max!.truncated).toBe(true);
    expect(garmin_vo2max!.rows[399].date).toBe(rows[449][0]); // newest kept
  });
});

describe("Coach surface", () => {
  it("documents the new fields in the tool description and the prompt, without adding a tool", async () => {
    const wk = tools.TOOLS.find((t) => t.name === "query_workouts")!;
    expect(wk.description).toContain("run_metrics");
    expect(wk.description).toContain("garmin_vo2max");
    const { DEFAULT_SYSTEM_PROMPT } = await import("./prompts");
    for (const needle of ["garmin_vo2max", "Garmin VO2 max (est.)", "run_metrics", "feel", "rpe"]) {
      expect(DEFAULT_SYSTEM_PROMPT, needle).toContain(needle);
    }
    expect(tools.TOOLS.map((t) => t.name)).not.toContain("query_vo2max");
  });
});
