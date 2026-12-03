// @vitest-environment node
import { mkdtempSync, rmSync } from "node:fs";
import path from "node:path";
import { tmpdir } from "node:os";
import Database from "better-sqlite3";
import { afterAll, afterEach, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";

vi.mock("server-only", () => ({}));

const tmpRoot = mkdtempSync(path.join(tmpdir(), "garmin-sync-"));
const dbFile = path.join(tmpRoot, "test.db");
process.env.WHOOP_DB_PATH = dbFile;
process.env.VAULT_KEY = Buffer.alloc(32, 7).toString("base64");

const TZ = "America/New_York";

// The motivating run, verbatim from prod.
const WHOOP_RUN = {
  id: "99aabc24-ef23-41c2-a48f-bf4b2846f3a9",
  start: "2026-11-30T22:49:00.550Z",
  end: "2026-12-01T01:06:00.550Z", // 137 min
  sport_name: "activity",
};
const GARMIN_RUN = {
  activityId: 25251408343,
  activityName: "Norwood Running",
  startTimeGMT: "2026-11-30 22:51:40",
  duration: 7670.09521484375, // 128 min
  distance: 13063.3896484375,
  averageHR: 144,
  maxHR: 168,
  averageSpeed: 1.7029999494552612,
  averageRunningCadenceInStepsPerMinute: 157.15625,
  elevationGain: 117.43255805969238,
  calories: 1291,
  hrTimeInZone_1: 95,
  activityType: { typeKey: "running" },
};

type Mods = {
  upsert: typeof import("@/lib/whoop/upsert");
  store: typeof import("./store");
  sync: typeof import("./sync");
  match: typeof import("./match");
  ingest: typeof import("@/lib/healthkit/ingest");
  garminDb: typeof import("@/lib/db/garmin");
  conn: typeof import("@/lib/db/connection");
};
let m: Mods;

beforeAll(async () => {
  new Database(dbFile).close();
  const conn = await import("@/lib/db/connection");
  conn.openWrite()?.close();
  const db = new Database(dbFile);
  db.prepare("INSERT OR IGNORE INTO users (id, timezone) VALUES (1, ?)").run(TZ);
  db.prepare("INSERT OR IGNORE INTO users (id, timezone) VALUES (2, ?)").run(TZ);
  db.close();
  m = {
    conn,
    upsert: await import("@/lib/whoop/upsert"),
    store: await import("./store"),
    sync: await import("./sync"),
    match: await import("./match"),
    ingest: await import("@/lib/healthkit/ingest"),
    garminDb: await import("@/lib/db/garmin"),
  };
});

beforeEach(() => {
  process.env.GARMIN = "1";
  m.sync.clearGarminTokenCache();
  const db = new Database(dbFile);
  for (const t of ["workouts", "garmin_activities", "daily_summary", "sync_logs", "integrations"]) {
    db.prepare(`DELETE FROM ${t}`).run();
  }
  db.close();
});

afterEach(() => {
  delete process.env.GARMIN;
});

afterAll(() => {
  rmSync(tmpRoot, { recursive: true, force: true });
});

// --- helpers -------------------------------------------------------------

function whoopRecord(over: Partial<typeof WHOOP_RUN> = {}) {
  const r = { ...WHOOP_RUN, ...over };
  return {
    ...r,
    score_state: "SCORED",
    score: {
      average_heart_rate: 143,
      max_heart_rate: 171,
      strain: 14.2,
      kilojoule: 5400,
      distance_meter: null,
      zone_durations: {
        zone_zero_milli: 0,
        zone_one_milli: 1000,
        zone_two_milli: 2000,
        zone_three_milli: 3000,
        zone_four_milli: 4000,
        zone_five_milli: 5000,
      },
    },
  };
}

function rows<T = Record<string, unknown>>(sql: string, ...params: unknown[]): T[] {
  const db = new Database(dbFile, { readonly: true });
  try {
    return db.prepare(sql).all(...params) as T[];
  } finally {
    db.close();
  }
}

function insertHkRow(id: string, over: { sport?: string; start?: string; end?: string } = {}): void {
  const start = over.start ?? WHOOP_RUN.start;
  const end = over.end ?? WHOOP_RUN.end;
  const db = new Database(dbFile);
  db.prepare(
    `INSERT INTO workouts (user_id, id, external_id, source, date, sport, duration_sec, hr_series, raw)
     VALUES (1, ?, ?, 'healthkit', '2026-11-30', ?, 8220, ?, ?)`,
  ).run(
    `hk:${id}`,
    id,
    over.sport ?? "workout",
    JSON.stringify({ interval_sec: 5, start_offset_sec: 0, bpm: [120, 130] }),
    JSON.stringify({ source: "healthkit", external_id: id, start, end }),
  );
  db.close();
}

function garminFetch(items: unknown[]): typeof fetch {
  const exp = Math.floor(Date.now() / 1000) + 86_400;
  const b64 = (o: unknown) => Buffer.from(JSON.stringify(o)).toString("base64url");
  const token = `${b64({ alg: "RS256" })}.${b64({ exp })}.sig`;
  return vi.fn(async (input: RequestInfo | URL) => {
    const url = String(input);
    if (url.includes("personalapitoken-service")) {
      return new Response(token, { headers: { "content-type": "text/plain" } });
    }
    return Response.json(items);
  }) as unknown as typeof fetch;
}

async function connect(fetchImpl: typeof fetch): Promise<void> {
  await m.sync.saveGarminKey(1, "personal-key", fetchImpl);
}

const workouts = () =>
  rows<{ id: string; sport: string; distance_m: number | null; strain: number | null; kilojoule: number | null; source: string }>(
    "SELECT id, sport, distance_m, strain, kilojoule, source FROM workouts WHERE user_id = 1 ORDER BY id",
  );

// --- tests ---------------------------------------------------------------

describe("overlap matching: Garmin arrives after Whoop", () => {
  it("links the 22:51:40/128-min run to the 22:49:00/137-min Whoop row; Garmin wins sport+distance, Whoop keeps strain/kJ", async () => {
    m.upsert.upsertWorkout(whoopRecord(), 1, TZ);
    expect(workouts()[0]).toMatchObject({ sport: "activity", distance_m: null });

    const fetchImpl = garminFetch([GARMIN_RUN]);
    await connect(fetchImpl);
    const result = await m.sync.runGarminSync({ userId: 1, fetchImpl });

    expect(result).toMatchObject({ success: true, fetched: 1, linked: 1, created: 0, backfill: true });
    expect(workouts()).toEqual([
      expect.objectContaining({
        id: WHOOP_RUN.id,
        sport: "running",
        distance_m: 13063.3896484375,
        strain: 14.2,
        kilojoule: 5400,
        source: "whoop",
      }),
    ]);
    expect(rows("SELECT workout_id FROM garmin_activities")).toEqual([{ workout_id: WHOOP_RUN.id }]);
  });

  it("exposes the run metrics through the read path", async () => {
    m.upsert.upsertWorkout(whoopRecord(), 1, TZ);
    const fetchImpl = garminFetch([GARMIN_RUN]);
    await connect(fetchImpl);
    await m.sync.runGarminSync({ userId: 1, fetchImpl });

    const g = m.garminDb.getGarminMetricsForWorkout(1, WHOOP_RUN.id)!;
    expect(g).toMatchObject({ type_key: "running", avg_cadence_spm: 157.15625 });
    expect(g.avg_pace_sec_per_km).toBeCloseTo(1000 / 1.703, 1);
    expect(g.elevation_gain_m).toBeCloseTo(117.43, 1);
    // Another tenant sees nothing.
    expect(m.garminDb.getGarminMetricsForWorkout(2, WHOOP_RUN.id)).toBeNull();
  });
});

describe("Whoop re-sync does not clobber the Garmin overlay", () => {
  it("keeps Running/distance after upsertWorkout (webhook path) rewrites the row", async () => {
    m.upsert.upsertWorkout(whoopRecord(), 1, TZ);
    const fetchImpl = garminFetch([GARMIN_RUN]);
    await connect(fetchImpl);
    await m.sync.runGarminSync({ userId: 1, fetchImpl });

    // Whoop re-upserts the same workout (INSERT OR REPLACE) with 'activity'.
    m.upsert.upsertWorkout(whoopRecord(), 1, TZ);
    m.upsert.upsertWorkout(whoopRecord(), 1, TZ);

    expect(workouts()).toEqual([
      expect.objectContaining({ sport: "running", distance_m: 13063.3896484375, strain: 14.2 }),
    ]);
  });

  it("with GARMIN off, a re-sync restores Whoop's own values (identical to today)", async () => {
    m.upsert.upsertWorkout(whoopRecord(), 1, TZ);
    const fetchImpl = garminFetch([GARMIN_RUN]);
    await connect(fetchImpl);
    await m.sync.runGarminSync({ userId: 1, fetchImpl });
    expect(workouts()[0].sport).toBe("running");

    process.env.GARMIN = "0";
    m.upsert.upsertWorkout(whoopRecord(), 1, TZ);
    expect(workouts()[0]).toMatchObject({ sport: "activity", distance_m: null });
  });
});

describe("reverse order: Garmin first, Whoop later", () => {
  it("creates a Garmin-only row, then folds it into the Whoop workout when that arrives", async () => {
    const fetchImpl = garminFetch([GARMIN_RUN]);
    await connect(fetchImpl);
    const first = await m.sync.runGarminSync({ userId: 1, fetchImpl });
    expect(first).toMatchObject({ created: 1, linked: 0 });
    expect(workouts()).toEqual([
      expect.objectContaining({ id: "garmin:25251408343", source: "garmin", sport: "running", strain: null }),
    ]);

    m.upsert.upsertWorkout(whoopRecord(), 1, TZ);

    // One row, not two: the Garmin-only row is gone and the Whoop row carries Garmin's values.
    expect(workouts()).toEqual([
      expect.objectContaining({
        id: WHOOP_RUN.id,
        sport: "running",
        distance_m: 13063.3896484375,
        strain: 14.2,
      }),
    ]);
    expect(rows("SELECT workout_id FROM garmin_activities")).toEqual([{ workout_id: WHOOP_RUN.id }]);
  });
});

describe("Garmin-only activities", () => {
  it("become their own workout row on the user's local day and count in daily_summary", async () => {
    const swim = {
      ...GARMIN_RUN,
      activityId: 111,
      startTimeGMT: "2026-11-28 15:00:00",
      duration: 1800,
      distance: 1500,
      activityType: { typeKey: "lap_swimming" },
    };
    const fetchImpl = garminFetch([swim]);
    await connect(fetchImpl);
    const r = await m.sync.runGarminSync({ userId: 1, fetchImpl });
    expect(r).toMatchObject({ success: true, created: 1, linked: 0 });
    expect(workouts()).toEqual([
      expect.objectContaining({ id: "garmin:111", sport: "swimming", distance_m: 1500, source: "garmin" }),
    ]);
    expect(rows<{ date: string }>("SELECT date FROM workouts")[0].date).toBe("2026-11-28");
    expect(rows<{ workouts_count: number }>("SELECT workouts_count FROM daily_summary WHERE date = '2026-11-28'")).toEqual([
      { workouts_count: 1 },
    ]);

    // Re-running is idempotent: refreshed, not duplicated.
    m.sync.clearGarminTokenCache();
    const again = await m.sync.runGarminSync({ userId: 1, fetchImpl });
    expect(again).toMatchObject({ created: 0, refreshed: 1, backfill: false });
    expect(workouts()).toHaveLength(1);
  });

  it("does not match a Whoop workout that only barely touches (<50% of the shorter session)", async () => {
    // Whoop 10:00-11:00; Garmin 10:50-11:50 -> 10 of 60 min overlap.
    m.upsert.upsertWorkout(
      whoopRecord({ id: "w-early", start: "2026-11-30T10:00:00.000Z", end: "2026-11-30T11:00:00.000Z" }),
      1,
      TZ,
    );
    const g = { ...GARMIN_RUN, startTimeGMT: "2026-11-30 10:50:00", duration: 3600 };
    const fetchImpl = garminFetch([g]);
    await connect(fetchImpl);
    await m.sync.runGarminSync({ userId: 1, fetchImpl });
    expect(workouts().map((w) => w.id).sort()).toEqual(["garmin:25251408343", "w-early"]);
  });

  it("never matches another tenant's workout", async () => {
    // The overlapping Whoop row belongs to user 2.
    m.upsert.upsertWorkout(whoopRecord(), 2, TZ);
    const fetchImpl = garminFetch([GARMIN_RUN]);
    await connect(fetchImpl);
    const r = await m.sync.runGarminSync({ userId: 1, fetchImpl });
    expect(r).toMatchObject({ created: 1, linked: 0 });
    const u2 = rows<{ sport: string }>("SELECT sport FROM workouts WHERE user_id = 2");
    expect(u2).toEqual([{ sport: "activity" }]);
  });
});

describe("HealthKit duplicate merge for generic 'activity'/'workout' sports", () => {
  it("merges the HK 'workout' duplicate into the Whoop 'activity' row on a Whoop upsert", () => {
    insertHkRow("13B9C2E9-5D3E-4052-91BF-65443681D3C1");
    m.upsert.upsertWorkout(whoopRecord(), 1, TZ);
    expect(workouts().map((w) => w.id)).toEqual([WHOOP_RUN.id]);
    // The HK heart-rate stream moved onto the surviving row.
    expect(rows<{ hr_series: string | null }>("SELECT hr_series FROM workouts")[0].hr_series).toContain("bpm");
  });

  it("forward path: an HK 'workout' that arrives after the Whoop 'activity' row enriches it instead of inserting a duplicate", () => {
    m.upsert.upsertWorkout(whoopRecord(), 1, TZ);
    const result = m.ingest.ingestHealthKitWorkouts(
      [
        {
          external_id: "13B9C2E9-5D3E-4052-91BF-65443681D3C1",
          sport: "workout",
          start: WHOOP_RUN.start,
          end: WHOOP_RUN.end,
          hr_series: { interval_sec: 5, start_offset_sec: 0, bpm: [120, 130] },
        },
      ],
      1,
      TZ,
    );
    expect(result).toMatchObject({ matched: 1, inserted: 0 });
    expect(workouts()).toHaveLength(1);
  });

  it("the Garmin sync folds a pre-existing HK duplicate of the matched Whoop row (the prod double-count)", async () => {
    // Prod state: Whoop row + never-merged HK row, same start.
    m.upsert.upsertWorkout(whoopRecord(), 1, TZ);
    insertHkRow("13B9C2E9-5D3E-4052-91BF-65443681D3C1");
    expect(workouts()).toHaveLength(2);

    const fetchImpl = garminFetch([GARMIN_RUN]);
    await connect(fetchImpl);
    const r = await m.sync.runGarminSync({ userId: 1, fetchImpl });

    expect(r).toMatchObject({ linked: 1, hk_merged: 1 });
    expect(workouts()).toEqual([
      expect.objectContaining({ id: WHOOP_RUN.id, sport: "running", distance_m: 13063.3896484375 }),
    ]);
    expect(rows<{ workouts_count: number }>("SELECT workouts_count FROM daily_summary WHERE date = '2026-11-30'")).toEqual([
      { workouts_count: 1 },
    ]);
  });

  it("an HK row the Garmin activity linked to is re-pointed when a Whoop row later absorbs it", async () => {
    insertHkRow("hk-only-run", { sport: "running" });
    const fetchImpl = garminFetch([GARMIN_RUN]);
    await connect(fetchImpl);
    await m.sync.runGarminSync({ userId: 1, fetchImpl });
    expect(rows("SELECT workout_id FROM garmin_activities")).toEqual([{ workout_id: "hk:hk-only-run" }]);

    m.upsert.upsertWorkout(whoopRecord(), 1, TZ);
    expect(workouts().map((w) => w.id)).toEqual([WHOOP_RUN.id]);
    expect(rows("SELECT workout_id FROM garmin_activities")).toEqual([{ workout_id: WHOOP_RUN.id }]);
    expect(workouts()[0].sport).toBe("running");
  });
});

describe("flag off = no-op", () => {
  it("runGarminSync does nothing and never calls Garmin", async () => {
    const fetchImpl = garminFetch([GARMIN_RUN]);
    process.env.GARMIN = "0";
    const r = await m.sync.runGarminSync({ userId: 1, fetchImpl });
    expect(r).toMatchObject({ success: false, skipped: "disabled" });
    expect(fetchImpl).not.toHaveBeenCalled();
    expect(rows("SELECT * FROM garmin_activities")).toEqual([]);
    expect(rows("SELECT * FROM sync_logs WHERE source = 'garmin'")).toEqual([]);
  });

  it("the Whoop write path leaves a stray garmin link alone", () => {
    const db = new Database(dbFile);
    db.prepare(
      `INSERT INTO garmin_activities (user_id, activity_id, start_utc, duration_sec, sport, distance_m, workout_id, synced_at)
       VALUES (1, '1', '2026-11-30T22:51:40.000Z', 7670, 'Running', 13063, ?, 'x')`,
    ).run(WHOOP_RUN.id);
    db.close();
    process.env.GARMIN = "0";
    m.upsert.upsertWorkout(whoopRecord(), 1, TZ);
    expect(workouts()[0]).toMatchObject({ sport: "activity", distance_m: null });
  });
});

describe("credentials and sync logging", () => {
  it("stores the key encrypted, validates it with a token exchange, and never saves a rejected key", async () => {
    const reject = vi.fn(async () => new Response("no", { status: 401 })) as unknown as typeof fetch;
    await expect(m.sync.saveGarminKey(1, "bad-key", reject)).rejects.toThrow();
    expect(rows("SELECT * FROM integrations WHERE provider = 'garmin'")).toEqual([]);

    await connect(garminFetch([]));
    const stored = rows<{ access_token: string; refresh_token: string; scopes: string }>(
      "SELECT access_token, refresh_token, scopes FROM integrations WHERE provider = 'garmin'",
    );
    expect(stored).toHaveLength(1);
    expect(stored[0].access_token).not.toContain("personal-key");
    expect(stored[0].scopes).toBe("activities");
    expect(m.sync.removeGarminKey(1)).toBe(1);
  });

  it("writes an ok sync_logs row that the Whoop cooldown ignores", async () => {
    const fetchImpl = garminFetch([GARMIN_RUN]);
    await connect(fetchImpl);
    await m.sync.runGarminSync({ userId: 1, fetchImpl });
    const logs = rows<{ source: string; status: string; recovery_count: number | null; details: string }>(
      "SELECT source, status, recovery_count, details FROM sync_logs WHERE user_id = 1",
    );
    expect(logs).toEqual([
      expect.objectContaining({ source: "garmin", status: "ok", recovery_count: null }),
    ]);
    expect(JSON.parse(logs[0].details)).toMatchObject({ provider: "garmin", backfill: true, linked: 0, created: 1 });
    const { getLastSuccessfulSyncAt } = await import("@/lib/db/logs");
    expect(getLastSuccessfulSyncAt(1)).toBeNull();
  });

  it("a Garmin outage returns success:false with an error log and never throws", async () => {
    await connect(garminFetch([]));
    m.sync.clearGarminTokenCache();
    const down = vi.fn(async () => new Response("bad gateway", { status: 502 })) as unknown as typeof fetch;
    const r = await m.sync.runGarminSync({ userId: 1, fetchImpl: down });
    expect(r.success).toBe(false);
    expect(r.error).toContain("502");
    expect(rows<{ status: string }>("SELECT status FROM sync_logs WHERE source = 'garmin'")).toEqual([
      { status: "error" },
    ]);
  });

  it("a rejected stored key flips needs_reauth and later syncs skip", async () => {
    await connect(garminFetch([]));
    m.sync.clearGarminTokenCache();
    const revoked = vi.fn(async () => new Response("no", { status: 401 })) as unknown as typeof fetch;
    const r = await m.sync.runGarminSync({ userId: 1, fetchImpl: revoked });
    expect(r.success).toBe(false);
    const next = await m.sync.runGarminSync({ userId: 1, fetchImpl: revoked });
    expect(next.skipped).toBe("needs_reauth");
  });

  it("skips quietly when Garmin isn't connected", async () => {
    const r = await m.sync.runGarminSync({ userId: 1, fetchImpl: garminFetch([]) });
    expect(r.skipped).toBe("not_connected");
  });
});
