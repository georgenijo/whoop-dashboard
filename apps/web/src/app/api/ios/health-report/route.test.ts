import { afterAll, afterEach, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";
import { rmSync } from "node:fs";
import { initIosTestDb, makeIosRequest } from "../_helpers.test";
import { localToday } from "@/lib/date";
import { addDays } from "@/lib/analytics/healthReport";

vi.mock("server-only", () => ({}));

const auth = vi.hoisted(() => ({ reject: false, calls: 0 }));
vi.mock("@/lib/auth", () => ({
  requireAuth: vi.fn(async () => {
    auth.calls += 1;
    if (auth.reject) throw new Response("Unauthorized", { status: 401 });
    return {
      user: { id: 1, email: "t@example.com", name: null, apple_sub: "s", timezone: null },
      source: "ios" as const,
    };
  }),
}));

// Wrap the real user-scoped readers so the flag-off test can prove no DB read
// happens, while every other test still exercises the real SQL.
const reads = vi.hoisted(() => ({ count: 0 }));
vi.mock("@/lib/db", async (importOriginal) => {
  const actual = await importOriginal<typeof import("@/lib/db")>();
  const wrap = <A extends unknown[], R>(fn: (...a: A) => R) => (...a: A): R => {
    reads.count += 1;
    return fn(...a);
  };
  return {
    ...actual,
    getRecoveryRange: wrap(actual.getRecoveryRange),
    getSleepRange: wrap(actual.getSleepRange),
    getStrainRange: wrap(actual.getStrainRange),
    getWorkoutRowsRange: wrap(actual.getWorkoutRowsRange),
  };
});

const testDb = initIosTestDb("ios-health-report-db");
type RouteModule = typeof import("./route");
let route: RouteModule;

const H = 3_600_000;

beforeAll(async () => {
  const settings = await import("@/lib/db/settings");
  settings.setSetting("test_bootstrap", "1");
  route = await import("./route");
});

beforeEach(() => {
  auth.reject = false;
  auth.calls = 0;
  reads.count = 0;
  testDb.reset();
  vi.stubEnv("HEALTH_REPORT", "1");
});

afterEach(() => vi.unstubAllEnvs());
afterAll(() => rmSync(testDb.tmpRoot, { recursive: true, force: true }));

async function get(query = "") {
  return route.GET(makeIosRequest(`/api/ios/health-report${query}`));
}

describe("GET /api/ios/health-report", () => {
  it.each([undefined, "", "0", "true", "yes", " 1"])(
    "404s with HEALTH_REPORT=%j before auth and reads nothing",
    async (v) => {
      vi.stubEnv("HEALTH_REPORT", v as string);
      const res = await get("?days=7");
      expect(res.status).toBe(404);
      expect(auth.calls).toBe(0);
      expect(reads.count).toBe(0);
    },
  );

  it("returns 401 when auth rejects", async () => {
    auth.reject = true;
    const res = await get();
    expect(res.status).toBe(401);
    expect(reads.count).toBe(0);
  });

  it.each([
    [undefined, 30],
    ["7", 7],
    ["30", 30],
    ["90", 90],
    ["365", 30],
    ["-1", 30],
    ["days=7&days=90", 30],
  ] as const)("?days=%j resolves to the web page's %i-day window", async (days, n) => {
    const q = days === undefined ? "" : days.startsWith("days=") ? `?${days}` : `?days=${days}`;
    const res = await get(q);
    expect(res.status).toBe(200);
    const body = await res.json();
    const today = localToday();
    expect(body.days).toBe(n);
    expect(body.day_options).toEqual([7, 30, 90]);
    expect(body.end).toBe(today);
    expect(body.start).toBe(addDays(today, -(n - 1)));
    expect(body.coverage.days).toBe(n);
  });

  it("returns an empty report when nothing was recorded", async () => {
    const body = await (await get("?days=7")).json();
    expect(body.empty).toBe(true);
    expect(body.metrics).toHaveLength(9);
    expect(body.metrics.every((m: { stat: unknown }) => m.stat === null)).toBe(true);
    expect(body.workouts).toEqual({ count: 0, total_sec: 0 });
    expect(body.notable).toEqual({ best_recovery: null, worst_recovery: null, longest_sleep: null });
    expect(body.skin_temp_max_deviation).toBeNull();
  });

  it("summarizes the user's rows with the web report's math", async () => {
    const today = localToday();
    const y = addDays(today, -1);
    testDb.seedRecovery(y, { score: 40, hrv: 50, rhr: 55, skin_temp: 33.0 });
    testDb.seedRecovery(today, { score: 80, hrv: 70, rhr: 51, skin_temp: 34.0 });
    testDb.seedSleep(today, { light_ms: 5 * H, deep_ms: 1 * H, rem_ms: 2 * H, efficiency: 90, performance: 85 });
    testDb.seedCycle(today, { strain: 12.5 });
    testDb.seedWorkout("w1", today, { duration_sec: 1800 });
    testDb.seedWorkout("w2", y, { duration_sec: 1200 });
    // Outside the 7-day window: must not count.
    testDb.seedRecovery(addDays(today, -7), { score: 5 });

    const body = await (await get("?days=7")).json();
    expect(body.empty).toBe(false);
    expect(body.coverage).toEqual({ days: 7, recovery_days: 2, sleep_nights: 1, strain_days: 1 });
    const rec = body.metrics.find((m: { key: string }) => m.key === "recovery");
    expect(rec).toMatchObject({ label: "Recovery", unit: "%", decimals: 0 });
    expect(rec.stat).toEqual({ avg: 60, min: 40, max: 80, min_date: y, max_date: today, n: 2 });
    const sleep = body.metrics.find((m: { key: string }) => m.key === "sleepHours");
    expect(sleep.stat.avg).toBe(8);
    expect(body.workouts).toEqual({ count: 2, total_sec: 3000 });
    expect(body.notable.best_recovery).toEqual({ date: today, value: 80 });
    expect(body.notable.worst_recovery).toEqual({ date: y, value: 40 });
    expect(body.notable.longest_sleep).toEqual({ date: today, value: 8 });
    expect(body.skin_temp_max_deviation.value).toBeCloseTo(-0.5);
    expect(body.skin_temp_max_deviation.date).toBe(y);
  });

  it("never reports another user's rows", async () => {
    const today = localToday();
    const d = testDb.db();
    try {
      d.prepare("INSERT OR IGNORE INTO users (id, apple_sub, email) VALUES (2, 'other-sub', 'other@example.com')").run();
      d.prepare(
        "INSERT OR REPLACE INTO recovery (user_id, date, recovery_score, hrv, rhr, spo2, skin_temp) VALUES (2, ?, 99, 99, 40, NULL, NULL)",
      ).run(today);
      d.prepare("INSERT OR REPLACE INTO cycles (user_id, date, strain) VALUES (2, ?, 20)").run(today);
      d.prepare(
        "INSERT INTO sleep (user_id, sleep_id, date, in_bed_ms, light_ms, deep_ms, rem_ms, efficiency, performance, nap) VALUES (2, 's-other', ?, ?, ?, 0, 0, 99, 99, 0)",
      ).run(today, 9 * H, 9 * H);
      d.prepare(
        "INSERT INTO workouts (id, user_id, date, sport, duration_sec, raw) VALUES ('w-other', 2, ?, 'running', 600, '{}')",
      ).run(today);
    } finally {
      d.close();
    }
    testDb.seedRecovery(today, { score: 30 });

    const body = await (await get("?days=7")).json();
    expect(body.coverage.recovery_days).toBe(1);
    expect(body.coverage.strain_days).toBe(0);
    expect(body.coverage.sleep_nights).toBe(0);
    expect(body.notable.longest_sleep).toBeNull();
    expect(body.notable.best_recovery).toEqual({ date: today, value: 30 });
    expect(body.workouts.count).toBe(0);
  });
});
