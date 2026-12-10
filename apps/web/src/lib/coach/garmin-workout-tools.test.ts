// @vitest-environment node
import { mkdtempSync, rmSync } from "node:fs";
import path from "node:path";
import { tmpdir } from "node:os";
import Database from "better-sqlite3";
import { afterAll, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";
import { COACH_TOOL_REGISTRY } from "./tool-registry";

vi.mock("server-only", () => ({}));

const tmpRoot = mkdtempSync(path.join(tmpdir(), "coach-garmin-workouts-"));
const dbFile = path.join(tmpRoot, "test.db");
process.env.WHOOP_DB_PATH = dbFile;
process.env.VAULT_KEY = Buffer.alloc(32, 4).toString("base64");
new Database(dbFile).close();

// A fake Garmin behind the real adapter interface. Everything above it is real:
// the tool, validation, the delivery state machine and the database.
const calls: string[] = [];
const fake = vi.hoisted(() => ({
  state: "connected" as "connected" | "disconnected" | "needs_reconnect",
  n: 100,
}));

vi.mock("@/lib/garmin/connect-web", async () => {
  const actual = await vi.importActual<typeof import("@/lib/garmin/connect-web")>("@/lib/garmin/connect-web");
  return {
    ...actual,
    garminConnectWebAdapter: {
      state: () => fake.state,
      createWorkout: async (u: number, name: string) => {
        calls.push(`create:${u}:${name}`);
        fake.n += 1;
        return { workoutId: String(fake.n) };
      },
      scheduleWorkout: async (u: number, id: string, date: string) => {
        calls.push(`schedule:${u}:${id}:${date}`);
        fake.n += 1;
        return { scheduleId: String(fake.n) };
      },
      sendToDevice: async (u: number, id: string) => {
        calls.push(`send:${u}:${id}`);
        return { deviceId: "1" };
      },
      unscheduleWorkout: async (u: number, id: string) => {
        calls.push(`unschedule:${u}:${id}`);
      },
      deleteWorkout: async (u: number, id: string) => {
        calls.push(`delete:${u}:${id}`);
      },
    },
  };
});

import { localDate, resolveCoachTimeZone } from "./local-time";
import { shiftDate } from "@/lib/range";

type Tools = typeof import("./tools");
let tools: Tools;
let upsertUserSettings: typeof import("@/lib/db/user_settings").upsertUserSettings;

beforeAll(async () => {
  const conn = await import("@/lib/db/connection");
  conn.openWrite()?.close();
  const db = new Database(dbFile);
  for (const id of [1, 2]) db.prepare("INSERT OR IGNORE INTO users (id) VALUES (?)").run(id);
  db.close();
  tools = await import("./tools");
  ({ upsertUserSettings } = await import("@/lib/db/user_settings"));
});

afterAll(() => {
  rmSync(tmpRoot, { recursive: true, force: true });
});

beforeEach(() => {
  calls.length = 0;
  fake.state = "connected";
  fake.n = 100;
  const db = new Database(dbFile);
  db.prepare("DELETE FROM scheduled_workouts").run();
  db.prepare("DELETE FROM user_settings").run();
  db.close();
});

const today = () => localDate(new Date(), resolveCoachTimeZone(null));
const inDays = (n: number) => shiftDate(today(), n);

const run = (name: string, input: unknown, userId = 1) =>
  tools.executeTool(name, input, { userId, turnState: tools.newToolTurnState() });

const threeByMile = {
  sport: "running",
  steps: [
    { kind: "warmup", end: { type: "time", seconds: 600 } },
    {
      kind: "repeat",
      iterations: 3,
      steps: [
        { kind: "interval", end: { type: "distance", distance: 1, distance_unit: "mi" }, target: { type: "pace", pace_fast: "7:10", pace_slow: "7:30", pace_unit: "mi" } },
        { kind: "recovery", end: { type: "time", seconds: 120 } },
      ],
    },
    { kind: "cooldown", end: { type: "time", seconds: 600 } },
  ],
};

type ScheduleResult = {
  success: boolean;
  summary: Record<string, number>;
  results: { id: number; date: string; name: string; status: string; sent_to_device: boolean; unchanged?: boolean; error?: string }[];
  delivery_note: string;
};

describe("tool registration", () => {
  it("registers the three Garmin tools, with the many-optional-field ones non-strict for Anthropic", () => {
    const byName = new Map(COACH_TOOL_REGISTRY.map((t) => [t.name, t]));
    for (const name of ["schedule_garmin_workouts", "list_scheduled_workouts", "remove_scheduled_workout"] as const) {
      expect(byName.get(name)?.requires).toBe("garmin_connect");
    }
    expect(byName.get("schedule_garmin_workouts")!.anthropicStrict).toBe(false);
    expect(byName.get("remove_scheduled_workout")!.anthropicStrict).toBe(false);
    expect(byName.get("list_scheduled_workouts")!.anthropicStrict).toBe(true);
    const desc = byName.get("schedule_garmin_workouts")!.description;
    expect(desc).toMatch(/next sync/);
    expect(desc).toMatch(/never say it is already on the watch/i);
  });
});

describe("schedule_garmin_workouts", () => {
  it("errors clearly when Garmin Connect is not connected, without calling Garmin", async () => {
    fake.state = "disconnected";
    await expect(run("schedule_garmin_workouts", { workouts: [{ date: inDays(1), name: "Easy", workout: threeByMile }] })).rejects.toMatchObject({
      message: expect.stringMatching(/connect Garmin Connect in Settings/i),
      details: { code: "garmin_connect_not_connected" },
    });
    expect(calls).toEqual([]);
  });

  it("asks for a reconnect when the saved connection is known dead", async () => {
    fake.state = "needs_reconnect";
    await expect(run("schedule_garmin_workouts", { workouts: [{ date: inDays(1), name: "Easy", workout: threeByMile }] })).rejects.toMatchObject({
      details: { code: "garmin_connect_needs_reconnect" },
    });
    expect(calls).toEqual([]);
  });

  it("creates, schedules and sends a near-term workout and reports it honestly", async () => {
    const res = (await run("schedule_garmin_workouts", { workouts: [{ date: inDays(2), name: "Tempo 3 x 1 mi", workout: threeByMile }] })) as ScheduleResult;
    expect(res.success).toBe(true);
    expect(res.summary).toEqual({ requested: 1, sent_to_device: 1, scheduled: 0, created: 0, failed: 0 });
    expect(res.results[0]).toMatchObject({ status: "sent_to_device", sent_to_device: true, name: "Tempo 3 x 1 mi" });
    expect(calls).toEqual(["create:1:Tempo 3 x 1 mi", `schedule:1:101:${inDays(2)}`, "send:1:101"]);
    expect(res.delivery_note).toMatch(/next sync/);
    expect(res.delivery_note).toMatch(/Never say it is already on the watch/);
  });

  it("only schedules a far-off workout and says the watch gets it later", async () => {
    const res = (await run("schedule_garmin_workouts", { workouts: [{ date: inDays(20), name: "Long", workout: threeByMile }] })) as ScheduleResult;
    expect(res.results[0].status).toBe("scheduled");
    expect(calls.some((c) => c.startsWith("send:"))).toBe(false);
    expect(res.delivery_note).toMatch(/more than a week ahead/);
  });

  it("is idempotent across calls (a retry changes nothing)", async () => {
    const input = { workouts: [{ date: inDays(2), name: "Tempo", workout: threeByMile }] };
    await run("schedule_garmin_workouts", input);
    const n = calls.length;
    const again = (await run("schedule_garmin_workouts", input)) as ScheduleResult;
    expect(calls.length).toBe(n);
    expect(again.results[0]).toMatchObject({ status: "sent_to_device", unchanged: true });
  });

  it("uses the user's distance unit when a step leaves it out", async () => {
    upsertUserSettings({ user_id: 1, distance_unit: "mi" });
    const wk = { sport: "running", steps: [{ kind: "interval", end: { type: "distance", distance: 2 } }] };
    await run("schedule_garmin_workouts", { workouts: [{ date: inDays(1), name: "Two miles", workout: wk }] });
    const rows = (await run("list_scheduled_workouts", { start_date: inDays(0), end_date: inDays(3) })) as { rows: { workout: { steps: { end: { meters: number } }[] } }[] };
    expect(rows.rows[0].workout.steps[0].end.meters).toBe(3218.7);
  });

  const rejects: [string, unknown, string][] = [
    ["an empty list", { workouts: [] }, "invalid_workouts"],
    ["a past date", { workouts: [{ date: shiftDate(new Date().toISOString().slice(0, 10), -3), name: "x", workout: threeByMile }] }, "date_in_past"],
    ["a made-up date", { workouts: [{ date: "2026-02-30", name: "x", workout: threeByMile }] }, "invalid_date"],
    ["a date too far ahead", { workouts: [{ date: inDays(400), name: "x", workout: threeByMile }] }, "date_too_far"],
    ["a missing name", { workouts: [{ date: inDays(1), name: "  ", workout: threeByMile }] }, "invalid_name"],
    ["a too-long name", { workouts: [{ date: inDays(1), name: "n".repeat(81), workout: threeByMile }] }, "invalid_name"],
    ["a duplicate date and name", { workouts: [{ date: inDays(1), name: "a", workout: threeByMile }, { date: inDays(1), name: "a", workout: threeByMile }] }, "duplicate_workout"],
    ["a bad plan id", { workouts: [{ date: inDays(1), name: "a", plan_id: -2, workout: threeByMile }] }, "invalid_plan_id"],
    ["invalid steps", { workouts: [{ date: inDays(1), name: "a", workout: { sport: "running", steps: [{ kind: "interval" }] } }] }, "invalid_workout_steps"],
  ];
  it.each(rejects)("rejects %s before touching Garmin", async (_label, input, code) => {
    await expect(run("schedule_garmin_workouts", input)).rejects.toMatchObject({ details: expect.objectContaining({ code }) });
    expect(calls).toEqual([]);
  });

  it("limits a call to 14 workouts", async () => {
    const many = Array.from({ length: 15 }, (_, i) => ({ date: inDays(1), name: `w${i}`, workout: threeByMile }));
    await expect(run("schedule_garmin_workouts", { workouts: many })).rejects.toMatchObject({ details: { code: "too_many_workouts" } });
  });

  it("names the failing step path so the model can correct itself", async () => {
    const bad = { sport: "running", steps: [{ kind: "interval", end: { type: "time", seconds: 600 }, target: { type: "pace", pace_fast: "9:00", pace_slow: "8:00" } }] };
    await expect(run("schedule_garmin_workouts", { workouts: [{ date: inDays(1), name: "a", workout: bad }] })).rejects.toMatchObject({
      message: expect.stringContaining("workout.steps[0].target"),
    });
  });
});

describe("list_scheduled_workouts and remove_scheduled_workout", () => {
  it("lists only the caller's workouts in the range, with status", async () => {
    await run("schedule_garmin_workouts", { workouts: [{ date: inDays(2), name: "Mine", workout: threeByMile }] }, 1);
    await run("schedule_garmin_workouts", { workouts: [{ date: inDays(2), name: "Theirs", workout: threeByMile }] }, 2);
    const mine = (await run("list_scheduled_workouts", { start_date: inDays(0), end_date: inDays(5) }, 1)) as { rows: { name: string; status: string }[] };
    expect(mine.rows.map((r) => [r.name, r.status])).toEqual([["Mine", "sent_to_device"]]);
    const none = (await run("list_scheduled_workouts", { start_date: inDays(10), end_date: inDays(12) }, 1)) as { rows: unknown[] };
    expect(none.rows).toEqual([]);
  });

  it("removes by id or by date and name, and not another user's", async () => {
    await run("schedule_garmin_workouts", { workouts: [{ date: inDays(2), name: "Mine", workout: threeByMile }] }, 1);
    const listed = (await run("list_scheduled_workouts", { start_date: inDays(0), end_date: inDays(5) }, 1)) as { rows: { id: number }[] };
    const id = listed.rows[0].id;

    calls.length = 0;
    expect(await run("remove_scheduled_workout", { id }, 2)).toMatchObject({ success: false, reason: "not_found" });
    expect(calls).toEqual([]);

    expect(await run("remove_scheduled_workout", { date: inDays(2), name: "Mine" }, 1)).toMatchObject({ success: true, removed: true });
    expect(calls).toEqual(["unschedule:1:102", "delete:1:101"]);
    expect(((await run("list_scheduled_workouts", { start_date: inDays(0), end_date: inDays(5) }, 1)) as { rows: unknown[] }).rows).toEqual([]);
  });

  it("requires an id, or a date and name; and a connection", async () => {
    await expect(run("remove_scheduled_workout", {})).rejects.toMatchObject({ details: { code: "missing_target" } });
    fake.state = "disconnected";
    await expect(run("remove_scheduled_workout", { id: 3 })).rejects.toMatchObject({ details: { code: "garmin_connect_not_connected" } });
  });
});

describe("per-user tool selection", () => {
  const GARMIN = ["schedule_garmin_workouts", "list_scheduled_workouts", "remove_scheduled_workout"];
  const selected = async () => {
    const { selectCoachTools } = await import("./tool-selection");
    return selectCoachTools(1).map((tool) => tool.name);
  };

  it("withholds the Garmin tools from a user without Garmin Connect", async () => {
    fake.state = "disconnected";
    const names = await selected();
    for (const name of GARMIN) expect(names).not.toContain(name);
    expect(names).toContain("query_recovery");
    expect(names).toContain("trigger_whoop_sync");
  });

  it.each(["connected", "needs_reconnect"] as const)("gives the Garmin tools to a %s user", async (state) => {
    fake.state = state;
    const names = await selected();
    for (const name of GARMIN) expect(names).toContain(name);
  });

  it("rejects, without executing, a call to a tool the user was not given", async () => {
    fake.state = "disconnected";
    for (const [name, input] of [
      ["list_scheduled_workouts", { start_date: inDays(0), end_date: inDays(3) }],
      ["remove_scheduled_workout", { id: 1 }],
      ["schedule_garmin_workouts", { workouts: [{ date: inDays(1), name: "Easy", workout: threeByMile }] }],
    ] as const) {
      await expect(run(name, input)).rejects.toMatchObject({ details: { code: "garmin_connect_not_connected", tool: name } });
    }
    expect(calls).toEqual([]);
  });

  it("rejects a tool that is not in the registry at all", async () => {
    await expect(run("drop_all_tables", {})).rejects.toMatchObject({ details: { code: "unknown_tool", tool: "drop_all_tables" } });
  });

  it("still executes the Garmin tools for a needs_reconnect user, so the handler can ask for a reconnect", async () => {
    fake.state = "needs_reconnect";
    await expect(run("remove_scheduled_workout", { id: 3 })).rejects.toMatchObject({
      details: { code: "garmin_connect_needs_reconnect" },
    });
  });
});
