import { afterAll, afterEach, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";
import { initIosTestDb, makeIosRequest } from "../_helpers.test";
import { rmSync } from "node:fs";
import { requireAuth } from "@/lib/auth";

vi.mock("server-only", () => ({}));

let authShouldReject = false;
vi.mock("@/lib/auth", () => ({
  requireAuth: vi.fn(async () => {
    if (authShouldReject) throw new Response("Unauthorized", { status: 401 });
    return {
      user: { id: 1, email: "t@example.com", name: null, apple_sub: "s", timezone: null },
      source: "ios" as const,
    };
  }),
}));

const testDb = initIosTestDb("ios-year-db");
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
  vi.mocked(requireAuth).mockClear();
  testDb.reset();
  vi.stubEnv("YEAR_REVIEW", "1");
});

afterEach(() => vi.unstubAllEnvs());

afterAll(() => rmSync(testDb.tmpRoot, { recursive: true, force: true }));

const currentUtcYear = () => new Date().getUTCFullYear();

describe("GET /api/ios/year flag", () => {
  it("404s before auth when YEAR_REVIEW is unset", async () => {
    vi.stubEnv("YEAR_REVIEW", "");
    const res = await route.GET(makeIosRequest("/api/ios/year"));
    expect(res.status).toBe(404);
    expect(requireAuth).not.toHaveBeenCalled();
  });

  it("treats values other than 1 as off", async () => {
    vi.stubEnv("YEAR_REVIEW", "true");
    const res = await route.GET(makeIosRequest("/api/ios/year"));
    expect(res.status).toBe(404);
    expect(requireAuth).not.toHaveBeenCalled();
  });
});

describe("GET /api/ios/year", () => {
  it("returns 401 when auth rejects", async () => {
    authShouldReject = true;
    const res = await route.GET(makeIosRequest("/api/ios/year"));
    expect(res.status).toBe(401);
  });

  it("returns an empty review for a year with no data", async () => {
    const res = await route.GET(makeIosRequest("/api/ios/year?y=2019"));
    expect(res.status).toBe(200);
    const body = await res.json();
    expect(body.year).toBe(2019);
    expect(body.current_year).toBe(currentUtcYear());
    expect(body.min_year).toBe(2012);
    expect(body.min_month_days).toBe(5);
    expect(body.has_data).toBe(false);
    expect(body.start).toBe("2019-01-01");
    expect(body.end).toBe("2019-12-31");
    expect(body.days_in_year).toBe(365);
    expect(body.months).toHaveLength(12);
    expect(body.highlights).toEqual([]);
  });

  it("falls back to the current year for an out-of-range or malformed y", async () => {
    for (const y of ["1999", "3000", "abc", "20245"]) {
      const res = await route.GET(makeIosRequest(`/api/ios/year?y=${y}`));
      const body = await res.json();
      expect(body.year).toBe(currentUtcYear());
      expect(body.is_current_year).toBe(true);
    }
  });

  it("aggregates a past year with the web page's analytics", async () => {
    for (let d = 1; d <= 6; d++) {
      const date = `2024-03-0${d}`;
      testDb.seedRecovery(date, { score: 80, hrv: 60 + d, rhr: 50 });
      testDb.seedSleep(date, { light_ms: 4 * 3_600_000, deep_ms: 2 * 3_600_000, rem_ms: 3_600_000 });
      testDb.seedCycle(date, { strain: 10 + d });
    }
    testDb.seedWorkout("w1", "2024-03-02", {
      sport: "Running",
      duration_sec: 3600,
      zone_2_ms: 30 * 60_000,
    });
    testDb.seedWorkout("w2", "2024-03-03", { sport: "Running", duration_sec: 1800 });
    // Outside the requested year — must not leak in.
    testDb.seedRecovery("2025-01-01", { score: 10, hrv: 200, rhr: 40 });

    const res = await route.GET(makeIosRequest("/api/ios/year?y=2024"));
    expect(res.status).toBe(200);
    const body = await res.json();
    expect(body.year).toBe(2024);
    expect(body.days_in_year).toBe(366);
    expect(body.has_data).toBe(true);
    expect(body.days_scored).toBe(6);
    expect(body.averages.recovery).toBe(80);
    expect(body.averages.rhr).toBe(50);
    expect(body.averages.sleep_hours).toBeCloseTo(7);
    expect(body.best_month).toMatchObject({ month: 3, label: "March", scored_days: 6, recovery: 80 });
    expect(body.worst_month).toBeNull();
    expect(body.green_streak).toEqual({ days: 6, start: "2024-03-01", end: "2024-03-06" });
    expect(body.green_days).toBe(6);
    expect(body.highest_strain_day).toEqual({ value: 16, date: "2024-03-06" });
    expect(body.workouts.count).toBe(2);
    expect(body.workouts.minutes).toBe(90);
    expect(body.workouts.zone_minutes).toEqual([0, 30, 0, 0, 0]);
    expect(body.workouts.top_sports).toEqual([{ sport: "Running", count: 2, minutes: 90 }]);
    expect(body.personal_bests.highest_hrv).toEqual({ value: 66, date: "2024-03-06" });
    expect(body.personal_bests.lowest_rhr).toEqual({ value: 50, date: "2024-03-01" });
    expect(body.personal_bests.longest_sleep_hours.value).toBeCloseTo(7);
    expect(body.highlights.length).toBeGreaterThan(0);
  });

  it("does not return another user's rows", async () => {
    const d = testDb.db();
    d.prepare("INSERT OR IGNORE INTO users (id, apple_sub, email) VALUES (?, ?, ?)").run(
      2,
      "other-sub",
      "other@example.com",
    );
    d.prepare("INSERT OR REPLACE INTO recovery (user_id, date, recovery_score, hrv, rhr) VALUES (?, ?, ?, ?, ?)").run(
      2,
      "2024-05-01",
      90,
      80,
      45,
    );
    d.close();
    const res = await route.GET(makeIosRequest("/api/ios/year?y=2024"));
    const body = await res.json();
    expect(body.has_data).toBe(false);
    expect(body.days_scored).toBe(0);
  });
});
