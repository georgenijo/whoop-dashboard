import { afterAll, afterEach, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";
import { rmSync } from "node:fs";
import { initIosTestDb, makeIosRequest } from "../_helpers.test";
import type { ActivityResponse } from "./contract";

vi.mock("server-only", () => ({}));

let authShouldReject = false;
let authUserId = 1;
const requireAuth = vi.fn(async () => {
  if (authShouldReject) throw new Response("Unauthorized", { status: 401 });
  return {
    user: {
      id: authUserId,
      email: "t@example.com",
      name: null,
      apple_sub: "s",
      timezone: "America/New_York",
    },
    source: "ios" as const,
  };
});
vi.mock("@/lib/auth", () => ({ requireAuth: () => requireAuth() }));

const testDb = initIosTestDb("ios-activity-db");

// Tuesday 10:00 in New York (UTC-5 in December). The current calendar week is
// Mon 2026-12-07 .. Sun 2026-12-13; the one before it is 2026-11-30 .. 12-06.
const NOW = new Date("2026-12-08T15:00:00Z");
const MIN = 60;

type RouteModule = typeof import("./route");
let route: RouteModule;

beforeAll(async () => {
  const settings = await import("@/lib/db/settings");
  settings.setSetting("test_bootstrap", "1");
  route = await import("./route");
  testDb.reset();
});

beforeEach(() => {
  authShouldReject = false;
  authUserId = 1;
  requireAuth.mockClear();
  vi.useFakeTimers({ toFake: ["Date"] });
  vi.setSystemTime(NOW);
  testDb.reset();
  clearUser2();
});

afterEach(() => {
  vi.unstubAllEnvs();
  vi.useRealTimers();
});

afterAll(() => {
  rmSync(testDb.tmpRoot, { recursive: true, force: true });
});

/** A workout whose raw JSON carries the start/end the route reads. */
function seed(
  id: string,
  date: string,
  startIso: string,
  durationSec: number,
  opts: { sport?: string; distance_m?: number | null; strain?: number | null; avg_hr?: number | null } = {},
) {
  const end = new Date(new Date(startIso).getTime() + durationSec * 1000).toISOString();
  testDb.seedWorkout(id, date, {
    sport: opts.sport ?? "running",
    duration_sec: durationSec,
    distance_m: opts.distance_m ?? null,
    strain: opts.strain ?? null,
    avg_hr: opts.avg_hr ?? null,
    raw: JSON.stringify({ id, start: startIso, end }),
  });
}

function seedUser2Workout(id: string, date: string, startIso: string, durationSec: number, distance: number) {
  const d = testDb.db();
  try {
    d.prepare("INSERT OR IGNORE INTO users (id, timezone) VALUES (2, 'America/New_York')").run();
    d.prepare(
      "INSERT INTO workouts (user_id, id, date, sport, duration_sec, distance_m, raw) VALUES (2, ?, ?, 'running', ?, ?, ?)",
    ).run(id, date, durationSec, distance, JSON.stringify({ id, start: startIso }));
    d.prepare("INSERT OR REPLACE INTO recovery (user_id, date, recovery_score) VALUES (2, ?, 5)").run(date);
    d.prepare(
      "INSERT OR REPLACE INTO sleep (user_id, sleep_id, date, light_ms, deep_ms, rem_ms, nap) VALUES (2, ?, ?, 36000000, 0, 0, 0)",
    ).run(`s2-${date}`, date);
  } finally {
    d.close();
  }
}

function clearUser2() {
  const d = testDb.db();
  try {
    for (const t of ["recovery", "sleep", "workouts"]) d.prepare(`DELETE FROM ${t} WHERE user_id = 2`).run();
  } finally {
    d.close();
  }
}

async function get(query = ""): Promise<ActivityResponse> {
  const res = await route.GET(makeIosRequest(`/api/ios/activity${query}`));
  expect(res.status).toBe(200);
  return (await res.json()) as ActivityResponse;
}

describe("GET /api/ios/activity", () => {
  it("returns 401 when auth rejects", async () => {
    authShouldReject = true;
    const res = await route.GET(makeIosRequest("/api/ios/activity"));
    expect(res.status).toBe(401);
  });

  it.each(["weeks=0", "weeks=abc", "weeks=2.5", "weeks=-1", "before=2026-13-45", "before=yesterday", "before="])(
    "400s on invalid query %s",
    async (q) => {
      const res = await route.GET(makeIosRequest(`/api/ios/activity?${q}`));
      expect(res.status).toBe(400);
    },
  );

  it("defaults to 6 weeks, newest first, and clamps weeks to 26", async () => {
    const body = await get();
    expect(body.today).toBe("2026-12-08");
    expect(body.week_start_day).toBe("monday");
    expect(body.weeks.map((w) => w.start)).toEqual([
      "2026-12-07",
      "2026-11-30",
      "2026-11-23",
      "2026-11-16",
      "2026-11-09",
      "2026-11-02",
    ]);
    expect(body.weeks[0]).toMatchObject({ end: "2026-12-13", is_current: true });
    expect(body.weeks[1]).toMatchObject({ end: "2026-12-06", is_current: false });
    expect((await get("?weeks=100")).weeks).toHaveLength(26);
    expect((await get("?weeks=3")).weeks).toHaveLength(3);
  });

  it("returns each week's daily steps with walking distance, and a 12-week mean-steps series", async () => {
    testDb.seedSteps("2026-12-07", 10000);
    testDb.seedSteps("2026-12-08", 4000);
    testDb.seedSteps("2026-12-09", 9999); // tomorrow: not counted
    testDb.seedSteps("2026-12-01", 7000);
    const d = testDb.db();
    try {
      d.prepare("UPDATE daily_steps SET distance_m = 7200 WHERE user_id = 1 AND date = '2026-12-07'").run();
    } finally {
      d.close();
    }
    const body = await get();
    expect(body.weeks[0].steps).toEqual([
      { date: "2026-12-07", steps: 10000, distance_m: 7200 },
      { date: "2026-12-08", steps: 4000, distance_m: null },
    ]);
    expect(body.weeks[1].steps).toEqual([{ date: "2026-12-01", steps: 7000, distance_m: null }]);
    expect(body.weeks[2].steps).toEqual([]);
    expect(body.steps_by_week).toHaveLength(12);
    expect(body.steps_by_week.at(-1)).toEqual({ start: "2026-12-07", avg_steps: 7000 });
    expect(body.steps_by_week.at(-2)).toEqual({ start: "2026-11-30", avg_steps: 7000 });
    expect(body.steps_by_week[0]).toEqual({ start: "2026-09-21", avg_steps: null });
  });

  it("keeps the payload shape the iOS Steps lens decodes, with the web's shared loader behind it", async () => {
    testDb.seedSteps("2026-12-08", 4000);
    const body = await get();
    expect(Object.keys(body).sort()).toEqual(
      ["next_before", "records", "run_distance_by_week", "steps_by_week", "today", "week_start_day", "weeks", "year"].sort(),
    );
    expect(Object.keys(body.weeks[0]).sort()).toEqual(
      ["end", "is_current", "recovery_avg", "sessions", "sleep_avg_hours", "start", "steps", "totals"].sort(),
    );
    expect(Object.keys(body.weeks[0].steps[0]).sort()).toEqual(["date", "distance_m", "steps"]);
    expect(Object.keys(body.steps_by_week[0]).sort()).toEqual(["avg_steps", "start"]);
  });

  it("returns the current week with zero sessions as an empty, current week", async () => {
    seed("old", "2026-11-25", "2026-11-25T14:00:00Z", 40 * MIN, { distance_m: 5000 });
    const body = await get();
    const current = body.weeks[0];
    expect(current.is_current).toBe(true);
    expect(current.sessions).toEqual([]);
    expect(current.totals).toEqual({ sessions: 0, duration_sec: 0, run_distance_m: 0 });
    expect(current.recovery_avg).toBeNull();
    expect(current.sleep_avg_hours).toBeNull();
    // The empty current week is still the newest point of the series.
    expect(body.run_distance_by_week.at(-1)).toEqual({ start: "2026-12-07", distance_m: 0 });
  });

  it("buckets by the user's local day: late Sunday evening is Monday in UTC but still last week", async () => {
    // 22:30 Sunday 2026-12-06 in New York is 03:30 Monday 2026-12-07 UTC. The
    // stored date is deliberately the UTC day to prove the instant decides.
    seed("late-sun", "2026-12-07", "2026-12-07T03:30:00Z", 60 * MIN, { distance_m: 10000 });
    // 20:00 Sunday 2026-12-13 would be next week UTC; here an early-Monday
    // local session: 00:30 Monday 2026-12-07 NY is 05:30 UTC, same Monday.
    seed("early-mon", "2026-12-07", "2026-12-07T05:30:00Z", 45 * MIN, { distance_m: 4000 });
    const body = await get();
    const [current, last] = body.weeks;
    expect(last.sessions.map((s) => [s.id, s.date])).toEqual([["late-sun", "2026-12-06"]]);
    expect(current.sessions.map((s) => [s.id, s.date])).toEqual([["early-mon", "2026-12-07"]]);
    expect(last.totals.run_distance_m).toBe(10000);
    expect(current.totals.run_distance_m).toBe(4000);
  });

  it("drops sessions under 3 minutes and keeps exactly 3", async () => {
    seed("blip", "2026-12-03", "2026-12-03T15:00:00Z", 2 * MIN + 59, { distance_m: 400 });
    seed("edge", "2026-12-03", "2026-12-03T16:00:00Z", 3 * MIN, { distance_m: 500 });
    seed("long", "2026-12-03", "2026-12-03T18:00:00Z", 30 * MIN, { distance_m: 4000 });
    const body = await get();
    const week = body.weeks[1];
    expect(week.sessions.map((s) => s.id)).toEqual(["long", "edge"]); // newest first
    expect(week.totals).toEqual({ sessions: 2, duration_sec: 33 * MIN, run_distance_m: 4500 });
    expect(body.year.sessions).toBe(2);
  });

  it("drops a HealthKit-only session that duplicates another source's, whatever its sport", async () => {
    seed("whoop-soccer", "2026-12-03", "2026-12-03T17:00:00Z", 60 * MIN, { sport: "soccer" });
    seed("hk-dup", "2026-12-03", "2026-12-03T17:01:00Z", 59 * MIN, { sport: "workout" });
    seed("hk-solo", "2026-12-03", "2026-12-03T20:00:00Z", 30 * MIN, { sport: "walking" });
    const d = testDb.db();
    try {
      d.prepare("UPDATE workouts SET source = 'healthkit' WHERE id IN ('hk-dup', 'hk-solo')").run();
    } finally {
      d.close();
    }
    const body = await get();
    expect(body.weeks[1].sessions.map((s) => s.id)).toEqual(["hk-solo", "whoop-soccer"]);
    expect(body.year.sessions).toBe(2);
  });

  it("counts only SCORED Whoop records", async () => {
    const { upsertWorkout, upsertRecovery } = await import("@/lib/whoop/upsert");
    const zones = {
      zone_zero_milli: 0,
      zone_one_milli: 0,
      zone_two_milli: 0,
      zone_three_milli: 0,
      zone_four_milli: 0,
      zone_five_milli: 0,
    };
    const score = {
      average_heart_rate: 140,
      max_heart_rate: 170,
      strain: 9.5,
      kilojoule: 1500,
      distance_meter: 5000,
      zone_durations: zones,
    };
    const base = {
      start: "2026-12-02T15:00:00Z",
      end: "2026-12-02T16:00:00Z",
      sport_name: "running",
    };
    expect(upsertWorkout({ ...base, id: "scored", score_state: "SCORED", score }, 1, "America/New_York")).toBe(true);
    expect(
      upsertWorkout(
        { ...base, id: "pending", start: "2026-12-02T18:00:00Z", end: "2026-12-02T19:00:00Z", score_state: "PENDING_SCORE" },
        1,
        "America/New_York",
      ),
    ).toBe(false);
    expect(
      upsertRecovery(
        {
          cycle_id: 1,
          sleep_id: "x",
          created_at: "2026-12-02T12:00:00Z",
          score_state: "PENDING_SCORE",
        } as never,
        1,
        "America/New_York",
      ),
    ).toBe(false);

    const body = await get();
    expect(body.weeks[1].sessions.map((s) => s.id)).toEqual(["scored"]);
    expect(body.weeks[1].sessions[0]).toMatchObject({ distance_m: 5000, strain: 9.5, avg_hr: 140 });
    expect(body.weeks[1].recovery_avg).toBeNull();
  });

  it("returns the session fields, sources and run totals", async () => {
    seed("r1", "2026-12-02", "2026-12-02T15:00:00Z", 50 * MIN, {
      distance_m: 8000,
      strain: 11.2,
      avg_hr: 150,
    });
    seed("walk", "2026-12-01", "2026-12-01T15:00:00Z", 30 * MIN, { sport: "walking", distance_m: 2000 });
    seed("lift", "2026-12-01", "2026-12-01T20:00:00Z", 40 * MIN, { sport: "weightlifting", distance_m: 0 });
    const body = await get();
    const week = body.weeks[1];
    expect(week.sessions.map((s) => s.id)).toEqual(["r1", "lift", "walk"]);
    expect(week.sessions[0]).toEqual({
      id: "r1",
      date: "2026-12-02",
      start: "2026-12-02T15:00:00Z",
      sport: "running",
      duration_sec: 50 * MIN,
      distance_m: 8000,
      strain: 11.2,
      avg_hr: 150,
      sources: ["whoop"],
      has_route: false,
    });
    expect(week.sessions[1].distance_m).toBeNull(); // 0 m is "no distance"
    // Only runs feed run distance; the walk's 2 km does not.
    expect(week.totals).toEqual({ sessions: 3, duration_sec: 120 * MIN, run_distance_m: 8000 });
  });

  it("averages SCORED recovery and non-nap sleep over the week, up to today", async () => {
    testDb.seedRecovery("2026-12-01", { score: 60 });
    testDb.seedRecovery("2026-12-02", { score: 80 });
    testDb.seedRecovery("2026-12-08", { score: 50 });
    testDb.seedRecovery("2026-12-09", { score: 99 }); // future: ignored
    const h = 3_600_000;
    testDb.seedSleep("2026-12-01", { light_ms: 4 * h, deep_ms: 1 * h, rem_ms: 2 * h });
    testDb.seedSleep("2026-12-02", { light_ms: 3 * h, deep_ms: 1 * h, rem_ms: 2 * h });
    testDb.seedSleep("2026-12-02", { nap: 1, sleep_id: "nap", light_ms: 1 * h }); // nap: ignored
    const body = await get();
    expect(body.weeks[1]).toMatchObject({ recovery_avg: 70, sleep_avg_hours: 6.5 });
    expect(body.weeks[0]).toMatchObject({ recovery_avg: 50, sleep_avg_hours: null });
  });

  it("builds records with a previous best, and the 12-week run series oldest first", async () => {
    seed("a", "2026-12-06", "2026-12-06T20:00:00Z", 60 * MIN, { distance_m: 10000 }); // Sun Dec 6
    seed("b", "2026-12-02", "2026-12-02T20:00:00Z", 40 * MIN, { distance_m: 6000 });
    seed("c", "2026-11-28", "2026-11-28T20:00:00Z", 50 * MIN, { distance_m: 8000 });
    seed("d", "2026-11-23", "2026-11-23T20:00:00Z", 30 * MIN, { distance_m: 5000 });
    seed("e", "2026-11-18", "2026-11-18T20:00:00Z", 20 * MIN, { distance_m: 3000 });
    const body = await get();
    expect(body.records.longest_run).toEqual({
      workout_id: "a",
      date: "2026-12-06",
      distance_m: 10000,
      previous_best_m: 8000,
    });
    // Week of Nov 30: 16 km; the best earlier week (Nov 23) is 13 km.
    expect(body.records.biggest_run_week).toEqual({
      start: "2026-11-30",
      distance_m: 16000,
      previous_best_m: 13000,
    });
    expect(body.run_distance_by_week).toHaveLength(12);
    expect(body.run_distance_by_week[0].start).toBe("2026-09-21");
    expect(body.run_distance_by_week.slice(-4)).toEqual([
      { start: "2026-11-16", distance_m: 3000 },
      { start: "2026-11-23", distance_m: 13000 },
      { start: "2026-11-30", distance_m: 16000 },
      { start: "2026-12-07", distance_m: 0 },
    ]);
  });

  it("has null previous bests for a first run, and null records with no runs", async () => {
    expect((await get()).records).toEqual({ longest_run: null, biggest_run_week: null });
    seed("only", "2026-12-02", "2026-12-02T20:00:00Z", 40 * MIN, { distance_m: 6000 });
    const { records } = await get();
    expect(records.longest_run).toMatchObject({ workout_id: "only", previous_best_m: null });
    expect(records.biggest_run_week).toEqual({ start: "2026-11-30", distance_m: 6000, previous_best_m: null });
  });

  it("limits the biggest week to the current year but not the longest run", async () => {
    seed("last-year", "2025-06-10", "2025-06-10T12:00:00Z", 120 * MIN, { distance_m: 30000 });
    seed("this-year", "2026-12-02", "2026-12-02T20:00:00Z", 40 * MIN, { distance_m: 6000 });
    const { records, year } = await get();
    expect(records.longest_run).toMatchObject({ workout_id: "last-year", previous_best_m: null });
    expect(records.biggest_run_week).toEqual({ start: "2026-11-30", distance_m: 6000, previous_best_m: null });
    expect(year).toMatchObject({ year: 2026, sessions: 1, previous_year_sessions: 1 });
  });

  it("summarises the year with sports by session count", async () => {
    seed("r1", "2026-03-02", "2026-03-02T12:00:00Z", 30 * MIN, { distance_m: 5000 });
    seed("r2", "2026-04-02", "2026-04-02T12:00:00Z", 30 * MIN, { distance_m: 7000 });
    seed("w1", "2026-05-02", "2026-05-02T12:00:00Z", 60 * MIN, { sport: "walking" });
    seed("w2", "2026-05-03", "2026-05-03T12:00:00Z", 60 * MIN, { sport: "walking" });
    seed("w3", "2026-05-04", "2026-05-04T12:00:00Z", 60 * MIN, { sport: "walking" });
    seed("s1", "2026-06-04", "2026-06-04T12:00:00Z", 90 * MIN, { sport: "soccer" });
    seed("p1", "2025-12-31", "2025-12-31T17:00:00Z", 30 * MIN, { sport: "walking" });
    const { year } = await get();
    expect(year).toEqual({
      year: 2026,
      sessions: 6,
      duration_sec: (30 + 30 + 180 + 90) * MIN,
      run_distance_m: 12000,
      sports: [
        { sport: "walking", sessions: 3 },
        { sport: "running", sessions: 2 },
        { sport: "soccer", sessions: 1 },
      ],
      previous_year_sessions: 1,
    });
  });

  it("pages back with before, and ends with next_before null", async () => {
    seed("w3", "2026-11-18", "2026-11-18T20:00:00Z", 30 * MIN, { distance_m: 3000 });
    seed("w2", "2026-11-25", "2026-11-25T20:00:00Z", 30 * MIN, { distance_m: 4000 });
    const first = await get("?weeks=2");
    expect(first.weeks.map((w) => w.start)).toEqual(["2026-12-07", "2026-11-30"]);
    expect(first.next_before).toBe("2026-11-30");

    const second = await get(`?weeks=2&before=${first.next_before}`);
    expect(second.weeks.map((w) => w.start)).toEqual(["2026-11-23", "2026-11-16"]);
    expect(second.weeks.every((w) => !w.is_current)).toBe(true);
    expect(second.weeks[0].sessions.map((s) => s.id)).toEqual(["w2"]);
    expect(second.weeks[1].sessions.map((s) => s.id)).toEqual(["w3"]);
    // Nothing is older than the Nov 16 week, so history is exhausted.
    expect(second.next_before).toBeNull();
    // The series ends at the newest returned week.
    expect(second.run_distance_by_week.at(-1)).toEqual({ start: "2026-11-23", distance_m: 4000 });
    // Records and the year are about today, whatever page this is.
    expect(second.today).toBe("2026-12-08");
    expect(second.year.year).toBe(2026);
  });

  it("treats before as strictly exclusive and never returns future weeks", async () => {
    // A Monday boundary: weeks starting strictly before 12-07 start at 11-30.
    expect((await get("?weeks=1&before=2026-12-07")).weeks[0].start).toBe("2026-11-30");
    // The day after the Monday: that Monday itself now qualifies.
    expect((await get("?weeks=1&before=2026-12-08")).weeks[0].start).toBe("2026-12-07");
    expect((await get("?weeks=1&before=2027-06-01")).weeks[0].start).toBe("2026-12-07");
  });

  it("never leaks rows between users", async () => {
    seed("mine", "2026-12-02", "2026-12-02T20:00:00Z", 40 * MIN, { distance_m: 6000 });
    testDb.seedRecovery("2026-12-02", { score: 70 });
    seedUser2Workout("theirs", "2026-12-02", "2026-12-02T21:00:00Z", 90 * MIN, 50000);
    seedUser2Workout("theirs-2", "2026-12-03", "2026-12-03T21:00:00Z", 90 * MIN, 40000);

    const mine = await get();
    expect(mine.weeks[1].sessions.map((s) => s.id)).toEqual(["mine"]);
    expect(mine.weeks[1].totals.run_distance_m).toBe(6000);
    expect(mine.weeks[1].recovery_avg).toBe(70);
    expect(mine.weeks[1].sleep_avg_hours).toBeNull();
    expect(mine.records.longest_run).toMatchObject({ workout_id: "mine", previous_best_m: null });
    expect(mine.year.sessions).toBe(1);

    authUserId = 2;
    const theirs = await get();
    expect(theirs.weeks[1].sessions.map((s) => s.id)).toEqual(["theirs-2", "theirs"]);
    expect(theirs.weeks[1].recovery_avg).toBe(5);
    expect(theirs.weeks[1].sleep_avg_hours).toBe(10);
    // The 50 km run is also their earliest, so nothing precedes it.
    expect(theirs.records.longest_run).toMatchObject({
      workout_id: "theirs",
      distance_m: 50000,
      previous_best_m: null,
    });
    expect(theirs.year.sessions).toBe(2);
    expect(JSON.stringify(theirs)).not.toContain('"mine"');
  });

  describe("has_route and Garmin sources", () => {
    const route2 = {
      points: [
        [1, 2],
        [1.1, 2.1],
      ],
      bbox: [1, 2, 1.1, 2.1],
    };

    it("flags a route only with GARMIN on and >= 2 stream points", async () => {
      vi.stubEnv("GARMIN", "1");
      seed("with-route", "2026-12-02", "2026-12-02T20:00:00Z", 40 * MIN, { distance_m: 6000 });
      seed("no-points", "2026-12-03", "2026-12-03T20:00:00Z", 40 * MIN, { distance_m: 6000 });
      seed("no-stream", "2026-12-04", "2026-12-04T20:00:00Z", 40 * MIN, { distance_m: 6000 });
      seed("plain", "2026-12-05", "2026-12-05T20:00:00Z", 40 * MIN, { distance_m: 6000 });
      testDb.seedGarmin("with-route", { streams: { route: route2 } });
      testDb.seedGarmin("no-points", { streams: { route: { points: [[1, 2]], bbox: [1, 2, 1, 2] } } });
      testDb.seedGarmin("no-stream");

      const byId = Object.fromEntries((await get()).weeks[1].sessions.map((s) => [s.id, s]));
      expect(byId["with-route"]).toMatchObject({ has_route: true, sources: ["whoop", "garmin"] });
      expect(byId["no-points"]).toMatchObject({ has_route: false, sources: ["whoop", "garmin"] });
      expect(byId["no-stream"]).toMatchObject({ has_route: false, sources: ["whoop", "garmin"] });
      expect(byId["plain"]).toMatchObject({ has_route: false, sources: ["whoop"] });
    });

    it("reports no route and no Garmin source with GARMIN off", async () => {
      seed("with-route", "2026-12-02", "2026-12-02T20:00:00Z", 40 * MIN, { distance_m: 6000 });
      testDb.seedGarmin("with-route", { streams: { route: route2 } });
      const s = (await get()).weeks[1].sessions[0];
      expect(s).toMatchObject({ has_route: false, sources: ["whoop"] });
    });

    it("does not show another user's route", async () => {
      vi.stubEnv("GARMIN", "1");
      seed("mine", "2026-12-02", "2026-12-02T20:00:00Z", 40 * MIN, { distance_m: 6000 });
      testDb.seedGarmin("mine", { userId: 2, streams: { route: route2 } });
      expect((await get()).weeks[1].sessions[0].has_route).toBe(false);
    });
  });
});
