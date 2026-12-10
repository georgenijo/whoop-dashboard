// @vitest-environment node
import { readdirSync, readFileSync, statSync, mkdtempSync, rmSync } from "node:fs";
import path from "node:path";
import { tmpdir } from "node:os";
import Database from "better-sqlite3";
import { afterAll, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";

vi.mock("server-only", () => ({}));

// Run the wrapper against an isolated DB so we can seed and assert isolation.
const tmpRoot = mkdtempSync(path.join(tmpdir(), "scoped-db-"));
const dbFile = path.join(tmpRoot, "test.db");
process.env.WHOOP_DB_PATH = dbFile;
new Database(dbFile).close();

type ScopedModule = typeof import("./scoped");
let scoped: ScopedModule;
let conn: typeof import("./connection");

beforeAll(async () => {
  conn = await import("./connection");
  scoped = await import("./scoped");
  // Bootstrap the schema + Phase D migration.
  conn.openWrite()?.close();
});

beforeEach(() => {
  const db = new Database(dbFile);
  try {
    db.prepare("DELETE FROM recovery").run();
    db.prepare("INSERT OR IGNORE INTO users (id) VALUES (2)").run();
  } finally {
    db.close();
  }
});

afterAll(() => {
  rmSync(tmpRoot, { recursive: true, force: true });
});

function seedRecovery(userId: number, date: string, score: number): void {
  const db = new Database(dbFile);
  try {
    db.prepare(
      "INSERT INTO recovery (user_id, date, recovery_score) VALUES (?, ?, ?)",
    ).run(userId, date, score);
  } finally {
    db.close();
  }
}

describe("forUser wrapper", () => {
  it("rejects an inlined LIMIT/OFFSET that is not an integer literal", () => {
    const sql = (n: unknown) =>
      `SELECT recovery_score FROM recovery WHERE user_id = ? ORDER BY date DESC LIMIT ${n}`;
    expect(() => scoped.forUser(1).all(sql(10))).not.toThrow();
    for (const bad of ["1.5", "NaN", "undefined", "-1", "1 UNION SELECT 1"]) {
      expect(() => scoped.forUser(1).all(sql(bad)), bad).toThrow(/integer literal/);
    }
    expect(() =>
      scoped.forUser(1).all("SELECT 1 FROM recovery WHERE user_id = ? LIMIT 5 OFFSET x"),
    ).toThrow(/integer literal/);
  });

  it("all(): binds userId as the trailing param", () => {
    seedRecovery(1, "2025-04-12", 70);
    seedRecovery(2, "2025-04-12", 55);
    const rows = scoped
      .forUser(1)
      .all<{ user_id: number; recovery_score: number }>(
        "SELECT user_id, recovery_score FROM recovery WHERE date = ? AND user_id = ?",
        "2025-04-12",
      );
    expect(rows).toHaveLength(1);
    expect(rows[0].user_id).toBe(1);
    expect(rows[0].recovery_score).toBe(70);
  });

  it("get(): binds userId as the trailing param", () => {
    seedRecovery(1, "2025-04-12", 70);
    seedRecovery(2, "2025-04-12", 55);
    const row = scoped
      .forUser(2)
      .get<{ user_id: number; recovery_score: number }>(
        "SELECT user_id, recovery_score FROM recovery WHERE date = ? AND user_id = ?",
        "2025-04-12",
      );
    expect(row).toBeDefined();
    expect(row!.user_id).toBe(2);
    expect(row!.recovery_score).toBe(55);
  });

  it("cross-user isolation: querying as user 2 never sees user 1 rows", () => {
    seedRecovery(1, "2025-04-12", 70);
    seedRecovery(2, "2025-04-13", 55);
    const u1 = scoped
      .forUser(1)
      .all<{ user_id: number }>(
        "SELECT user_id FROM recovery WHERE user_id = ?",
      );
    const u2 = scoped
      .forUser(2)
      .all<{ user_id: number }>(
        "SELECT user_id FROM recovery WHERE user_id = ?",
      );
    expect(u1.map((r) => r.user_id)).toEqual([1]);
    expect(u2.map((r) => r.user_id)).toEqual([2]);
  });

  it("dev-mode invariant: missing trailing user_id placeholder throws", () => {
    // NODE_ENV is typed as readonly by the recent @types/node, but the test
    // runner accepts the runtime assignment. Pre-existing tests in the
    // codebase use this same pattern. Cast through to suppress.
    const env = process.env as { NODE_ENV: string | undefined };
    const prev = env.NODE_ENV;
    env.NODE_ENV = "development";
    try {
      // Missing entirely.
      expect(() =>
        scoped.forUser(1).all<unknown>("SELECT date FROM recovery"),
      ).toThrow(/trailing positional '\?'/i);
      // Mispositioned — user_id placeholder isn't the last `?`.
      expect(() =>
        scoped.forUser(1).all<unknown>(
          "SELECT date FROM recovery WHERE user_id = ? AND date = ?",
          "2025-01-01",
        ),
      ).toThrow(/trailing positional '\?'/i);
    } finally {
      env.NODE_ENV = prev;
    }
  });

  it("rejects non-positive userId", () => {
    expect(() => scoped.forUser(0)).toThrow();
    expect(() => scoped.forUser(-1)).toThrow();
  });
});

// ---------------------------------------------------------------------------
// CI assertion — every domain SQL must route through the wrapper or one of
// the allowlisted write modules. A stray `FROM recovery` in a new file fails
// the test immediately, before it ships.
// ---------------------------------------------------------------------------

const DOMAIN_TABLES = [
  "insights",
  "ai_generation_state",
  "recovery",
  "cycles",
  "sleep",
  "workouts",
  "daily_summary",
  "daily_steps",
  "whoop_cycle_steps",
  "apple_recovery",
  "apple_cycles",
  "apple_sleep",
  "apple_daily_summary",
  "garmin_recovery",
  "garmin_cycles",
  "garmin_sleep",
  "garmin_daily_summary",
  "body_measurements",
  "garmin_activities",
  "garmin_activity_files",
  "garmin_activity_streams",
  "garmin_vo2max",
  "scheduled_workouts",
  "food_entries",
  "fuel_estimates",
  "fuel_profiles",
];

const STATEMENT_RE = new RegExp(
  String.raw`\b(?:FROM|JOIN|INTO|UPDATE|DELETE\s+FROM|REPLACE\s+INTO)\s+(` +
    DOMAIN_TABLES.join("|") +
    String.raw`)\b`,
  "gi",
);

// The wrapper API requires the caller to write SQL string literals (it
// binds params, doesn't generate SQL). The allowlist therefore covers both:
//   (1) the wrapper + write modules (scoped.ts, connection.ts, upsert.ts,
//       sync.ts) — these are the only files that may execute domain SQL
//       *directly* via db.prepare/db.exec, AND
//   (2) the per-domain read modules — these construct SQL strings as
//       template arguments to forUser(...).all/get(). They're safe by
//       construction (forUser binds user_id as the trailing param).
// The check still catches stray domain SQL anywhere else (page handlers,
// API routes, analytics modules, components, etc.).
const ALLOWLIST_RELATIVE = new Set<string>([
  "src/lib/db/scoped.ts",
  "src/lib/db/connection.ts",
  "src/lib/db/auth.ts",
  "src/lib/whoop/upsert.ts",
  "src/lib/whoop/cycle-steps.ts",
  "src/lib/sync.ts",
  // HealthKit ingest write helper (issue #425) — match-lookup reads route
  // through forUser(); insert/enrich writes go through openWrite() directly.
  "src/lib/healthkit/ingest.ts",
  "src/lib/healthkit/steps-ingest.ts",
  // HealthKit daily metrics (Apple Watch main device): writes bind user_id on
  // the write connection; reads of the apple_* tables go through forDaily().
  "src/lib/healthkit/daily-ingest.ts",
  // Garmin daily wellness (Garmin main device): writes bind user_id on the
  // write connection; reads of the garmin_* daily tables go through forDaily().
  "src/lib/garmin/daily-store.ts",
  // Coach-calculated Apple Health scores; reads workouts on the ingest write
  // handle, always bound to user_id.
  "src/lib/healthkit/apple-scores.ts",
  // Garmin Personal API activities: the write helper binds user_id on the
  // caller's write connection; the read module routes through forUser().
  "src/lib/garmin/store.ts",
  "src/lib/garmin/sync.ts",
  "src/lib/garmin/streams-store.ts",
  "src/lib/db/garmin.ts",
  // Scheduled Garmin workouts: reads go through forUser(); every write binds
  // user_id on the write connection.
  "src/lib/db/scheduled-workouts.ts",
  // Fuel: reads go through forUser() / forDaily(); every write binds user_id
  // on the write connection.
  "src/lib/db/fuel.ts",
  // Domain read modules — all SQL flows through forUser(...).
  "src/lib/db/recovery.ts",
  "src/lib/db/steps.ts",
  "src/lib/db/sleep.ts",
  "src/lib/db/strain.ts",
  "src/lib/db/workouts.ts",
  "src/lib/db/summary.ts",
  "src/lib/db/ai-generation.ts",
  "src/lib/db/prs.ts",
  "src/lib/db/body.ts",
  "src/lib/db/morning-brief.ts",
  "src/lib/db/recovery-drivers.ts",
  // Main-device resolution and the connected-devices read model: tenant-bound
  // probes of the daily tables, all inside forUser().read.
  "src/lib/db/daily-source.ts",
  "src/lib/db/connected-devices.ts",
]);

function walk(dir: string, acc: string[] = []): string[] {
  for (const entry of readdirSync(dir)) {
    const full = path.join(dir, entry);
    const stat = statSync(full);
    if (stat.isDirectory()) {
      if (entry === "node_modules" || entry === ".next" || entry === "dist") {
        continue;
      }
      walk(full, acc);
    } else if (entry.endsWith(".ts") || entry.endsWith(".tsx")) {
      acc.push(full);
    }
  }
  return acc;
}

describe("CI assertion — domain SELECT/JOIN/INTO/UPDATE/DELETE outside the wrapper", () => {
  it("every domain SQL statement lives in scoped.ts / connection.ts / upsert.ts / sync.ts", () => {
    const projectRoot = path.resolve(__dirname, "..", "..", "..");
    const srcRoot = path.join(projectRoot, "src");
    const offenders: { file: string; line: number; match: string }[] = [];
    for (const file of walk(srcRoot)) {
      // Skip test files — they routinely insert / clear domain tables as
      // fixtures, and they don't ship to production.
      if (file.endsWith(".test.ts") || file.endsWith(".test.tsx")) continue;
      const rel = path.relative(projectRoot, file);
      if (ALLOWLIST_RELATIVE.has(rel)) continue;
      const text = readFileSync(file, "utf8");
      STATEMENT_RE.lastIndex = 0;
      let match: RegExpExecArray | null;
      while ((match = STATEMENT_RE.exec(text)) !== null) {
        // Line number for a helpful error message.
        const line = text.slice(0, match.index).split("\n").length;
        offenders.push({ file: rel, line, match: match[0] });
      }
    }
    if (offenders.length > 0) {
      const lines = offenders.map(
        (o) => `  ${o.file}:${o.line}  →  ${o.match}`,
      );
      throw new Error(
        `Domain SQL found outside the wrapper allowlist:\n${lines.join("\n")}\n\n` +
          `If this is a legitimate write helper, add it to ALLOWLIST_RELATIVE in scoped.test.ts. ` +
          `Otherwise route the query through forUser(userId).all/get(...).`,
      );
    }
  });
});
