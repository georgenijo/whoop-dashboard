import path from "node:path";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import Database from "better-sqlite3";
import { afterAll, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";

vi.mock("server-only", () => ({}));

describe("sanitizeLimit", () => {
  // sanitizeLimit doesn't need the real DB — mock the connection module out
  // so this block stays cheap and self-contained.
  const DEFAULT = 50;
  const MAX = 500;

  let sanitizeLimit: (limit: unknown) => number;

  beforeAll(async () => {
    vi.doMock("./connection", () => ({
      dateRangeClause: () => ({ clause: "", params: [] }),
      hasTable: () => false,
      safeQuery: () => null,
    }));
    const mod = await import("./workouts");
    sanitizeLimit = mod.sanitizeLimit;
  });

  afterAll(() => {
    vi.doUnmock("./connection");
    vi.resetModules();
  });

  it("returns default for undefined", () => {
    expect(sanitizeLimit(undefined)).toBe(DEFAULT);
  });

  it("returns default for non-number input", () => {
    expect(sanitizeLimit("100")).toBe(DEFAULT);
    expect(sanitizeLimit(null)).toBe(DEFAULT);
    expect(sanitizeLimit({})).toBe(DEFAULT);
  });

  it("returns default for NaN", () => {
    expect(sanitizeLimit(NaN)).toBe(DEFAULT);
  });

  it("returns default for Infinity", () => {
    expect(sanitizeLimit(Infinity)).toBe(DEFAULT);
    expect(sanitizeLimit(-Infinity)).toBe(DEFAULT);
  });

  it("returns default for zero", () => {
    expect(sanitizeLimit(0)).toBe(DEFAULT);
  });

  it("returns default for negative numbers", () => {
    expect(sanitizeLimit(-1)).toBe(DEFAULT);
    expect(sanitizeLimit(-1000)).toBe(DEFAULT);
  });

  it("returns default for fractional values that floor to 0 (regression: 0.5 must NOT yield LIMIT 0)", () => {
    expect(sanitizeLimit(0.5)).toBe(DEFAULT);
    expect(sanitizeLimit(0.99)).toBe(DEFAULT);
  });

  it("floors positive fractional values to integers", () => {
    expect(sanitizeLimit(10.7)).toBe(10);
    expect(sanitizeLimit(1.1)).toBe(1);
  });

  it("returns the value when within range", () => {
    expect(sanitizeLimit(1)).toBe(1);
    expect(sanitizeLimit(50)).toBe(50);
    expect(sanitizeLimit(500)).toBe(500);
  });

  it("caps over-limit values at MAX_WORKOUTS_LIMIT (500)", () => {
    expect(sanitizeLimit(501)).toBe(MAX);
    expect(sanitizeLimit(1_000_000)).toBe(MAX);
    expect(sanitizeLimit(Number.MAX_SAFE_INTEGER)).toBe(MAX);
  });
});

// getWorkoutsRange exercises the real SQLite path via WHOOP_DB_PATH override.
// Mirrors users.test.ts: tmp dir, set env before importing the module, touch
// the file so better-sqlite3's fileMustExist check is satisfied, then open
// once via openWrite() to lazily create the workouts table.
const tmpRoot = mkdtempSync(path.join(tmpdir(), "workouts-db-"));
const dbFile = path.join(tmpRoot, "test.db");
process.env.WHOOP_DB_PATH = dbFile;
new Database(dbFile).close();

type WorkoutsModule = typeof import("./workouts");
type ConnectionModule = typeof import("./connection");
let workouts: WorkoutsModule;
let connection: ConnectionModule;

function insertWorkouts(
  rows: Array<{ id: string; date: string; sport?: string | null }>
): void {
  const db = new Database(dbFile);
  try {
    const stmt = db.prepare(
      "INSERT INTO workouts (user_id, id, date, sport) VALUES (?, ?, ?, ?)"
    );
    const tx = db.transaction(
      (items: Array<{ id: string; date: string; sport?: string | null }>) => {
        for (const r of items) stmt.run(1, r.id, r.date, r.sport ?? null);
      }
    );
    tx(rows);
  } finally {
    db.close();
  }
}

function insertWorkoutWithRaw(row: {
  id: string;
  date: string;
  start: string;
  end: string;
  sport?: string | null;
}): void {
  const db = new Database(dbFile);
  try {
    db.prepare(
      "INSERT INTO workouts (user_id, id, date, sport, raw) VALUES (?, ?, ?, ?, ?)"
    ).run(
      1,
      row.id,
      row.date,
      row.sport ?? null,
      JSON.stringify({ id: row.id, start: row.start, end: row.end }),
    );
  } finally {
    db.close();
  }
}

function clearWorkouts(): void {
  const db = new Database(dbFile);
  try {
    db.prepare("DELETE FROM workouts WHERE user_id = 1").run();
  } finally {
    db.close();
  }
}

describe("getWorkoutsRange", () => {
  beforeAll(async () => {
    // Force a fresh import so the real connection module is loaded (the
    // sanitizeLimit block above mocks it then unmocks; resetModules ensures
    // we start from a clean cache).
    vi.resetModules();
    connection = await import("./connection");
    workouts = await import("./workouts");
    // Trigger schema bootstrap (lazy CREATE TABLE workouts).
    const db = connection.openWrite();
    db?.close();
  });

  beforeEach(() => {
    clearWorkouts();
  });

  afterAll(() => {
    rmSync(tmpRoot, { recursive: true, force: true });
  });

  it("returns empty result for a range with no workouts", () => {
    const result = workouts.getWorkoutsRange(1, "2026-01-01", "2026-01-31");
    expect(result).toEqual({ rows: [], truncated: false, total_count: 0 });
  });

  it("returns all rows un-truncated when count <= MAX_WORKOUTS_LIMIT", () => {
    const rows = Array.from({ length: 50 }, (_, i) => ({
      id: `w-${i}`,
      // Spread across Jan-Feb 2026 so date ordering is meaningful.
      date: `2026-01-${String((i % 28) + 1).padStart(2, "0")}`,
      sport: "running",
    }));
    insertWorkouts(rows);

    const result = workouts.getWorkoutsRange(1, "2026-01-01", "2026-02-28");
    expect(result.rows.length).toBe(50);
    expect(result.truncated).toBe(false);
    expect(result.total_count).toBe(50);
  });

  it("truncates to 500 most-recent rows when the range holds 510, with total_count=510", () => {
    // 510 rows across 510 distinct dates so DESC ordering picks an
    // unambiguous "most recent 500".
    const rows = Array.from({ length: 510 }, (_, i) => {
      const d = new Date(Date.UTC(2024, 0, 1));
      d.setUTCDate(d.getUTCDate() + i);
      return {
        id: `w-${i}`,
        date: d.toISOString().slice(0, 10),
        sport: "running",
      };
    });
    insertWorkouts(rows);

    const result = workouts.getWorkoutsRange(1, "2024-01-01", "2026-12-31");
    expect(result.rows.length).toBe(500);
    expect(result.truncated).toBe(true);
    expect(result.total_count).toBe(510);
    // The 500 most recent must be w-509 down to w-10; the oldest 10
    // (w-0..w-9) are dropped. Locks both DESC ordering and the slice.
    expect(result.rows[0].id).toBe("w-509");
    expect(result.rows[result.rows.length - 1].id).toBe("w-10");
    expect(result.rows.map((r) => r.id)).not.toContain("w-0");

    const chartRows = workouts.getWorkoutRowsRange(1, "2024-01-01", "2026-12-31");
    expect(chartRows).toHaveLength(510);
    expect(chartRows[0].id).toBe("w-509");
    expect(chartRows[chartRows.length - 1].id).toBe("w-0");
  });

  it("returns rows in DESC date order (most recent first)", () => {
    insertWorkouts([
      { id: "w-old", date: "2026-01-01" },
      { id: "w-mid", date: "2026-01-15" },
      { id: "w-new", date: "2026-01-31" },
    ]);

    const result = workouts.getWorkoutsRange(1, "2026-01-01", "2026-01-31");
    expect(result.rows.map((r) => r.id)).toEqual(["w-new", "w-mid", "w-old"]);
  });

  // Regression for issue #347: query_workouts must surface workout start/end
  // timestamps. WORKOUT_COLUMNS pulls them from raw via json_extract; the
  // coach-tool boundary then layers start_local/end_local on top.
  it("surfaces start_utc and end_utc from raw JSON", () => {
    insertWorkoutWithRaw({
      id: "w-raw-1",
      date: "2026-05-13",
      start: "2026-05-14T01:30:00.000Z",
      end: "2026-05-14T02:15:00.000Z",
      sport: "running",
    });

    const result = workouts.getWorkoutsRange(1, "2026-05-13", "2026-05-13");
    expect(result.rows).toHaveLength(1);
    const row = result.rows[0];
    expect(row.start_utc).toBe("2026-05-14T01:30:00.000Z");
    expect(row.end_utc).toBe("2026-05-14T02:15:00.000Z");
  });

  it("returns null start_utc/end_utc when raw JSON is absent", () => {
    // Rows inserted without `raw` (legacy backfilled rows) must still
    // serialise — null timestamps are expected, not undefined or a throw.
    insertWorkouts([{ id: "w-no-raw", date: "2026-01-10", sport: "yoga" }]);

    const result = workouts.getWorkoutsRange(1, "2026-01-10", "2026-01-10");
    expect(result.rows).toHaveLength(1);
    expect(result.rows[0].start_utc).toBeNull();
    expect(result.rows[0].end_utc).toBeNull();
  });
  describe("Coach sport filter and period summaries", () => {
    function insertTimed(
      rows: Array<{ id: string; date: string; sport: string; duration_sec: number; distance_m: number | null; avg_hr?: number; strain?: number }>,
    ): void {
      const db = new Database(dbFile);
      try {
        const stmt = db.prepare(
          "INSERT INTO workouts (user_id, id, date, sport, duration_sec, distance_m, avg_hr, max_hr, strain, zone_2_ms, zone_4_ms, zone_5_ms) VALUES (1, ?, ?, ?, ?, ?, ?, ?, ?, 60000, 30000, NULL)",
        );
        for (const r of rows) {
          stmt.run(r.id, r.date, r.sport, r.duration_sec, r.distance_m, r.avg_hr ?? null, r.avg_hr ? r.avg_hr + 20 : null, r.strain ?? null);
        }
      } finally {
        db.close();
      }
    }

    beforeEach(() => {
      insertTimed([
        // Week of Mon 2026-11-02: two runs, a walk and a lift.
        { id: "r1", date: "2026-11-02", sport: "running", duration_sec: 1800, distance_m: 5000, avg_hr: 150, strain: 10 },
        { id: "r2", date: "2026-11-08", sport: "running", duration_sec: 3000, distance_m: 10000, avg_hr: 160, strain: 14 },
        { id: "w1", date: "2026-11-04", sport: "walking", duration_sec: 3600, distance_m: 5000 },
        { id: "l1", date: "2026-11-05", sport: "weightlifting", duration_sec: 2400, distance_m: null },
        // Next week (Sunday 2026-11-15 still belongs to the week of 11-09).
        { id: "r3", date: "2026-11-15", sport: "trail-running", duration_sec: 1500, distance_m: 5000, avg_hr: 155 },
        // December.
        { id: "r4", date: "2026-12-01", sport: "running", duration_sec: 600, distance_m: 500 },
      ]);
    });

    it("filters raw rows by partial, case-insensitive sport", () => {
      const runs = workouts.getWorkoutsRange(1, "2026-11-01", "2026-12-31", "Run");
      expect(runs.rows.map((r) => r.id).sort()).toEqual(["r1", "r2", "r3", "r4"]);
      expect(runs.total_count).toBe(4);
      expect(workouts.getWorkoutsRange(1, "2026-11-01", "2026-12-31", "trail running").rows.map((r) => r.id)).toEqual(["r3"]);
      expect(workouts.getWorkoutsRange(1, "2026-11-01", "2026-12-31", "lifting").rows.map((r) => r.id)).toEqual(["l1"]);
      expect(workouts.getWorkoutsRange(1, "2026-11-01", "2026-12-31", "%").rows).toEqual([]);
      expect(workouts.getWorkoutsRange(1, "2026-11-01", "2026-12-31", null).rows).toHaveLength(6);
      expect(workouts.getWorkoutsRange(1, "2026-11-01", "2026-12-31", "  ").rows).toHaveLength(6);
    });

    it("lists the sports in a range, most frequent first", () => {
      expect(workouts.getWorkoutSportsInRange(1, "2026-11-01", "2026-12-31")[0]).toBe("running");
      expect(workouts.getWorkoutSportsInRange(1, "2026-11-01", "2026-12-31")).toHaveLength(4);
    });

    it("groups by Monday-start week and sport, oldest first, with pace inputs", () => {
      const result = workouts.getWorkoutPeriodSummaries(1, "2026-11-01", "2026-11-30", "week", "running");
      expect(result.truncated).toBe(false);
      expect(result.total_workouts).toBe(3);
      expect(result.periods.map((p) => [p.period, p.sport, p.workouts])).toEqual([
        ["2026-11-02", "running", 2],
        ["2026-11-09", "trail-running", 1],
      ]);
      const first = result.periods[0];
      expect(first.duration_sec).toBe(4800);
      expect(first.distance_m).toBe(15000);
      expect(first.paced_duration_sec).toBe(4800);
      expect(first.paced_distance_m).toBe(15000);
      // r2: 3000 s over 10 km = 300 s/km beats r1's 360 s/km.
      expect(first.best_pace_s_per_km).toBe(300);
      expect(first.avg_hr).toBe(155);
      expect(first.max_hr).toBe(180);
      expect(first.avg_strain).toBe(12);
      expect(first.zone_2_ms).toBe(120000);
      expect(first.zone_4_5_ms).toBe(60000);
    });

    it("groups by month across sports and leaves pace inputs null without distance", () => {
      const result = workouts.getWorkoutPeriodSummaries(1, "2026-11-01", "2026-12-31", "month");
      expect(result.total_workouts).toBe(6);
      const nov = result.periods.filter((p) => p.period === "2026-11");
      expect(nov.map((p) => [p.sport, p.workouts])).toEqual([
        ["running", 2],
        ["trail-running", 1],
        ["walking", 1],
        ["weightlifting", 1],
      ]);
      const lift = nov.find((p) => p.sport === "weightlifting")!;
      expect(lift.paced_distance_m).toBeNull();
      expect(lift.best_pace_s_per_km).toBeNull();
      // A 500 m jog is too short to count as a best pace.
      const dec = result.periods.find((p) => p.period === "2026-12")!;
      expect(dec.best_pace_s_per_km).toBeNull();
      expect(dec.paced_distance_m).toBe(500);
      expect(result.periods.at(-1)!.period).toBe("2026-12");
    });

    it("reports unknown zone minutes as null, not zero", () => {
      const db = new Database(dbFile);
      try {
        db.prepare(
          "INSERT INTO workouts (user_id, id, date, sport, duration_sec, distance_m) VALUES (1, 'garmin:1', '2026-10-05', 'hiking', 3600, 8000)",
        ).run();
      } finally {
        db.close();
      }
      const [october] = workouts.getWorkoutPeriodSummaries(1, "2026-10-01", "2026-10-31", "month").periods;
      expect(october.zone_2_ms).toBeNull();
      expect(october.zone_4_5_ms).toBeNull();
    });

    it("keeps only the most recent groups past the cap and counts every workout", () => {
      clearWorkouts();
      const rows = Array.from({ length: workouts.MAX_WORKOUT_PERIODS + 5 }, (_, i) => {
        const d = new Date(Date.UTC(2020, 0, 6 + i * 7));
        return { id: `x${i}`, date: d.toISOString().slice(0, 10), sport: "running", duration_sec: 1800, distance_m: 5000 };
      });
      insertTimed(rows);
      const result = workouts.getWorkoutPeriodSummaries(1, "2020-01-01", "2026-12-31", "week");
      expect(result.truncated).toBe(true);
      expect(result.periods).toHaveLength(workouts.MAX_WORKOUT_PERIODS);
      expect(result.total_workouts).toBe(workouts.MAX_WORKOUT_PERIODS + 5);
      expect(result.periods.at(-1)!.period).toBe(rows.at(-1)!.date);
      expect(result.periods[0].period).toBe(rows[5].date);
    });
  });
});
