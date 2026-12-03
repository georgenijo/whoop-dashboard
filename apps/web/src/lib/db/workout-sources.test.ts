// @vitest-environment node
import { mkdtempSync, rmSync } from "node:fs";
import path from "node:path";
import { tmpdir } from "node:os";
import Database from "better-sqlite3";
import { afterAll, beforeAll, describe, expect, it, vi } from "vitest";

vi.mock("server-only", () => ({}));

const tmpRoot = mkdtempSync(path.join(tmpdir(), "workout-sources-"));
const dbFile = path.join(tmpRoot, "test.db");
process.env.WHOOP_DB_PATH = dbFile;

let workouts: typeof import("./workouts");
let garmin: typeof import("./garmin");

beforeAll(async () => {
  new Database(dbFile).close();
  const conn = await import("./connection");
  conn.openWrite()?.close();
  const db = new Database(dbFile);
  db.prepare("INSERT OR IGNORE INTO users (id, timezone) VALUES (1, 'UTC'), (2, 'UTC')").run();
  const w = db.prepare(
    "INSERT INTO workouts (user_id, id, date, sport, source, external_id) VALUES (?, ?, ?, 'Running', ?, ?)",
  );
  w.run(1, "whoop-linked", "2026-11-30", "whoop", null);
  w.run(1, "whoop-plain", "2026-11-29", "whoop", null);
  w.run(1, "whoop-hk", "2026-11-28", "whoop", "HK-EXT-1");
  w.run(1, "hk:solo", "2026-11-27", "healthkit", "HK-EXT-2");
  w.run(1, "garmin:111", "2026-11-26", "garmin", null);
  w.run(1, "outside-range", "2026-01-01", "whoop", null);
  w.run(2, "other-tenant", "2026-11-30", "healthkit", null);
  const g = db.prepare(
    `INSERT INTO garmin_activities (user_id, activity_id, start_utc, duration_sec, workout_id, synced_at)
     VALUES (?, ?, '2026-11-30T22:51:40.000Z', 100, ?, '2026-12-01T00:00:00Z')`,
  );
  g.run(1, "25251408343", "whoop-linked");
  g.run(1, "111", "garmin:111");
  g.run(1, "unlinked", null);
  g.run(2, "999", "other-tenant");
  db.close();
  workouts = await import("./workouts");
  garmin = await import("./garmin");
});

afterAll(() => rmSync(tmpRoot, { recursive: true, force: true }));

describe("getWorkoutSourceMarkers", () => {
  it("returns source + HealthKit-link per in-range row, scoped to the user", () => {
    const markers = workouts.getWorkoutSourceMarkers(1, "2026-11-01", "2026-12-31");
    expect([...markers.keys()].sort()).toEqual(
      ["garmin:111", "hk:solo", "whoop-hk", "whoop-linked", "whoop-plain"].sort(),
    );
    expect(markers.get("whoop-plain")).toEqual({ source: "whoop", hasHealthKitLink: false });
    expect(markers.get("whoop-hk")).toEqual({ source: "whoop", hasHealthKitLink: true });
    // a HealthKit-only row's own external_id is not an "enrichment"
    expect(markers.get("hk:solo")).toEqual({ source: "healthkit", hasHealthKitLink: false });
    expect(markers.get("garmin:111")?.source).toBe("garmin");
    expect(markers.has("other-tenant")).toBe(false);
  });
});

describe("getGarminLinkedWorkoutIds", () => {
  it("returns the linked workout ids (merged + garmin-only) in one read, skipping unlinked", () => {
    const spy = vi.spyOn(Database.prototype, "prepare");
    try {
      const ids = garmin.getGarminLinkedWorkoutIds(1);
      expect([...ids].sort()).toEqual(["garmin:111", "whoop-linked"]);
      const garminStatements = spy.mock.calls.filter(([sql]) =>
        String(sql).includes("garmin_activities"),
      );
      expect(garminStatements.length).toBeLessThanOrEqual(1);
    } finally {
      spy.mockRestore();
    }
  });

  it("does not leak another tenant's links", () => {
    expect([...garmin.getGarminLinkedWorkoutIds(2)]).toEqual(["other-tenant"]);
    expect(garmin.getGarminLinkedWorkoutIds(3).size).toBe(0);
  });
});
