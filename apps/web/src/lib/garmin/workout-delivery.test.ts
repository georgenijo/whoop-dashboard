// @vitest-environment node
import { mkdtempSync, rmSync } from "node:fs";
import path from "node:path";
import { tmpdir } from "node:os";
import Database from "better-sqlite3";
import { afterAll, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";

vi.mock("server-only", () => ({}));

const tmpRoot = mkdtempSync(path.join(tmpdir(), "garmin-delivery-"));
const dbFile = path.join(tmpRoot, "test.db");
process.env.WHOOP_DB_PATH = dbFile;
process.env.VAULT_KEY = Buffer.alloc(32, 3).toString("base64");
new Database(dbFile).close();

import { GarminConnectError } from "./connect-web/errors";
import type { WorkoutDeliveryAdapter } from "./connect-web/adapter";
import type { StructuredWorkout } from "./connect-web/workout-model";

let delivery: typeof import("./workout-delivery");
let store: typeof import("@/lib/db/scheduled-workouts");

beforeAll(async () => {
  const conn = await import("@/lib/db/connection");
  conn.openWrite()?.close();
  const db = new Database(dbFile);
  db.prepare("INSERT OR IGNORE INTO users (id) VALUES (1)").run();
  db.prepare("INSERT OR IGNORE INTO users (id) VALUES (2)").run();
  db.close();
  delivery = await import("./workout-delivery");
  store = await import("@/lib/db/scheduled-workouts");
});

afterAll(() => {
  rmSync(tmpRoot, { recursive: true, force: true });
});

beforeEach(() => {
  const db = new Database(dbFile);
  db.prepare("DELETE FROM scheduled_workouts").run();
  db.close();
});

// 2026-12-10 10:00 in New York (the default zone): the watch window runs through 2026-12-17.
const NOW = new Date("2026-12-10T15:00:00Z");

const easy: StructuredWorkout = {
  sport: "running",
  steps: [{ kind: "interval", end: { type: "time", seconds: 1800 }, target: { type: "hr_zone", zone: 2 } }],
};
const tempo: StructuredWorkout = {
  sport: "running",
  steps: [
    { kind: "warmup", end: { type: "time", seconds: 600 } },
    { kind: "interval", end: { type: "distance", meters: 5000 }, target: { type: "pace", min_mps: 3.3, max_mps: 3.5 } },
    { kind: "cooldown", end: { type: "time", seconds: 600 } },
  ],
};

type Fake = WorkoutDeliveryAdapter & {
  log: string[];
  failNext: Partial<Record<"create" | "schedule" | "send" | "unschedule" | "delete", GarminConnectError>>;
};

function fakeAdapter(): Fake {
  let n = 100;
  const f: Fake = {
    log: [],
    failNext: {},
    state: () => "connected",
    async createWorkout(userId, name) {
      f.log.push(`create:${userId}:${name}`);
      const err = f.failNext.create;
      if (err) {
        delete f.failNext.create;
        throw err;
      }
      n += 1;
      return { workoutId: String(n) };
    },
    async scheduleWorkout(userId, workoutId, date) {
      f.log.push(`schedule:${userId}:${workoutId}:${date}`);
      const err = f.failNext.schedule;
      if (err) {
        delete f.failNext.schedule;
        throw err;
      }
      n += 1;
      return { scheduleId: String(n) };
    },
    async sendToDevice(userId, workoutId) {
      f.log.push(`send:${userId}:${workoutId}`);
      const err = f.failNext.send;
      if (err) {
        delete f.failNext.send;
        throw err;
      }
      return { deviceId: "9" };
    },
    async unscheduleWorkout(userId, scheduleId) {
      f.log.push(`unschedule:${userId}:${scheduleId}`);
      const err = f.failNext.unschedule;
      if (err) {
        delete f.failNext.unschedule;
        throw err;
      }
    },
    async deleteWorkout(userId, workoutId) {
      f.log.push(`delete:${userId}:${workoutId}`);
      const err = f.failNext.delete;
      if (err) {
        delete f.failNext.delete;
        throw err;
      }
    },
  };
  return f;
}

const deps = (adapter: WorkoutDeliveryAdapter, at: Date = NOW) => ({ adapter, now: () => at });

describe("scheduleWorkouts", () => {
  it("creates, schedules and sends a workout inside the one-week window", async () => {
    const a = fakeAdapter();
    const [r] = await delivery.scheduleWorkouts(1, [{ date: "2026-12-12", name: "Easy 30", workout: easy }], deps(a));
    expect(a.log).toEqual(["create:1:Easy 30", "schedule:1:101:2026-12-12", "send:1:101"]);
    expect(r).toMatchObject({ status: "sent_to_device", sent_to_device: true, garmin_workout_id: "101", garmin_schedule_id: "102" });
    expect(r.error).toBeUndefined();
    const row = store.getScheduledWorkout(1, "2026-12-12", "Easy 30")!;
    expect(row).toMatchObject({ delivery_state: "sent", garmin_workout_id: "101", garmin_schedule_id: "102", last_error: null });
    expect(row.sent_at).toBe(NOW.toISOString());
  });

  it("schedules but does not send a workout beyond the window", async () => {
    const a = fakeAdapter();
    const [r] = await delivery.scheduleWorkouts(1, [{ date: "2026-12-18", name: "Long run", workout: easy }], deps(a));
    expect(a.log).toEqual(["create:1:Long run", "schedule:1:101:2026-12-18"]);
    expect(r).toMatchObject({ status: "scheduled", sent_to_device: false });
    expect(store.getScheduledWorkout(1, "2026-12-18", "Long run")).toMatchObject({ delivery_state: "scheduled", sent_at: null });
  });

  it("sends a workout dated exactly seven days out, not eight", async () => {
    const a = fakeAdapter();
    const out = await delivery.scheduleWorkouts(
      1,
      [
        { date: "2026-12-17", name: "day 7", workout: easy },
        { date: "2026-12-18", name: "day 8", workout: easy },
      ],
      deps(a),
    );
    expect(out.map((r) => r.status)).toEqual(["sent_to_device", "scheduled"]);
  });

  it("is idempotent: the same call again makes no Garmin requests and creates no duplicate", async () => {
    const a = fakeAdapter();
    const item = { date: "2026-12-12", name: "Easy 30", workout: easy };
    await delivery.scheduleWorkouts(1, [item], deps(a));
    const before = a.log.length;
    const [again] = await delivery.scheduleWorkouts(1, [item], deps(a));
    expect(a.log.length).toBe(before);
    expect(again).toMatchObject({ status: "sent_to_device", unchanged: true });
    expect(store.getScheduledWorkouts(1, "2026-12-01", "2026-12-31")).toHaveLength(1);
  });

  it("a different workout under the same date and name replaces the old one on Garmin", async () => {
    const a = fakeAdapter();
    await delivery.scheduleWorkouts(1, [{ date: "2026-12-12", name: "Quality", workout: easy }], deps(a));
    a.log.length = 0;
    const [r] = await delivery.scheduleWorkouts(1, [{ date: "2026-12-12", name: "Quality", workout: tempo }], deps(a));
    expect(a.log).toEqual([
      "unschedule:1:102",
      "delete:1:101",
      "create:1:Quality",
      "schedule:1:103:2026-12-12",
      "send:1:103",
    ]);
    expect(r.status).toBe("sent_to_device");
    const rows = store.getScheduledWorkouts(1, "2026-12-01", "2026-12-31");
    expect(rows).toHaveLength(1);
    expect(rows[0].workout).toEqual(tempo);
  });

  it("keeps the old version when it cannot be removed, rather than duplicating", async () => {
    const a = fakeAdapter();
    await delivery.scheduleWorkouts(1, [{ date: "2026-12-12", name: "Quality", workout: easy }], deps(a));
    a.failNext.unschedule = new GarminConnectError("unreachable", "Garmin is down");
    const [r] = await delivery.scheduleWorkouts(1, [{ date: "2026-12-12", name: "Quality", workout: tempo }], deps(a));
    expect(r.status).toBe("failed");
    expect(store.getScheduledWorkout(1, "2026-12-12", "Quality")?.workout).toEqual(easy);
  });

  it("a failed create reports failed, and a retry picks it up without duplicating", async () => {
    const a = fakeAdapter();
    a.failNext.create = new GarminConnectError("unreachable", "Couldn't reach Garmin while creating the workout.");
    const item = { date: "2026-12-12", name: "Easy 30", workout: easy };
    const [first] = await delivery.scheduleWorkouts(1, [item], deps(a));
    expect(first).toMatchObject({ status: "failed", sent_to_device: false });
    expect(first.error).toMatch(/Couldn't reach Garmin/);
    expect(store.getScheduledWorkout(1, "2026-12-12", "Easy 30")).toMatchObject({ delivery_state: "failed" });

    const [second] = await delivery.scheduleWorkouts(1, [item], deps(a));
    expect(second.status).toBe("sent_to_device");
    expect(a.log.filter((l) => l.startsWith("create:"))).toHaveLength(2); // the failed attempt and the retry
    expect(store.getScheduledWorkouts(1, "2026-12-01", "2026-12-31")).toHaveLength(1);
  });

  it("a failed schedule keeps the created workout id and a retry only schedules and sends", async () => {
    const a = fakeAdapter();
    a.failNext.schedule = new GarminConnectError("rejected", "Garmin rejected the request while scheduling the workout (HTTP 400).");
    const item = { date: "2026-12-12", name: "Easy 30", workout: easy };
    const [first] = await delivery.scheduleWorkouts(1, [item], deps(a));
    expect(first).toMatchObject({ status: "failed", garmin_workout_id: "101", garmin_schedule_id: null });
    a.log.length = 0;
    const [second] = await delivery.scheduleWorkouts(1, [item], deps(a));
    expect(a.log).toEqual(["schedule:1:101:2026-12-12", "send:1:101"]);
    expect(second.status).toBe("sent_to_device");
  });

  it("a failed device send leaves the workout scheduled with an honest error", async () => {
    const a = fakeAdapter();
    a.failNext.send = new GarminConnectError("no_device", "No Garmin watch is registered to this Garmin Connect account.");
    const [r] = await delivery.scheduleWorkouts(1, [{ date: "2026-12-12", name: "Easy 30", workout: easy }], deps(a));
    expect(r).toMatchObject({ status: "scheduled", sent_to_device: false, error_code: "no_device" });
    expect(r.error).toMatch(/sending it to the watch failed/);
    expect(store.getScheduledWorkout(1, "2026-12-12", "Easy 30")).toMatchObject({ delivery_state: "scheduled", sent_at: null, send_attempts: 1 });
  });

  it("stops at the first reconnect/rate-limit error and does not hammer Garmin for the rest", async () => {
    const a = fakeAdapter();
    a.failNext.create = new GarminConnectError("needs_reconnect", "Garmin Connect needs to be reconnected in Settings.");
    const out = await delivery.scheduleWorkouts(
      1,
      [
        { date: "2026-12-12", name: "A", workout: easy },
        { date: "2026-12-13", name: "B", workout: easy },
        { date: "2026-12-14", name: "C", workout: easy },
      ],
      deps(a),
    );
    expect(out.map((r) => r.status)).toEqual(["failed", "failed", "failed"]);
    expect(out[0].error_code).toBe("needs_reconnect");
    expect(out[1].error_code).toBe("needs_reconnect");
    expect(a.log).toEqual(["create:1:A"]);
    expect(out[0].note).toMatch(/Settings/);
  });

  it("stops starting new work after the deadline", async () => {
    const a = fakeAdapter();
    const out = await delivery.scheduleWorkouts(
      1,
      [{ date: "2026-12-12", name: "A", workout: easy }],
      { ...deps(a), deadlineMs: Date.now() - 1 },
    );
    expect(out[0].status).toBe("failed");
    expect(a.log).toEqual([]);
  });

  it("keeps two users' workouts apart, even under the same date and name", async () => {
    const a = fakeAdapter();
    await delivery.scheduleWorkouts(1, [{ date: "2026-12-12", name: "Easy 30", workout: easy }], deps(a));
    await delivery.scheduleWorkouts(2, [{ date: "2026-12-12", name: "Easy 30", workout: tempo }], deps(a));
    expect(store.getScheduledWorkouts(1, "2026-12-01", "2026-12-31")).toHaveLength(1);
    expect(store.getScheduledWorkouts(1, "2026-12-01", "2026-12-31")[0].workout).toEqual(easy);
    expect(store.getScheduledWorkouts(2, "2026-12-01", "2026-12-31")[0].workout).toEqual(tempo);
    // Garmin calls were made for the right user each time.
    expect(a.log.filter((l) => l.startsWith("create:2"))).toHaveLength(1);
  });
});

describe("removeScheduledWorkout", () => {
  it("unschedules, deletes from Garmin, then forgets the row", async () => {
    const a = fakeAdapter();
    await delivery.scheduleWorkouts(1, [{ date: "2026-12-12", name: "Easy 30", workout: easy }], deps(a));
    a.log.length = 0;
    const r = await delivery.removeScheduledWorkout(1, { date: "2026-12-12", name: "Easy 30" }, { adapter: a });
    expect(r).toMatchObject({ removed: true });
    expect(a.log).toEqual(["unschedule:1:102", "delete:1:101"]);
    expect(store.getScheduledWorkout(1, "2026-12-12", "Easy 30")).toBeNull();
  });

  it("keeps the row and says so when Garmin refuses", async () => {
    const a = fakeAdapter();
    await delivery.scheduleWorkouts(1, [{ date: "2026-12-12", name: "Easy 30", workout: easy }], deps(a));
    a.failNext.unschedule = new GarminConnectError("unreachable", "Garmin is not answering right now (removing the calendar entry).");
    const r = await delivery.removeScheduledWorkout(1, { date: "2026-12-12", name: "Easy 30" }, { adapter: a });
    expect(r).toMatchObject({ removed: false, reason: "garmin_failed" });
    expect(store.getScheduledWorkout(1, "2026-12-12", "Easy 30")?.last_error).toMatch(/Couldn't remove it from Garmin/);
  });

  it("cannot remove another user's workout", async () => {
    const a = fakeAdapter();
    await delivery.scheduleWorkouts(1, [{ date: "2026-12-12", name: "Easy 30", workout: easy }], deps(a));
    const id = store.getScheduledWorkout(1, "2026-12-12", "Easy 30")!.id;
    a.log.length = 0;
    const byId = await delivery.removeScheduledWorkout(2, { id }, { adapter: a });
    const byName = await delivery.removeScheduledWorkout(2, { date: "2026-12-12", name: "Easy 30" }, { adapter: a });
    expect(byId).toEqual({ removed: false, reason: "not_found" });
    expect(byName).toEqual({ removed: false, reason: "not_found" });
    expect(a.log).toEqual([]);
    expect(store.getScheduledWorkout(1, "2026-12-12", "Easy 30")).not.toBeNull();
  });
});

describe("daily top-up", () => {
  async function seedFar(a: Fake) {
    // Scheduled ten days ahead: on the calendar, not sent.
    await delivery.scheduleWorkouts(1, [{ date: "2026-12-20", name: "Long run", workout: easy }], deps(a));
    await delivery.scheduleWorkouts(1, [{ date: "2026-12-30", name: "Later", workout: easy }], deps(a));
  }

  it("sends the workouts that have just come within a week, and only those", async () => {
    const a = fakeAdapter();
    await seedFar(a);
    a.log.length = 0;
    // Three days later the 20th is within seven days; the 30th is not.
    const later = new Date("2026-12-13T15:00:00Z");
    const r = await delivery.topUpDeviceSends(1, deps(a, later));
    expect(r).toMatchObject({ attempted: 1, sent: 1, failed: 0 });
    expect(a.log).toEqual(["send:1:101"]);
    expect(store.getScheduledWorkout(1, "2026-12-20", "Long run")).toMatchObject({ delivery_state: "sent" });
    expect(store.getScheduledWorkout(1, "2026-12-30", "Later")?.sent_at).toBeNull();
    // Running it again does nothing more.
    a.log.length = 0;
    await delivery.topUpDeviceSends(1, deps(a, later));
    expect(a.log).toEqual([]);
  });

  it("records a failure, does not retry it for a few hours, then retries", async () => {
    const a = fakeAdapter();
    await seedFar(a);
    const day = new Date("2026-12-14T15:00:00Z");
    a.failNext.send = new GarminConnectError("unreachable", "Garmin is not answering right now.");
    const first = await delivery.topUpDeviceSends(1, deps(a, day));
    expect(first).toMatchObject({ attempted: 1, sent: 0, failed: 1 });
    expect(store.getScheduledWorkout(1, "2026-12-20", "Long run")?.last_error).toMatch(/sending it to the watch failed/);

    a.log.length = 0;
    const soon = await delivery.topUpDeviceSends(1, deps(a, new Date(day.getTime() + 3600_000)));
    expect(soon).toMatchObject({ attempted: 0, skipped_recent: 1 });
    expect(a.log).toEqual([]);

    const later = await delivery.topUpDeviceSends(1, deps(a, new Date(day.getTime() + 4 * 3600_000)));
    expect(later).toMatchObject({ attempted: 1, sent: 1 });
    expect(store.getScheduledWorkout(1, "2026-12-20", "Long run")).toMatchObject({ delivery_state: "sent", last_error: null });
  });

  it("does nothing for a user who is not connected, and never throws", async () => {
    const a = fakeAdapter();
    await seedFar(a);
    a.state = () => "needs_reconnect";
    a.log.length = 0;
    const r = await delivery.topUpDeviceSends(1, deps(a, new Date("2026-12-14T15:00:00Z")));
    expect(r.attempted).toBe(0);
    expect(a.log).toEqual([]);
  });

  it("stops on a reconnect error rather than failing every remaining workout", async () => {
    const a = fakeAdapter();
    await delivery.scheduleWorkouts(
      1,
      [
        { date: "2026-12-20", name: "A", workout: easy },
        { date: "2026-12-21", name: "B", workout: easy },
      ],
      deps(a),
    );
    a.failNext.send = new GarminConnectError("needs_reconnect", "Garmin Connect needs to be reconnected in Settings.");
    const r = await delivery.topUpDeviceSends(1, deps(a, new Date("2026-12-15T15:00:00Z")));
    expect(r).toMatchObject({ attempted: 1, failed: 1, error: "needs_reconnect" });
  });

  it("never touches another user's workouts", async () => {
    const a = fakeAdapter();
    await delivery.scheduleWorkouts(2, [{ date: "2026-12-20", name: "Theirs", workout: easy }], deps(a));
    a.log.length = 0;
    const r = await delivery.topUpDeviceSends(1, deps(a, new Date("2026-12-15T15:00:00Z")));
    expect(r.attempted).toBe(0);
    expect(a.log).toEqual([]);
  });
});
