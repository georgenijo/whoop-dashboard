import path from "node:path";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import Database from "better-sqlite3";
import { afterAll, beforeAll, describe, expect, it, vi } from "vitest";

vi.mock("server-only", () => ({}));

// Tenant isolation and Whoop-id linking through the REAL user-scoped readers
// the /recovery/drivers page uses, on a throwaway synthetic DB. Two users
// share every date, with opposite sleep→recovery and strain→recovery
// relationships, and each sees only their own.
const tmpRoot = mkdtempSync(path.join(tmpdir(), "recovery-drivers-db-"));
const dbFile = path.join(tmpRoot, "test.db");
process.env.WHOOP_DB_PATH = dbFile;
new Database(dbFile).close();

type Db = typeof import("@/lib/db");
type Links = typeof import("@/lib/db/recovery-drivers");
type Lib = typeof import("./recoveryDriversView");
let db: Db;
let links: Links;
let lib: Lib;

const H = 3_600_000;
const TODAY = "2026-11-27";
const DAYS = 42;

function seed(userId: number, sign: 1 | -1, tag: string) {
  const d = new Database(dbFile);
  try {
    d.prepare("INSERT OR IGNORE INTO users (id) VALUES (?)").run(userId);
    const endMs = Date.parse(`${TODAY}T00:00:00Z`);
    // Oldest first, so cycle i+1 starts where cycle i ends.
    for (let k = DAYS - 1; k >= 0; k--) {
      const i = DAYS - 1 - k;
      const date = new Date(endMs - k * 86_400_000).toISOString().slice(0, 10);
      const onset = new Date(endMs - k * 86_400_000 - 1 * H); // 23:00 UTC the evening before
      const next = new Date(onset.getTime() + 86_400_000);
      const sleepH = 5.5 + (i % 7) * 0.5;
      const strainPrev = 4 + ((i + 6) % 9) * 1.5; // strain of the PREVIOUS cycle (i-1)
      const recovery = Math.round(55 + sign * ((sleepH - 7) * 12 - (strainPrev - 10) * 2));
      const cycleId = userId * 10_000 + i;
      const sleepId = `s-${userId}-${date}`;
      d.prepare(
        "INSERT INTO recovery (user_id, date, recovery_score, hrv, rhr, spo2, skin_temp, raw) VALUES (?, ?, ?, 50, 50, NULL, 33.5, ?)",
      ).run(userId, date, recovery, JSON.stringify({ cycle_id: cycleId, sleep_id: sleepId }));
      d.prepare(
        "INSERT INTO sleep (user_id, sleep_id, date, in_bed_ms, light_ms, deep_ms, rem_ms, performance, respiratory_rate, nap) VALUES (?, ?, ?, ?, ?, 0, 0, 90, 15, 0)",
      ).run(userId, sleepId, date, sleepH * H, sleepH * H);
      // A longer decoy session the recovery does NOT reference.
      d.prepare(
        "INSERT INTO sleep (user_id, sleep_id, date, in_bed_ms, light_ms, deep_ms, rem_ms, performance, respiratory_rate, nap) VALUES (?, ?, ?, ?, ?, 0, 0, 90, 15, 0)",
      ).run(userId, `decoy-${userId}-${date}`, date, 12 * H, 12 * H);
      // Cycle i holds wake day i's activity; its strain drives recovery i+1.
      const strainThis = 4 + ((i + 7) % 9) * 1.5;
      d.prepare("INSERT INTO cycles (user_id, date, strain, raw) VALUES (?, ?, ?, ?)").run(
        userId,
        onset.toISOString().slice(0, 10),
        strainThis,
        JSON.stringify({ id: cycleId, start: onset.toISOString(), end: next.toISOString() }),
      );
      d.prepare("INSERT INTO journal (user_id, date, tags, mood) VALUES (?, ?, ?, ?)").run(
        userId,
        date,
        i % 2 ? JSON.stringify([tag]) : "other",
        i % 2 ? "good" : "tired",
      );
    }
  } finally {
    d.close();
  }
}

