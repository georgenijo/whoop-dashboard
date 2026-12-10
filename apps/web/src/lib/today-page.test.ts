import path from "node:path";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import Database from "better-sqlite3";
import { afterAll, beforeAll, describe, expect, it, vi } from "vitest";

vi.mock("server-only", () => ({}));

// Real SQLite through the real tenant-scoped readers: two users share every
// table and the same dates; the Today loader must only see its own user's rows.
const tmpRoot = mkdtempSync(path.join(tmpdir(), "today-page-db-"));
const dbFile = path.join(tmpRoot, "test.db");
process.env.WHOOP_DB_PATH = dbFile;
new Database(dbFile).close();

type LoaderModule = typeof import("./today-page");
let loader: LoaderModule;

const TODAY = "2026-12-09";
const NOON = new Date("2026-12-09T12:00:00.000Z");

function seed(): void {
  const db = new Database(dbFile);
  try {
    db.prepare("INSERT OR IGNORE INTO users (id) VALUES (1), (2), (3)").run();
    const rec = db.prepare("INSERT INTO recovery (user_id, date, recovery_score, hrv, rhr) VALUES (?, ?, ?, ?, ?)");
    const wk = db.prepare(
      "INSERT INTO workouts (id, user_id, date, sport, duration_sec, strain, raw) VALUES (?, ?, ?, ?, ?, ?, ?)",
    );
    const steps = db.prepare("INSERT INTO daily_steps (user_id, date, steps, source) VALUES (?, ?, ?, 'apple_health')");

    // User 1: today's reading and the day before it, a workout today, steps today.
    rec.run(1, "2026-12-08", 40, 50, 60);
    rec.run(1, TODAY, 72, 58, 55);
    wk.run("u1-today", 1, TODAY, "Running", 1800, 10, JSON.stringify({ start: "2026-12-09T07:00:00.000Z" }));
    wk.run("u1-old", 1, "2026-12-08", "Rowing", 3000, 9, JSON.stringify({ start: "2026-12-08T18:00:00.000Z" }));
    steps.run(1, TODAY, 5200);

    // User 2: the same dates, different numbers.
    rec.run(2, TODAY, 20, 25, 65);
    wk.run("u2-today", 2, TODAY, "Swimming", 3600, 15, JSON.stringify({ start: "2026-12-09T13:00:00.000Z" }));
    steps.run(2, TODAY, 99_999);

    // User 3: yesterday's reading only: today's has not arrived.
    rec.run(3, "2026-12-08", 55, 44, 61);
  } finally {
    db.close();
  }
}

describe("loadTodayPage (real DB)", () => {
  beforeAll(async () => {
    const connection = await import("./db/connection");
    connection.openWrite()?.close();
    seed();
    loader = await import("./today-page");
  });

  afterAll(() => {
    rmSync(tmpRoot, { recursive: true, force: true });
  });

  it("reads the user's own day: score, vitals with their change since yesterday, steps, workouts", () => {
    const d = loader.loadTodayPage(1, "UTC", "km", NOON);
    expect(d.today).toBe(TODAY);
    expect(d.facts).toMatchObject({
      score: 72,
      scoreDate: TODAY,
      isFallback: false,
      hrv: 58,
      hrvChange: 8,
      rhr: 55,
      rhrChange: -5,
      stepsToday: 5200,
    });
    expect(d.workouts.map((w) => w.id)).toEqual(["u1-today"]);
    expect(d.context).toEqual({ distanceUnit: "km", tz: "UTC" });
  });

  it("puts each reading on its calendar day in the landform, today last", () => {
    const d = loader.loadTodayPage(1, "UTC", "km", NOON);
    expect(d.landform.samples).toEqual([
      { day: 28, value: 40 },
      { day: 29, value: 72 },
    ]);
    expect(d.landform.readings.readings.map((r) => r.figure)).toEqual(["40", "72"]);
  });

  it("is honest when today's reading has not arrived: the latest one, marked as a fallback", () => {
    const d = loader.loadTodayPage(3, "UTC", "km", NOON);
    expect(d.facts.score).toBe(55);
    expect(d.facts.scoreDate).toBe("2026-12-08");
    expect(d.facts.isFallback).toBe(true);
    expect(d.workouts).toEqual([]);
    expect(d.facts.stepsToday).toBeNull();
  });

  it("has no reading and no invented figures for a user with no data", () => {
    const d = loader.loadTodayPage(99, "UTC", "km", NOON);
    expect(d.facts.score).toBeNull();
    expect(d.facts.isFallback).toBe(false);
    expect(d.facts.hrv).toBeNull();
    expect(d.facts.sleepHours).toBeNull();
    expect(d.landform.samples).toEqual([]);
    expect(d.workouts).toEqual([]);
  });

  it("another user's data never shows", () => {
    const one = loader.loadTodayPage(1, "UTC", "km", NOON);
    const two = loader.loadTodayPage(2, "UTC", "km", NOON);
    expect(one.workouts.map((w) => w.id)).toEqual(["u1-today"]);
    expect(one.facts.stepsToday).toBe(5200);
    expect(two.workouts.map((w) => w.id)).toEqual(["u2-today"]);
    expect(two.facts.score).toBe(20);
    expect(two.facts.stepsToday).toBe(99_999);
    expect(two.landform.samples).toEqual([{ day: 29, value: 20 }]);
  });

  it("an Apple Watch user sees Coach's calculated score with its note; a Whoop score has none", () => {
    vi.stubEnv("MULTI_DEVICE", "1");
    try {
      const db = new Database(dbFile);
      try {
        db.prepare("INSERT OR IGNORE INTO users (id) VALUES (4)").run();
        db.prepare(
          "INSERT INTO user_settings (user_id, primary_device, updated_at) VALUES (4, 'apple_health', datetime('now'))",
        ).run();
        db.prepare("INSERT INTO apple_recovery (user_id, date, recovery_score, hrv, rhr) VALUES (4, ?, 62, 48, 55)").run(TODAY);
      } finally {
        db.close();
      }
      const apple = loader.loadTodayPage(4, "UTC", "km", NOON).facts;
      expect(apple.score).toBe(62);
      expect(apple.scoreNote).toBe("Calculated by Coach from Apple Health.");
      expect(loader.loadTodayPage(1, "UTC", "km", NOON).facts.scoreNote).toBeUndefined();
    } finally {
      vi.unstubAllEnvs();
    }
  });

  it("the user's timezone decides what today is", () => {
    // 12:00 UTC on the 9th is already the 10th in Auckland: no reading, no workouts for that day.
    const d = loader.loadTodayPage(1, "Pacific/Auckland", "mi", NOON);
    expect(d.today).toBe("2026-12-10");
    expect(d.facts.isFallback).toBe(true);
    expect(d.workouts).toEqual([]);
    expect(d.distanceUnit).toBe("mi");
  });
});
