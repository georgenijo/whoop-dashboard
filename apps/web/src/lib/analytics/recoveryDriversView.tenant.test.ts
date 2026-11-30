import path from "node:path";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import Database from "better-sqlite3";
import { afterAll, beforeAll, describe, expect, it, vi } from "vitest";

vi.mock("server-only", () => ({}));

// Tenant isolation through the REAL user-scoped readers the /recovery/drivers
// page uses, on a throwaway synthetic DB: two users share every date, with
// opposite sleep→recovery relationships, and each sees only their own.
const tmpRoot = mkdtempSync(path.join(tmpdir(), "recovery-drivers-db-"));
const dbFile = path.join(tmpRoot, "test.db");
process.env.WHOOP_DB_PATH = dbFile;
new Database(dbFile).close();

type Db = typeof import("@/lib/db");
type Lib = typeof import("./recoveryDriversView");
let db: Db;
let lib: Lib;

const H = 3_600_000;
const TODAY = "2026-11-27";
const DAYS = 40;

function seed(userId: number, sign: 1 | -1, tag: string) {
  const d = new Database(dbFile);
  try {
    d.prepare("INSERT OR IGNORE INTO users (id) VALUES (?)").run(userId);
    const endMs = Date.parse(`${TODAY}T00:00:00Z`);
    for (let i = 0; i < DAYS; i++) {
      const date = new Date(endMs - i * 86_400_000).toISOString().slice(0, 10);
      const sleepH = 5.5 + (i % 7) * 0.5;
      const recovery = Math.round(55 + sign * (sleepH - 7) * 12);
      d.prepare(
        "INSERT INTO recovery (user_id, date, recovery_score, hrv, rhr, spo2, skin_temp) VALUES (?, ?, ?, 50, 50, NULL, 33.5)",
      ).run(userId, date, recovery);
      d.prepare(
        "INSERT INTO sleep (user_id, sleep_id, date, in_bed_ms, light_ms, deep_ms, rem_ms, performance, respiratory_rate, nap) VALUES (?, ?, ?, ?, ?, 0, 0, 90, 15, 0)",
      ).run(userId, `s-${userId}-${date}`, date, sleepH * H, sleepH * H);
      d.prepare("INSERT INTO cycles (user_id, date, strain) VALUES (?, ?, 10)").run(userId, date);
      d.prepare("INSERT INTO journal (user_id, date, tags) VALUES (?, ?, ?)").run(
        userId,
        date,
        i % 2 ? tag : "other",
      );
    }
  } finally {
    d.close();
  }
}

function viewFor(userId: number) {
  const start = lib.driversReadStart(TODAY, 90);
  return lib.computeRecoveryDriversView(
    {
      recovery: db.getRecoveryRange(userId, start, TODAY),
      sleep: db.getSleepRange(userId, start, TODAY),
      cycles: db.getStrainRange(userId, start, TODAY),
      workouts: db.getWorkoutRowsRange(userId, start, TODAY),
      journal: db.getJournalRange(userId, start, TODAY),
    },
    TODAY,
    90,
  );
}

describe("recovery drivers tenant isolation", () => {
  beforeAll(async () => {
    // journal is externally created (the app never creates it); make an
    // already-tenant-scoped one before openWrite() runs its migrations.
    const raw = new Database(dbFile);
    raw.exec("CREATE TABLE journal (user_id INTEGER, date TEXT, title TEXT, content TEXT, mood TEXT, tags TEXT)");
    raw.close();
    const connection = await import("@/lib/db/connection");
    connection.openWrite()?.close();
    db = await import("@/lib/db");
    lib = await import("./recoveryDriversView");
    seed(1, 1, "user-one-tag");
    seed(2, -1, "user-two-tag");
  });

  afterAll(() => rmSync(tmpRoot, { recursive: true, force: true }));

  it("each user's drivers reflect only their own rows", () => {
    const a = viewFor(1);
    const b = viewFor(2);
    expect(a.recoveryDays).toBe(DAYS);
    expect(b.recoveryDays).toBe(DAYS);
    const sa = a.factors.find((f) => f.key === "sleep_duration")!;
    const sb = b.factors.find((f) => f.key === "sleep_duration")!;
    expect(sa.status === "ready" && sa.effect).toBeGreaterThan(0);
    expect(sb.status === "ready" && sb.effect).toBeLessThan(0);
    expect(a.factors.some((f) => f.key === "tag:user-one-tag")).toBe(true);
    expect(a.factors.some((f) => f.key === "tag:user-two-tag")).toBe(false);
    expect(b.factors.some((f) => f.key === "tag:user-two-tag")).toBe(true);
    expect(b.factors.some((f) => f.key === "tag:user-one-tag")).toBe(false);
  });

  it("an unknown user gets the not-enough-data state", () => {
    const c = viewFor(3);
    expect(c.enough).toBe(false);
    expect(c.recoveryDays).toBe(0);
    expect(c.journalDays).toBe(0);
  });
});
