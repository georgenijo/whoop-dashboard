// @vitest-environment node
import { mkdtempSync, rmSync } from "node:fs";
import path from "node:path";
import { tmpdir } from "node:os";
import Database from "better-sqlite3";
import { afterAll, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";

vi.mock("server-only", () => ({}));

const tmpRoot = mkdtempSync(path.join(tmpdir(), "scheduled-workouts-"));
const dbFile = path.join(tmpRoot, "test.db");
process.env.WHOOP_DB_PATH = dbFile;
new Database(dbFile).close();

let store: typeof import("./scheduled-workouts");

beforeAll(async () => {
  const conn = await import("./connection");
  conn.openWrite()?.close();
  const db = new Database(dbFile);
  for (const id of [1, 2]) db.prepare("INSERT OR IGNORE INTO users (id) VALUES (?)").run(id);
  db.close();
  store = await import("./scheduled-workouts");
});

afterAll(() => {
  rmSync(tmpRoot, { recursive: true, force: true });
});

beforeEach(() => {
  const db = new Database(dbFile);
  db.prepare("DELETE FROM scheduled_workouts").run();
  db.close();
});

const input = (date: string, name: string) => ({
  plan_id: null,
  date,
  name,
  sport: "running",
  workout: { sport: "running", steps: [] },
  content_hash: "h",
});

describe("scheduled_workouts is tenant-scoped", () => {
  it("reads, updates and deletes only the owner's rows", () => {
    const mine = store.insertScheduledWorkout(1, input("2026-12-12", "Easy"));
    const theirs = store.insertScheduledWorkout(2, input("2026-12-12", "Easy"));

    expect(store.getScheduledWorkouts(1, "2026-12-01", "2026-12-31").map((r) => r.id)).toEqual([mine.id]);
    expect(store.getScheduledWorkouts(2, "2026-12-01", "2026-12-31").map((r) => r.id)).toEqual([theirs.id]);
    expect(store.getScheduledWorkout(1, "2026-12-12", "Easy")?.id).toBe(mine.id);

    // By id: another user's id is simply not found.
    expect(store.getScheduledWorkoutById(1, theirs.id)).toBeNull();
    expect(store.updateScheduledWorkout(1, theirs.id, { delivery_state: "failed", last_error: "x" })).toBe(false);
    expect(store.deleteScheduledWorkout(1, theirs.id)).toBe(false);
    expect(store.getScheduledWorkoutById(2, theirs.id)).toMatchObject({ delivery_state: "pending", last_error: null });

    expect(store.updateScheduledWorkout(1, mine.id, { delivery_state: "scheduled", garmin_workout_id: "5", garmin_schedule_id: "6" })).toBe(true);
    expect(store.getScheduledWorkoutById(1, mine.id)).toMatchObject({ delivery_state: "scheduled", garmin_schedule_id: "6" });
  });

  it("the unsent-in-window query is per user and needs both Garmin ids", () => {
    const a = store.insertScheduledWorkout(1, input("2026-12-14", "A"));
    store.updateScheduledWorkout(1, a.id, { garmin_workout_id: "1", garmin_schedule_id: "2" });
    const b = store.insertScheduledWorkout(1, input("2026-12-15", "B"));
    store.updateScheduledWorkout(1, b.id, { garmin_workout_id: "3" }); // not scheduled yet
    const c = store.insertScheduledWorkout(2, input("2026-12-14", "C"));
    store.updateScheduledWorkout(2, c.id, { garmin_workout_id: "4", garmin_schedule_id: "5" });

    expect(store.getUnsentInWindow(1, "2026-12-10", "2026-12-17").map((r) => r.name)).toEqual(["A"]);
    expect(store.getUnsentInWindow(2, "2026-12-10", "2026-12-17").map((r) => r.name)).toEqual(["C"]);
    expect(store.getUnsentInWindow(1, "2026-12-10", "2026-12-13")).toEqual([]);
  });

  it("(user, date, name) is unique", () => {
    store.insertScheduledWorkout(1, input("2026-12-12", "Easy"));
    expect(() => store.insertScheduledWorkout(1, input("2026-12-12", "Easy"))).toThrow(/UNIQUE/);
    expect(() => store.insertScheduledWorkout(2, input("2026-12-12", "Easy"))).not.toThrow();
  });
});