/**
 * Alternating 00:30 / 22:30 bedtimes, so every second pair of cycles shares a
 * local start date. Cycles go through the production upsert's
 * `INSERT OR REPLACE` on (user_id, date), which keeps only the later one;
 * whoop_cycle_steps (keyed by cycle id) keeps every boundary. Recovery
 * depends only on the previous cycle's steps.
 */
function seedOverwrite(userId: number) {
  const d = new Database(dbFile);
  try {
    d.prepare("INSERT OR IGNORE INTO users (id) VALUES (?)").run(userId);
    const endMs = Date.parse(`${TODAY}T00:00:00Z`);
    const onsets: Date[] = [];
    for (let k = DAYS; k >= 0; k--) {
      const wakeMs = endMs - k * 86_400_000;
      // Even wake days: onset 00:30 the same date; odd: 22:30 the evening before.
      const even = (DAYS - k) % 2 === 0;
      onsets.push(new Date(even ? wakeMs + 0.5 * H : wakeMs - 1.5 * H));
    }
    const stepsOf = (i: number) => 3000 + ((i * 7) % 11) * 1000;
    for (let i = 0; i < DAYS; i++) {
      const date = new Date(endMs - (DAYS - 1 - i) * 86_400_000).toISOString().slice(0, 10);
      const cycleId = userId * 10_000 + i;
      const start = onsets[i];
      const end = onsets[i + 1];
      const recovery = i === 0 ? 60 : Math.round(30 + stepsOf(i - 1) / 250);
      d.prepare(
        "INSERT INTO recovery (user_id, date, recovery_score, hrv, rhr, spo2, skin_temp, raw) VALUES (?, ?, ?, 50, 50, NULL, 33.5, ?)",
      ).run(userId, date, recovery, JSON.stringify({ cycle_id: cycleId, sleep_id: `o-${userId}-${date}` }));
      d.prepare(
        "INSERT OR REPLACE INTO cycles (user_id, date, strain, raw) VALUES (?, ?, 10, ?)",
      ).run(userId, start.toISOString().slice(0, 10), JSON.stringify({ id: cycleId, start: start.toISOString(), end: end.toISOString() }));
      d.prepare(
        "INSERT INTO whoop_cycle_steps (user_id, cycle_id, date, cycle_start, cycle_end, score_state, step_count) VALUES (?, ?, ?, ?, ?, 'SCORED', ?)",
      ).run(userId, cycleId, date, start.toISOString(), end.toISOString(), stepsOf(i));
      d.prepare("INSERT INTO workouts (id, user_id, date, raw) VALUES (?, ?, ?, ?)").run(
        `w-${userId}-${i}`,
        userId,
        date,
        JSON.stringify({ start: new Date(start.getTime() + 9 * H).toISOString() }),
      );
    }
  } finally {
    d.close();
  }
}

function viewFor(userId: number) {
  const start = lib.driversReadStart(TODAY, 30);
  return lib.computeRecoveryDriversView(
    {
      recovery: links.getRecoveryLinksRange(userId, start, TODAY),
      sleep: links.getSleepSessionsRange(userId, start, TODAY),
      cycles: links.getCycleBoundsRange(userId, start, TODAY),
      workouts: db.getWorkoutRowsRange(userId, start, TODAY),
      steps: db.getStepsRange(userId, start, TODAY),
      journal: db.getJournalRange(userId, start, TODAY),
    },
    TODAY,
    30,
  );
}

