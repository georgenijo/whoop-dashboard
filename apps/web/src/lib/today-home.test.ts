import path from "node:path";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import Database from "better-sqlite3";
import { afterAll, beforeAll, describe, expect, it, vi } from "vitest";

vi.mock("server-only", () => ({}));

// Real SQLite through the real tenant-scoped readers: two users share every
// table and the same dates; the Today loader must only see its own user's
// rows for exactly `today`.
const tmpRoot = mkdtempSync(path.join(tmpdir(), "today-home-db-"));
const dbFile = path.join(tmpRoot, "test.db");
process.env.WHOOP_DB_PATH = dbFile;
new Database(dbFile).close();

type LoaderModule = typeof import("./today-home");
let loader: LoaderModule;

const TODAY = "2026-12-06";
const YESTERDAY = "2026-12-05";

function seed(): void {
  const db = new Database(dbFile);
  try {
    db.prepare("INSERT OR IGNORE INTO users (id) VALUES (1), (2)").run();
    const rec = db.prepare("INSERT INTO recovery (user_id, date, recovery_score, hrv, rhr) VALUES (?, ?, ?, ?, ?)");
    const wk = db.prepare(
      "INSERT INTO workouts (id, user_id, date, sport, duration_sec, strain, raw) VALUES (?, ?, ?, ?, ?, ?, ?)",
    );
    const steps = db.prepare("INSERT INTO daily_steps (user_id, date, steps, source) VALUES (?, ?, ?, 'apple_health')");

    // User 1: a recovery and workout from yesterday, and one workout today.
    rec.run(1, YESTERDAY, 55, 50, 58);
    wk.run("u1-yesterday", 1, YESTERDAY, "Rowing", 3000, 9, JSON.stringify({ start: "2026-12-05T18:00:00.000Z" }));
    wk.run("u1-today", 1, TODAY, "Running", 1800, 10, JSON.stringify({ start: "2026-12-06T12:00:00.000Z" }));
    steps.run(1, YESTERDAY, 4000);
    steps.run(1, TODAY, 5200);

    // User 2: everything on the same dates, different values.
    rec.run(2, TODAY, 20, 25, 65);
    wk.run("u2-today", 2, TODAY, "Swimming", 3600, 15, JSON.stringify({ start: "2026-12-06T13:00:00.000Z" }));
    steps.run(2, TODAY, 99_999);
  } finally {
    db.close();
  }
}

describe("loadTodayHome (real DB)", () => {
  beforeAll(async () => {
    const connection = await import("./db/connection");
    connection.openWrite()?.close();
    seed();
    loader = await import("./today-home");
  });

  afterAll(() => {
    rmSync(tmpRoot, { recursive: true, force: true });
  });

  it("includes today's workout and steps for the user", () => {
    const d = loader.loadTodayHome(1, TODAY, "UTC");
    expect(d.today).toBe(TODAY);
    expect(d.day.workouts.map((w) => w.id)).toEqual(["u1-today"]);
    expect(d.steps).toEqual({ count: 5200, source: "apple_health" });
    expect(d.sources["u1-today"]).toEqual(["whoop"]);
  });

  it("never falls back to an older day for readings, workouts or steps", () => {
    // User 1's only recovery is yesterday's: today shows none.
    const d = loader.loadTodayHome(1, TODAY, "UTC");
    expect(d.day.recovery).toBeNull();
    expect(d.day.workouts.some((w) => w.id === "u1-yesterday")).toBe(false);

    // After the local date rolls over to the 7th, nothing from the 6th shows.
    const next = loader.loadTodayHome(1, "2026-12-07", "UTC");
    expect(next.day.workouts).toEqual([]);
    expect(next.day.recovery).toBeNull();
    expect(next.steps).toBeNull();
    expect(next.sources).toEqual({});
  });

  it("only yesterday's workout appears when yesterday is the date asked for", () => {
    const d = loader.loadTodayHome(1, YESTERDAY, "UTC");
    expect(d.day.workouts.map((w) => w.id)).toEqual(["u1-yesterday"]);
  });

  it("another user's data never shows", () => {
    const one = loader.loadTodayHome(1, TODAY, "UTC");
    const two = loader.loadTodayHome(2, TODAY, "UTC");
    expect(one.day.workouts.map((w) => w.id)).toEqual(["u1-today"]);
    expect(one.steps?.count).toBe(5200);
    expect(two.day.workouts.map((w) => w.id)).toEqual(["u2-today"]);
    expect(two.day.recovery?.score).toBe(20);
    expect(two.steps?.count).toBe(99_999);
    expect(Object.keys(one.sources)).toEqual(["u1-today"]);
  });
});
