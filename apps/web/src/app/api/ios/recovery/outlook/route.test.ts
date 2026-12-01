import { afterAll, afterEach, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";
import { initIosTestDb, makeIosRequest } from "../../_helpers.test";
import { rmSync } from "node:fs";
import { localToday } from "@/lib/date";
import { shiftDate } from "@/lib/range";

vi.mock("server-only", () => ({}));

let authShouldReject = false;
vi.mock("@/lib/auth", () => ({
  requireAuth: vi.fn(async () => {
    if (authShouldReject) {
      throw new Response("Unauthorized", { status: 401 });
    }
    return {
      user: { id: 1, email: "t@example.com", name: null, apple_sub: "s", timezone: null },
      source: "ios" as const,
    };
  }),
}));

// Pass-through spies so the flag-off test can assert no domain read happens.
vi.mock("@/lib/db", async (importOriginal) => {
  const actual = await importOriginal<typeof import("@/lib/db")>();
  return {
    ...actual,
    getRecoveryRange: vi.fn(actual.getRecoveryRange),
    getSleepRange: vi.fn(actual.getSleepRange),
    getStrainRange: vi.fn(actual.getStrainRange),
  };
});

const testDb = initIosTestDb("ios-recovery-outlook-db");

type RouteModule = typeof import("./route");
let route: RouteModule;
let dbMod: typeof import("@/lib/db");

beforeAll(async () => {
  const settings = await import("@/lib/db/settings");
  settings.setSetting("test_bootstrap", "1");
  dbMod = await import("@/lib/db");
  route = await import("./route");
  testDb.reset();
});

beforeEach(() => {
  authShouldReject = false;
  testDb.reset();
  vi.mocked(dbMod.getRecoveryRange).mockClear();
  vi.mocked(dbMod.getSleepRange).mockClear();
  vi.mocked(dbMod.getStrainRange).mockClear();
});

afterEach(() => {
  vi.unstubAllEnvs();
});

afterAll(() => {
  rmSync(testDb.tmpRoot, { recursive: true, force: true });
});

const URL = "/api/ios/recovery/outlook";

describe("GET /api/ios/recovery/outlook", () => {
  it("flag off: reports disabled and reads nothing", async () => {
    vi.stubEnv("RECOVERY_OUTLOOK", "");
    testDb.seedRecovery(localToday(), { score: 70 });
    const res = await route.GET(makeIosRequest(URL));
    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({ enabled: false, outlook: null });
    expect(dbMod.getRecoveryRange).not.toHaveBeenCalled();
    expect(dbMod.getSleepRange).not.toHaveBeenCalled();
    expect(dbMod.getStrainRange).not.toHaveBeenCalled();
  });

  it("flag on with too little history: insufficient", async () => {
    vi.stubEnv("RECOVERY_OUTLOOK", "1");
    const today = localToday();
    for (let i = 0; i < 5; i++) testDb.seedRecovery(shiftDate(today, -i), { score: 60 });
    const res = await route.GET(makeIosRequest(URL));
    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({
      enabled: true,
      outlook: { status: "insufficient", scoredDays: 5, minDays: 14 },
    });
  });

  it("flag on with history: ok outlook with headline, three scenarios and 90-day window", async () => {
    vi.stubEnv("RECOVERY_OUTLOOK", "1");
    const today = localToday();
    // 40 days of paired data; one row older than the 90-day lookback must be ignored.
    testDb.seedRecovery(shiftDate(today, -120), { score: 1 });
    for (let i = 0; i < 40; i++) {
      const d = shiftDate(today, -i);
      testDb.seedRecovery(d, { score: 40 + (i % 5) * 10 });
      testDb.seedSleep(d, {
        performance: 60 + (i % 4) * 10,
        light_ms: 4 * 3_600_000 + (i % 3) * 1_800_000,
        deep_ms: 3_600_000,
        rem_ms: 3_600_000,
      });
      testDb.seedCycle(shiftDate(d, -1), { strain: 8 + (i % 6) });
    }
    testDb.seedCycle(today, { strain: 11.2 });

    const res = await route.GET(makeIosRequest(URL));
    expect(res.status).toBe(200);
    const body = (await res.json()) as { enabled: boolean; outlook: Record<string, unknown> };
    expect(body.enabled).toBe(true);
    const o = body.outlook;
    expect(o.status).toBe("ok");
    expect(o.today).toBe(today);
    expect(o.targetDate).toBe(shiftDate(today, 1));
    expect(o.todayStrain).toBe(11.2);
    expect(o.strainBucket).toBe("moderate");
    expect(o.scoredDays).toBe(40);
    expect(o.start).toBe(shiftDate(today, -39));
    expect(o.end).toBe(today);
    const headline = o.headline as Record<string, unknown>;
    for (const k of ["low", "high", "median", "n", "basis", "confidence"]) {
      expect(headline).toHaveProperty(k);
    }
    const scenarios = o.scenarios as { sleep: string; label: string }[];
    expect(scenarios.map((s) => s.sleep)).toEqual(["short", "fair", "met"]);
    expect(Array.isArray(o.levers)).toBe(true);
    // Fixed lookback: the recovery read starts 89 days ago, cycles one day earlier.
    expect(dbMod.getRecoveryRange).toHaveBeenCalledWith(1, shiftDate(today, -89), today);
    expect(dbMod.getStrainRange).toHaveBeenCalledWith(1, shiftDate(today, -90), today);
  });

  it("returns 401 when auth rejects", async () => {
    vi.stubEnv("RECOVERY_OUTLOOK", "1");
    authShouldReject = true;
    const res = await route.GET(makeIosRequest(URL));
    expect(res.status).toBe(401);
  });
});
