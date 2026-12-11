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
    db.prepare("INSERT OR IGNORE INTO users (id) VALUES (1), (2), (3), (5)").run();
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

    // User 5: a full fortnight of every row's series, for the range.
    const sleep = db.prepare("INSERT INTO sleep (user_id, sleep_id, date, in_bed_ms, nap) VALUES (5, ?, ?, ?, 0)");
    const cycle = db.prepare("INSERT INTO cycles (user_id, date, strain) VALUES (5, ?, ?)");
    for (let i = 0; i < 14; i++) {
      const date = new Date(Date.parse(`${TODAY}T00:00:00Z`) - i * 86_400_000).toISOString().slice(0, 10);
      rec.run(5, date, 60 + i, 50 + i, 55);
      sleep.run(`s5-${date}`, date, (7 + i * 0.2) * 3_600_000);
      cycle.run(date, 10 + i * 0.5);
      steps.run(5, date, i === 0 ? 1200 : 8000 + i * 100);
    }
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

  it("builds the range from the user's own rows: recovery first, then each row's 30 days", () => {
    const d = loader.loadTodayPage(5, "UTC", "km", NOON);
    const byId = new Map(d.landform.series.map((s) => [s.id, s]));
    expect(d.landform.series.map((s) => s.id)).toEqual(["recovery", "sleep", "strain", "hrv", "rhr", "steps"]);
    expect(byId.get("recovery")?.samples).toEqual(d.landform.samples);
    expect(byId.get("recovery")?.averageLabel).toBe("Average 67");
    // Sleep is time in bed, as its row shows it.
    expect(byId.get("sleep")?.samples.at(-1)).toEqual({ day: 29, value: 7 });
    expect(byId.get("sleep")?.averageLabel).toBe("Average 8.3 h");
    // Strain stops at the last finished day, like the Strain row.
    expect(byId.get("strain")?.samples.at(-1)).toEqual({ day: 28, value: 10.5 });
    expect(byId.get("strain")?.endLabel).toBe("Tuesday");
    // HRV and resting heart rate carry the averages their rows state.
    expect(byId.get("hrv")?.average).toBe(d.facts.hrvAverage);
    expect(byId.get("rhr")?.averageLabel).toBe("Average 55 bpm");
    // Steps so far today are in progress: on the ridge, out of the average.
    expect(byId.get("steps")?.partialLast).toBe(true);
    expect(byId.get("steps")?.samples.at(-1)).toEqual({ day: 29, value: 1200 });
    expect(byId.get("steps")?.averageLabel).toBe("Average 8,700");
  });

  it("leaves a series out of the range when the user has no readings for it", () => {
    // User 1 has recovery, HRV, resting heart rate and steps, but no sleep or strain rows.
    expect(loader.loadTodayPage(1, "UTC", "km", NOON).landform.series.map((s) => s.id)).toEqual([
      "recovery",
      "hrv",
      "rhr",
      "steps",
    ]);
    expect(loader.loadTodayPage(99, "UTC", "km", NOON).landform.series).toEqual([]);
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
  });

  it("a Garmin user sees Coach's calculated score too, as recovery, with strain on the range", () => {
    const db = new Database(dbFile);
    try {
      db.prepare("INSERT OR IGNORE INTO users (id) VALUES (6)").run();
      db.prepare(
        "INSERT INTO user_settings (user_id, primary_device, updated_at) VALUES (6, 'garmin', datetime('now'))",
      ).run();
      const recovery = db.prepare(
        "INSERT INTO garmin_recovery (user_id, date, recovery_score, hrv, rhr) VALUES (6, ?, ?, ?, 55)",
      );
      const cycle = db.prepare("INSERT INTO garmin_cycles (user_id, date, strain, kilojoule) VALUES (6, ?, ?, 2000)");
      const sleep = db.prepare(
        "INSERT INTO garmin_sleep (user_id, sleep_id, date, in_bed_ms, light_ms, deep_ms, rem_ms, nap) VALUES (6, ?, ?, 27000000, 12000000, 6000000, 6000000, 0)",
      );
      for (let i = 0; i < 5; i += 1) {
        const date = new Date(Date.parse(`${TODAY}T00:00:00Z`) - i * 86_400_000).toISOString().slice(0, 10);
        recovery.run(date, 58 + i, 50 + i);
        cycle.run(date, 9 + i);
        sleep.run(`garmin:${date}`, date);
      }
    } finally {
      db.close();
    }
    const garmin = loader.loadTodayPage(6, "UTC", "km", NOON);
    expect(garmin.facts.score).toBe(58);
    expect(garmin.facts.scoreNote).toBe("Calculated by Coach from Garmin.");
    expect(garmin.facts.vitalsNote).toBe("Coach’s recovery score appears after a few days of Garmin data.");
    // The same three hills as a Whoop: recovery, then sleep and strain behind it.
    expect(garmin.landform.series.slice(0, 3).map((s) => [s.id, s.name])).toEqual([
      ["recovery", "Recovery"],
      ["sleep", "Sleep"],
      ["strain", "Strain"],
    ]);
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
