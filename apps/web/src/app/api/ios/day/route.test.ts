import { afterAll, afterEach, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";
import { initIosTestDb, makeIosRequest } from "../_helpers.test";
import { rmSync } from "node:fs";
import { addDays, todayInTz } from "@/lib/analytics/dayDetail";

vi.mock("server-only", () => ({}));

const m = vi.hoisted(() => ({ authShouldReject: false, getUserSettings: vi.fn() }));

vi.mock("@/lib/auth", () => ({
  requireAuth: vi.fn(async () => {
    if (m.authShouldReject) throw new Response("Unauthorized", { status: 401 });
    return {
      user: { id: 1, email: "t@example.com", name: null, apple_sub: "s", timezone: null },
      source: "ios" as const,
    };
  }),
}));

// Pass-through spy so the flag-off test can prove no DB read happened.
vi.mock("@/lib/db", async (importOriginal) => {
  const real = await importOriginal<typeof import("@/lib/db")>();
  m.getUserSettings.mockImplementation(real.getUserSettings);
  return { ...real, getUserSettings: m.getUserSettings };
});

const testDb = initIosTestDb("ios-day-db");
type RouteModule = typeof import("./route");
let route: RouteModule;
let auth: typeof import("@/lib/auth");

// No user_settings row in the test DB → the route uses UTC.
const today = () => todayInTz(new Date(), "UTC");

beforeAll(async () => {
  const settings = await import("@/lib/db/settings");
  settings.setSetting("test_bootstrap", "1");
  route = await import("./route");
  auth = await import("@/lib/auth");
  testDb.reset();
});

beforeEach(() => {
  m.authShouldReject = false;
  process.env.DAY_DETAIL = "1";
  testDb.reset();
  vi.clearAllMocks();
});

afterEach(() => {
  delete process.env.DAY_DETAIL;
});

afterAll(() => rmSync(testDb.tmpRoot, { recursive: true, force: true }));

describe("GET /api/ios/day — flag off", () => {
  it.each([undefined, "0", "true", ""])("DAY_DETAIL=%j → 404 before auth or any DB read", async (v) => {
    if (v === undefined) delete process.env.DAY_DETAIL;
    else process.env.DAY_DETAIL = v;
    const res = await route.GET(makeIosRequest(`/api/ios/day?date=${today()}`));
    expect(res.status).toBe(404);
    expect(auth.requireAuth).not.toHaveBeenCalled();
    expect(m.getUserSettings).not.toHaveBeenCalled();
  });
});

describe("GET /api/ios/day — flag on", () => {
  it("returns 401 when auth rejects", async () => {
    m.authShouldReject = true;
    const res = await route.GET(makeIosRequest("/api/ios/day"));
    expect(res.status).toBe(401);
  });

  it.each(["2026-02-30", "nope", "2026-1-01", ""])("invalid date %j → 400, never 404", async (d) => {
    const res = await route.GET(makeIosRequest(`/api/ios/day?date=${d}`));
    expect(res.status).toBe(400);
    expect((await res.json()).error).toMatch(/Invalid date/);
  });

  it("future date → 400", async () => {
    const res = await route.GET(makeIosRequest(`/api/ios/day?date=${addDays(today(), 1)}`));
    expect(res.status).toBe(400);
    expect((await res.json()).error).toMatch(/future/);
  });

  it("no date → today, with an honest empty model", async () => {
    const res = await route.GET(makeIosRequest("/api/ios/day"));
    expect(res.status).toBe(200);
    const body = await res.json();
    expect(body).toMatchObject({
      date: today(),
      today: today(),
      isToday: true,
      nextDate: null,
      prevDate: addDays(today(), -1),
      hasAnyData: false,
      recovery: null,
      sleep: null,
      strain: null,
      workouts: [],
      journal: [],
      naps: { count: 0, totalMs: 0 },
      recap: "Nothing has synced for today yet.",
    });
  });

  it("returns the shared DayDetail model for a seeded day", async () => {
    const day = addDays(today(), -3);
    testDb.seedRecovery(day, { score: 72, hrv: 61, rhr: 52, spo2: 96.5, skin_temp: 33.4 });
    testDb.seedSleep(day, {
      in_bed_ms: 8 * 3_600_000,
      light_ms: 3 * 3_600_000,
      deep_ms: 1.5 * 3_600_000,
      rem_ms: 2 * 3_600_000,
      awake_ms: 1.5 * 3_600_000,
      performance: 88,
      efficiency: 91,
    });
    testDb.seedCycle(day, { strain: 12.34, kilojoule: 10_000, avg_hr: 70, max_hr: 160 });
    testDb.seedWorkout("w-1", day, { sport: "Running", duration_sec: 1800, strain: 9.1, kilojoule: 1500, distance_m: 5000 });

    const res = await route.GET(makeIosRequest(`/api/ios/day?date=${day}`));
    expect(res.status).toBe(200);
    const body = await res.json();
    expect(body.date).toBe(day);
    expect(body.isToday).toBe(false);
    expect(body.nextDate).toBe(addDays(day, 1));
    expect(body.hasAnyData).toBe(true);
    expect(body.recovery).toMatchObject({ score: 72, band: "green", hrv: 61, rhr: 52 });
    expect(body.sleep.asleepMs).toBe(6.5 * 3_600_000);
    expect(body.sleep.stages.map((s: { key: string }) => s.key)).toEqual(["deep", "rem", "light", "awake"]);
    expect(body.strain).toMatchObject({ strain: 12.34, kcal: 2390, avgHr: 70, maxHr: 160 });
    expect(body.workouts).toHaveLength(1);
    expect(body.workouts[0]).toMatchObject({ id: "w-1", sport: "Running", durationSec: 1800, distanceKm: 5 });
    expect(body.recap).toMatch(/^Green recovery at 72%/);
  });

  it("does not return another user's rows", async () => {
    const day = addDays(today(), -1);
    const d = testDb.db();
    d.prepare("INSERT OR IGNORE INTO users (id, apple_sub, email) VALUES (?, ?, ?)").run(2, "other-sub", "o@example.com");
    d.prepare("INSERT OR REPLACE INTO recovery (user_id, date, recovery_score) VALUES (2, ?, 90)").run(day);
    d.close();
    try {
      const res = await route.GET(makeIosRequest(`/api/ios/day?date=${day}`));
      const body = await res.json();
      expect(body.recovery).toBeNull();
      expect(body.hasAnyData).toBe(false);
    } finally {
      const c = testDb.db();
      c.prepare("DELETE FROM recovery WHERE user_id = 2").run();
      c.close();
    }
  });
});
