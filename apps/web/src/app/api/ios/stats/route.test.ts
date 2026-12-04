import { afterAll, afterEach, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";
import { initIosTestDb, makeIosRequest } from "../_helpers.test";
import { rmSync } from "node:fs";
import { localToday } from "@/lib/ios/range";
import { shiftDate } from "@/lib/range";

vi.mock("server-only", () => ({}));

vi.mock("@/lib/auth", () => ({
  requireAuth: vi.fn(async () => ({
    user: { id: 1, email: "t@example.com", name: null, apple_sub: "s", timezone: null },
    source: "ios" as const,
  })),
}));

const testDb = initIosTestDb("ios-stats-db");

type RouteModule = typeof import("./route");
let route: RouteModule;

beforeAll(async () => {
  const settings = await import("@/lib/db/settings");
  settings.setSetting("test_bootstrap", "1");
  route = await import("./route");
  testDb.reset();
});

beforeEach(() => testDb.reset());
afterEach(() => {
  delete process.env.GARMIN;
});
afterAll(() => rmSync(testDb.tmpRoot, { recursive: true, force: true }));

const getStats = async (range = "30d") => {
  const res = await route.GET(makeIosRequest(`/api/ios/stats?range=${range}`));
  return { res, body: (await res.json()) as Record<string, unknown> };
};

describe("GET /api/ios/stats — Garmin VO2 max", () => {
  it("flag off: garmin_vo2max absent even with stored estimates", async () => {
    testDb.seedVo2(localToday(), "running", 52.4);
    const { res, body } = await getStats();
    expect(res.status).toBe(200);
    expect(body).not.toHaveProperty("garmin_vo2max");
  });

  it("flag on, nothing stored: garmin_vo2max absent", async () => {
    process.env.GARMIN = "1";
    const { body } = await getStats();
    expect(body).not.toHaveProperty("garmin_vo2max");
  });

  it("flag on: estimates inside the range, oldest first, precise value preferred", async () => {
    process.env.GARMIN = "1";
    const today = localToday();
    testDb.seedVo2(today, "running", 52.4);
    testDb.seedVo2(shiftDate(today, -10), "running", 51.8);
    testDb.seedVo2(shiftDate(today, -10), "cycling", 49.2);
    testDb.seedVo2(shiftDate(today, -200), "running", 40); // outside 30d
    const { body } = await getStats("30d");
    expect(body.garmin_vo2max).toEqual([
      { date: shiftDate(today, -10), sport: "cycling", vo2max: 49.2 },
      { date: shiftDate(today, -10), sport: "running", vo2max: 51.8 },
      { date: today, sport: "running", vo2max: 52.4 },
    ]);
  });

  it("only returns the signed-in user's estimates", async () => {
    process.env.GARMIN = "1";
    testDb.seedVo2(localToday(), "running", 60, 2);
    const { body } = await getStats();
    expect(body).not.toHaveProperty("garmin_vo2max");
  });
});