describe("recovery drivers readers + tenant isolation", () => {
  beforeAll(async () => {
    // journal is externally created (the app never creates it); make an
    // already-tenant-scoped one before openWrite() runs its migrations.
    const raw = new Database(dbFile);
    raw.exec("CREATE TABLE journal (user_id INTEGER, date TEXT, title TEXT, content TEXT, mood TEXT, tags TEXT)");
    raw.close();
    const connection = await import("@/lib/db/connection");
    connection.openWrite()?.close();
    db = await import("@/lib/db");
    links = await import("@/lib/db/recovery-drivers");
    lib = await import("./recoveryDriversView");
    seed(1, 1, "user-one-tag");
    seed(2, -1, "user-two-tag");
    seedOverwrite(4);
  });

  afterAll(() => rmSync(tmpRoot, { recursive: true, force: true }));

  it("the readers expose Whoop ids from raw JSON, scoped to the caller", () => {
    const rec = links.getRecoveryLinksRange(1, "2026-11-27", "2026-11-27");
    expect(rec).toHaveLength(1);
    expect(rec[0].cycle_id).toBe(10_000 + DAYS - 1);
    expect(rec[0].sleep_id).toBe("s-1-2026-11-27");
    const cyc = links.getCycleBoundsRange(2, "2026-11-26", "2026-11-26");
    expect(cyc).toHaveLength(1);
    expect(cyc[0].cycle_id).toBe(20_000 + DAYS - 1);
    expect(cyc[0].start_utc).toBe("2026-11-26T23:00:00.000Z");
    const sleep = links.getSleepSessionsRange(1, "2026-11-27", "2026-11-27");
    expect(sleep.map((s) => s.sleep_id).sort()).toEqual(["decoy-1-2026-11-27", "s-1-2026-11-27"]);
  });

  it("each user's drivers reflect only their own rows, paired by Whoop id", () => {
    const a = viewFor(1);
    const b = viewFor(2);
    expect(a.recoveryDays).toBe(30);
    expect(b.recoveryDays).toBe(30);
    const get = (r: ReturnType<typeof viewFor>, k: string) => {
      const f = r.factors.find((x) => x.key === k)!;
      if (f.status !== "ready") throw new Error(`${k}: ${f.status}`);
      return f;
    };
    // The decoy 12 h sessions never leak in: sleep spans stay within 5.5–8.5 h.
    expect(get(a, "sleep_duration").high.range).not.toContain("12.0");
    expect(get(a, "sleep_duration").effect).toBeGreaterThan(0);
    expect(get(b, "sleep_duration").effect).toBeLessThan(0);
    // Strain comes from the PRIOR cycle (all 30 recoveries have one).
    expect(get(a, "prior_strain").n).toBe(30);
    expect(get(a, "prior_strain").effect).toBeLessThan(0);
    expect(get(b, "prior_strain").effect).toBeGreaterThan(0);
    // JSON-array tags and word moods, per tenant.
    expect(a.factors.some((f) => f.key === "tag:user-one-tag")).toBe(true);
    expect(a.factors.some((f) => f.key === "tag:user-two-tag")).toBe(false);
    expect(b.factors.some((f) => f.key === "tag:user-two-tag")).toBe(true);
    expect(b.factors.some((f) => f.key === "tag:user-one-tag")).toBe(false);
    expect(a.factors.some((f) => f.key === "mood:good")).toBe(true);
  });

  it("joins prior cycles through whoop_cycle_steps when the date-keyed cycles table overwrote them", () => {
    const start = lib.driversReadStart(TODAY, 30);
    // The date-keyed table really did lose cycles.
    const stored = new Database(dbFile, { readonly: true })
      .prepare("SELECT COUNT(*) AS n FROM cycles WHERE user_id = 4 AND date >= ?")
      .get(start) as { n: number };
    expect(stored.n).toBeLessThan(25);
    const v = viewFor(4);
    expect(v.recoveryDays).toBe(30);
    expect(v.stepsSource).toBe("whoop");
    const get = (k: string) => v.factors.find((f) => f.key === k)!;
    // Every recovery still finds its prior cycle (boundaries from the steps table).
    expect(get("steps").n).toBe(30);
    expect(get("workout_day").n).toBe(30);
    const steps = get("steps");
    expect(steps.status === "ready" && steps.r).toBeGreaterThan(0.95);
    // Strain only exists for cycles the date-keyed table kept.
    expect(get("prior_strain").n).toBeLessThan(30);
  });

  it("an unknown user gets the not-enough-data state", () => {
    const c = viewFor(3);
    expect(c.enough).toBe(false);
    expect(c.recoveryDays).toBe(0);
    expect(c.journalDays).toBe(0);
  });
});
