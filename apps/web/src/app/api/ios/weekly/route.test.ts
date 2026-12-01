import { afterAll, afterEach, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";
import { initIosTestDb, makeIosRequest } from "../_helpers.test";
import { rmSync } from "node:fs";
import { localToday } from "@/lib/date";
import { shiftDate } from "@/lib/range";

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

const testDb = initIosTestDb("ios-weekly-db");
type RouteModule = typeof import("./route");
let route: RouteModule;

beforeAll(async () => {
  const settings = await import("@/lib/db/settings");
  settings.setSetting("test_bootstrap", "1");
  route = await import("./route");
  testDb.reset();
});

beforeEach(() => {
  auth.reject = false;
  auth.calls = 0;
  testDb.reset();
  vi.stubEnv("WEEKLY_REVIEW", "1");
});

afterEach(() => vi.unstubAllEnvs());

afterAll(() => rmSync(testDb.tmpRoot, { recursive: true, force: true }));

const req = () => makeIosRequest("/api/ios/weekly");

describe("GET /api/ios/weekly", () => {
  it.each([undefined, "", "0", "true"])("404s with WEEKLY_REVIEW=%s before auth", async (v) => {
    vi.stubEnv("WEEKLY_REVIEW", v as string);
    const res = await route.GET(req());
    expect(res.status).toBe(404);
    expect(auth.calls).toBe(0);
  });

  it("returns 401 when auth rejects", async () => {
    auth.reject = true;
    const res = await route.GET(req());
    expect(res.status).toBe(401);
  });

  it("returns an empty review when there is no data", async () => {
    const res = await route.GET(req());
    expect(res.status).toBe(200);
    const body = await res.json();
    const today = localToday();
    expect(body.current).toEqual({ start: shiftDate(today, -6), end: today });
    expect(body.previous).toEqual({ start: shiftDate(today, -13), end: shiftDate(today, -7) });
    expect(body.empty).toBe(true);
    expect(body.comparable).toBe(false);
    expect(body.min_scored_days).toBe(4);
    expect(body.highlights).toEqual([]);
    expect(body.metrics).toHaveLength(7);
    expect(body.best_recovery).toBeNull();
    expect(body.consistency).toBeNull();
    expect(body.workouts).toEqual({ count: 0, total_min: 0, zone2_min: null });
  });

  it("compares both weeks using the shared analytics", async () => {
    const today = localToday();
    for (let i = 0; i < 7; i++) {
      testDb.seedRecovery(shiftDate(today, -i), { score: 70 + i, hrv: 60, rhr: 50 });
      testDb.seedRecovery(shiftDate(today, -7 - i), { score: 50, hrv: 50, rhr: 52 });
      testDb.seedSleep(shiftDate(today, -i), {
        light_ms: 3 * 3_600_000,
        deep_ms: 1.5 * 3_600_000,
        rem_ms: 1.5 * 3_600_000,
        performance: 80,
        efficiency: 90,
      });
    }
    testDb.seedWorkout("w1", today, { duration_sec: 3600, zone_2_ms: 20 * 60_000 });
    const res = await route.GET(req());
    const body = await res.json();
    expect(body.comparable).toBe(true);
    expect(body.empty).toBe(false);
    expect(body.current_scored_days).toBe(7);
    expect(body.previous_scored_days).toBe(7);
    const rec = body.metrics.find((m: { key: string }) => m.key === "recovery");
    expect(rec).toMatchObject({
      current: 73,
      previous: 50,
      delta: 23,
      direction: "up",
      tone: "good",
      current_n: 7,
      previous_n: 7,
    });
    const rhr = body.metrics.find((m: { key: string }) => m.key === "rhr");
    expect(rhr).toMatchObject({ direction: "down", tone: "good" });
    expect(body.best_recovery).toEqual({ date: shiftDate(today, -6), value: 76 });
    expect(body.worst_recovery).toEqual({ date: today, value: 70 });
    expect(body.short_nights).toBe(7);
    expect(body.sleep_nights).toBe(7);
    expect(body.workouts).toEqual({ count: 1, total_min: 60, zone2_min: 20 });
    expect(body.highlights[0]).toBe("HRV is up 10 ms vs last week");
  });

  it("does not read another user's rows", async () => {
    const today = localToday();
    const d = testDb.db();
    d.prepare("INSERT OR IGNORE INTO users (id, apple_sub, email) VALUES (?, ?, ?)").run(
      2,
      "other-sub",
      "other@example.com",
    );
    d.prepare(
      "INSERT OR REPLACE INTO recovery (user_id, date, recovery_score) VALUES (?, ?, ?)",
    ).run(2, today, 88);
    d.close();
    const res = await route.GET(req());
    const body = await res.json();
    expect(body.empty).toBe(true);
    expect(body.best_recovery).toBeNull();
  });
});
