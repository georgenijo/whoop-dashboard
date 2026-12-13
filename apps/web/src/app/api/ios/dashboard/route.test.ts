import { afterAll, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";
import { initIosTestDb, makeIosRequest } from "../_helpers.test";
import { rmSync } from "node:fs";
import { addDays, todayInTz } from "@/lib/analytics/calendarDate";

vi.mock("server-only", () => ({}));

// after() only works inside a Next request scope; capture callbacks so tests
// decide whether and when the scheduled generation runs.
const scheduled = vi.hoisted(() => [] as Array<() => unknown>);
vi.mock("next/server", async (importOriginal) => {
  const actual = await importOriginal<typeof import("next/server")>();
  return { ...actual, after: (fn: () => unknown) => { scheduled.push(fn); } };
});
const sdk = vi.hoisted(() => ({ create: vi.fn() }));
vi.mock("@anthropic-ai/sdk", () => ({
  default: class { messages = { create: sdk.create }; },
}));
vi.mock("@/lib/coach/model-resolution", () => ({
  resolveCatalogModel: vi.fn(async () => ({ model: "test-model", option: null })),
}));
let apiKey: string | null = "test-key";
vi.mock("@/lib/coach/api-key", () => ({
  resolveApiKeyForUser: vi.fn(() => {
    if (apiKey === null) throw new Error("no key");
    return { key: apiKey, origin: "user" as const };
  }),
}));

// Mock state — outer-scope mutability so the suite can flip auth on/off
// without re-importing the module.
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

const testDb = initIosTestDb("ios-dashboard-db");

type RouteModule = typeof import("./route");
let route: RouteModule;

beforeAll(async () => {
  // Force schema bootstrap by writing through openWrite() via settings.
  const settings = await import("@/lib/db/settings");
  settings.setSetting("test_bootstrap", "1");
  route = await import("./route");
  testDb.reset();
});

beforeEach(() => {
  authShouldReject = false;
  apiKey = "test-key";
  scheduled.length = 0;
  sdk.create.mockReset();
  testDb.reset();
  const d = testDb.db();
  try {
    d.prepare("DELETE FROM insights WHERE user_id = 1").run();
    d.prepare("DELETE FROM ai_generation_state WHERE user_id = 1").run();
    d.prepare("DELETE FROM app_settings WHERE key LIKE '%generation%'").run();
  } finally {
    d.close();
  }
});

afterAll(() => {
  rmSync(testDb.tmpRoot, { recursive: true, force: true });
});

describe("GET /api/ios/dashboard", () => {
  it("returns 200 with the expected shape on a seeded DB", async () => {
    testDb.seedRecovery("2026-05-10", { score: 75, hrv: 60, rhr: 50, spo2: 97 });
    testDb.seedRecovery("2026-05-09", { score: 70, hrv: 55, rhr: 52, spo2: 96 });
    testDb.seedCycle("2026-05-10", { strain: 12.5 });
    testDb.seedSleep("2026-05-09", { in_bed_ms: 8 * 3_600_000, performance: 90 });

    const res = await route.GET(makeIosRequest("/api/ios/dashboard?range=30d"));
    expect(res.status).toBe(200);
    const body = (await res.json()) as Record<string, unknown>;

    expect(body.data_date).toBe("2026-05-10");
    expect(body.sleep_date).toBe("2026-05-09");
    expect(body).toHaveProperty("is_fallback");
    expect(body).toHaveProperty("recovery_hero");
    expect(body).toHaveProperty("kpi");
    expect(body).toHaveProperty("prs");
    expect(body).toHaveProperty("recovery_trend");

    const kpi = body.kpi as unknown[];
    expect(kpi).toHaveLength(7);

    const hero = body.recovery_hero as Record<string, unknown>;
    expect(hero.score).toBe(75);
    expect(hero.hrv_ms).toBe(60);
    expect(hero.rhr_bpm).toBe(50);
    // A Whoop score carries no note.
    expect(hero.score_note).toBeNull();
  });

  it("notes a recovery score Coach calculated from Apple Health", async () => {
    const d = testDb.db();
    try {
      d.prepare("INSERT OR REPLACE INTO user_settings (user_id, primary_device, updated_at) VALUES (1, 'apple_health', datetime('now'))").run();
      d.prepare("INSERT INTO apple_recovery (user_id, date, recovery_score, hrv, rhr) VALUES (1, '2026-05-10', 62, 48, 55)").run();
    } finally {
      d.close();
    }
    try {
      const body = (await (await route.GET(makeIosRequest("/api/ios/dashboard?range=30d"))).json()) as Record<string, unknown>;
      const hero = body.recovery_hero as Record<string, unknown>;
      expect(hero.score).toBe(62);
      expect(hero.score_note).toBe("Calculated by Coach from Apple Health.");
    } finally {
      const c = testDb.db();
      try {
        c.prepare("DELETE FROM apple_recovery WHERE user_id = 1").run();
        c.prepare("DELETE FROM user_settings WHERE user_id = 1").run();
      } finally {
        c.close();
      }
    }
  });

  it("notes a recovery score Coach calculated from Garmin", async () => {
    const d = testDb.db();
    try {
      d.prepare("INSERT OR REPLACE INTO user_settings (user_id, primary_device, updated_at) VALUES (1, 'garmin', datetime('now'))").run();
      d.prepare("INSERT INTO garmin_recovery (user_id, date, recovery_score, hrv, rhr) VALUES (1, '2026-05-10', 58, 52, 54)").run();
    } finally {
      d.close();
    }
    try {
      const body = (await (await route.GET(makeIosRequest("/api/ios/dashboard?range=30d"))).json()) as Record<string, unknown>;
      const hero = body.recovery_hero as Record<string, unknown>;
      expect(hero.score).toBe(58);
      expect(hero.score_note).toBe("Calculated by Coach from Garmin.");
    } finally {
      const c = testDb.db();
      try {
        c.prepare("DELETE FROM garmin_recovery WHERE user_id = 1").run();
        c.prepare("DELETE FROM user_settings WHERE user_id = 1").run();
      } finally {
        c.close();
      }
    }
  });

  it("returns 401 when auth rejects", async () => {
    authShouldReject = true;
    const res = await route.GET(makeIosRequest("/api/ios/dashboard?range=30d"));
    expect(res.status).toBe(401);
  });

  it("returns 400 on invalid range", async () => {
    const res = await route.GET(makeIosRequest("/api/ios/dashboard?range=bogus"));
    expect(res.status).toBe(400);
    const body = (await res.json()) as Record<string, unknown>;
    expect(body.error).toMatch(/range/i);
  });

  it("returns null/empty fields on empty DB", async () => {
    const res = await route.GET(makeIosRequest("/api/ios/dashboard?range=30d"));
    expect(res.status).toBe(200);
    const body = (await res.json()) as Record<string, unknown>;

    expect(body.data_date).toBeNull();
    expect(body.is_fallback).toBe(false);
    const hero = body.recovery_hero as Record<string, unknown>;
    expect(hero.score).toBeNull();
    expect(hero.hrv_ms).toBeNull();
    expect(body.ai_insight).toBeNull();
    expect(body.recovery_trend).toEqual([]);
    const kpi = body.kpi as Array<Record<string, unknown>>;
    expect(kpi).toHaveLength(7);
    for (const t of kpi) {
      expect(t.value).toBeNull();
      expect(t.delta).toBeNull();
    }
    const prs = body.prs as Record<string, unknown>;
    expect(prs.best_hrv).toBeNull();
    expect(prs.lowest_rhr).toBeNull();
  });

  describe("today's workouts", () => {
    const get = async () =>
      (await (await route.GET(makeIosRequest("/api/ios/dashboard?range=30d"))).json()) as {
        today: { date: string; workouts: Array<Record<string, unknown>> };
        [k: string]: unknown;
      };
    // No user_settings row in the test DB → the route dates "today" in UTC.
    const today = () => todayInTz(new Date(), "UTC");

    it("includes today's workouts newest first, in the /api/ios/strain shape", async () => {
      testDb.seedWorkout("early", today(), {
        sport: "Running", duration_sec: 1800, avg_hr: 150, max_hr: 175, strain: 9.5, distance_m: 5000,
        raw: JSON.stringify({ start: "2026-05-10T06:00:00.000Z" }),
      });
      testDb.seedWorkout("late", today(), {
        sport: "Cycling", duration_sec: 3600, strain: 11,
        raw: JSON.stringify({ start: "2026-05-10T18:00:00.000Z" }),
      });
      const body = await get();
      expect(body.today.date).toBe(today());
      expect(body.today.workouts.map((w) => w.id)).toEqual(["late", "early"]);
      expect(body.today.workouts[1]).toEqual({
        id: "early",
        sport: "Running",
        start_time_iso: "2026-05-10T06:00:00.000Z",
        duration_sec: 1800,
        distance_m: 5000,
        avg_hr: 150,
        max_hr: 175,
        strain: 9.5,
      });
    });

    it("excludes yesterday's workouts", async () => {
      testDb.seedWorkout("yday", addDays(today(), -1), { sport: "Running" });
      testDb.seedWorkout("now", today(), { sport: "Yoga" });
      const body = await get();
      expect(body.today.workouts.map((w) => w.id)).toEqual(["now"]);
    });

    it("excludes another user's workouts", async () => {
      const d = testDb.db();
      try {
        d.prepare("INSERT OR IGNORE INTO users (id, timezone) VALUES (2, 'UTC')").run();
        d.prepare("INSERT INTO workouts (user_id, id, date, sport) VALUES (2, 'theirs', ?, 'Running')").run(today());
      } finally {
        d.close();
      }
      try {
        testDb.seedWorkout("mine", today(), { sport: "Yoga" });
        const body = await get();
        expect(body.today.workouts.map((w) => w.id)).toEqual(["mine"]);
      } finally {
        const c = testDb.db();
        try { c.prepare("DELETE FROM workouts WHERE user_id = 2").run(); } finally { c.close(); }
      }
    });

    it("returns an empty array when there are none", async () => {
      const body = await get();
      expect(body.today).toEqual({ date: today(), workouts: [] });
    });

    it("dates today in the user's saved timezone, not the server's", async () => {
      const { upsertUserSettings } = await import("@/lib/db/user_settings");
      const tz = "Pacific/Kiritimati"; // UTC+14: ahead of UTC for 14 hours a day
      const local = todayInTz(new Date(), tz);
      upsertUserSettings({ user_id: 1, tz });
      try {
        testDb.seedWorkout("local", local, { sport: "Running" });
        const body = await get();
        expect(body.today.date).toBe(local);
        expect(body.today.workouts.map((w) => w.id)).toEqual(["local"]);
      } finally {
        const c = testDb.db();
        try { c.prepare("DELETE FROM user_settings WHERE user_id = 1").run(); } finally { c.close(); }
      }
    });

    it("opens only readings through the account day when a travelling phone has synced tomorrow", async () => {
      const { upsertUserSettings } = await import("@/lib/db/user_settings");
      upsertUserSettings({ user_id: 1, tz: "America/New_York" });
      vi.useFakeTimers({ toFake: ["Date"] });
      vi.setSystemTime(new Date("2026-12-13T02:00:00Z"));
      try {
        for (const [day, n] of [["2026-12-12", 7], ["2026-12-13", 9]] as const) {
          testDb.seedRecovery(day, { score: n * 10, hrv: n * 5, rhr: 60, spo2: 96 });
          testDb.seedSleep(day, { in_bed_ms: n * 3_600_000, performance: n * 10 });
          testDb.seedCycle(day, { strain: n });
          testDb.seedSteps(day, n * 1000);
        }
        const body = await get();
        expect(body).toMatchObject({
          data_date: "2026-12-12", sleep_date: "2026-12-12", is_fallback: false,
          recovery_hero: { score: 70 }, recovery_trend: [{ date: "2026-12-12", raw: 70 }],
          kpi: expect.arrayContaining([
            expect.objectContaining({ key: "sleep", value: 7 }),
            expect.objectContaining({ key: "steps", value: 7000 }),
            expect.objectContaining({ key: "strain", value: 7 }),
          ]),
        });
        vi.setSystemTime(new Date("2026-12-13T05:01:00Z"));
        expect(await get()).toMatchObject({ data_date: "2026-12-13", sleep_date: "2026-12-13" });
      } finally {
        vi.useRealTimers();
        const db = testDb.db();
        try { db.prepare("DELETE FROM user_settings WHERE user_id = 1").run(); } finally { db.close(); }
      }
    });

    it("leaves the existing fields unchanged", async () => {
      testDb.seedRecovery("2026-05-10", { score: 75, hrv: 60, rhr: 50, spo2: 97 });
      const body = await get();
      expect(Object.keys(body).sort()).toEqual([
        "ai_insight", "brief", "data_date", "insight_error", "insight_refreshing", "is_fallback",
        "kpi", "prs", "recovery_hero", "recovery_trend", "sleep_date", "today",
      ]);
      expect(body.data_date).toBe("2026-05-10");
      expect((body.recovery_hero as Record<string, unknown>).score).toBe(75);
    });
  });

  describe("today brief", () => {
    type Brief = {
      sleep_need_hours: number | null;
      hrv_avg_30d: number | null;
      rhr_avg_30d: number | null;
      yesterday: {
        date: string;
        strain: number | null;
        hardest_since: string | null;
        hardest_on_record: boolean;
        steps: number | null;
        workouts: Array<Record<string, unknown>>;
      };
      steps_today: number | null;
    };
    const get = async () =>
      ((await (await route.GET(makeIosRequest("/api/ios/dashboard?range=30d"))).json()) as { brief: Brief }).brief;
    const today = () => todayInTz(new Date(), "UTC");
    const ago = (n: number) => addDays(today(), -n);

    it("is all unknowns on an empty DB", async () => {
      expect(await get()).toEqual({
        sleep_need_hours: null,
        hrv_avg_30d: null,
        rhr_avg_30d: null,
        yesterday: {
          date: ago(1), strain: null, hardest_since: null, hardest_on_record: false, steps: null, workouts: [],
        },
        steps_today: null,
      });
    });

    it("reports sleep need and 30-day HRV and RHR averages", async () => {
      testDb.seedSleep(ago(0), { in_bed_ms: 6 * 3_600_000 });
      const d = testDb.db();
      try {
        d.prepare("UPDATE sleep SET sleep_need_ms = ? WHERE user_id = 1").run(Math.round(8.5 * 3_600_000));
      } finally {
        d.close();
      }
      testDb.seedRecovery(ago(0), { score: 50, hrv: 40, rhr: 60 });
      testDb.seedRecovery(ago(1), { score: 60, hrv: 50, rhr: 56 });
      const brief = await get();
      expect(brief.sleep_need_hours).toBeCloseTo(8.5, 5);
      expect(brief.hrv_avg_30d).toBeCloseTo(45, 5);
      expect(brief.rhr_avg_30d).toBeCloseTo(58, 5);
    });

    it("reports yesterday's strain, steps, workouts and today's steps so far", async () => {
      testDb.seedCycle(ago(1), { strain: 14.2 });
      testDb.seedSteps(ago(1), 9100);
      testDb.seedSteps(today(), 650);
      testDb.seedWorkout("y1", ago(1), { sport: "Running", duration_sec: 1800, distance_m: 5000 });
      const brief = await get();
      expect(brief.yesterday.strain).toBe(14.2);
      expect(brief.yesterday.steps).toBe(9100);
      expect(brief.steps_today).toBe(650);
      expect(brief.yesterday.workouts).toEqual([{ sport: "Running", distance_m: 5000, duration_sec: 1800 }]);
    });

    it("names the last day that was at least as hard", async () => {
      testDb.seedCycle(ago(1), { strain: 15 });
      testDb.seedCycle(ago(20), { strain: 16 });
      testDb.seedCycle(ago(10), { strain: 9 });
      const brief = await get();
      expect(brief.yesterday.hardest_since).toBe(ago(20));
      expect(brief.yesterday.hardest_on_record).toBe(false);
    });

    it("calls the day a record only with enough history behind it", async () => {
      testDb.seedCycle(ago(1), { strain: 15 });
      for (let i = 2; i < 6; i++) testDb.seedCycle(ago(i), { strain: 8 });
      expect((await get()).yesterday.hardest_on_record).toBe(false);
      for (let i = 6; i < 20; i++) testDb.seedCycle(ago(i), { strain: 8 });
      const brief = await get();
      expect(brief.yesterday.hardest_since).toBeNull();
      expect(brief.yesterday.hardest_on_record).toBe(true);
    });

    it("never reads another user's rows", async () => {
      const d = testDb.db();
      try {
        d.prepare("INSERT OR IGNORE INTO users (id, timezone) VALUES (2, 'UTC')").run();
        d.prepare("INSERT INTO cycles (user_id, date, strain) VALUES (2, ?, 21)").run(ago(5));
        d.prepare("INSERT INTO daily_steps (user_id, date, steps, source, updated_at) VALUES (2, ?, 99999, 'apple_health', datetime('now'))").run(ago(1));
      } finally {
        d.close();
      }
      try {
        testDb.seedCycle(ago(1), { strain: 12 });
        const brief = await get();
        expect(brief.yesterday.hardest_since).toBeNull();
        expect(brief.yesterday.steps).toBeNull();
      } finally {
        const c = testDb.db();
        try {
          c.prepare("DELETE FROM cycles WHERE user_id = 2").run();
          c.prepare("DELETE FROM daily_steps WHERE user_id = 2").run();
        } finally { c.close(); }
      }
    });
  });

  describe("daily brief generation", () => {
    const get = async () =>
      (await (await route.GET(makeIosRequest("/api/ios/dashboard?range=30d"))).json()) as Record<string, unknown>;
    const seedData = () => testDb.seedRecovery("2026-05-10", { score: 75, hrv: 60, rhr: 50, spo2: 97 });

    it("schedules generation once when stale and reports refreshing without waiting for the model", async () => {
      seedData();
      sdk.create.mockReturnValue(new Promise(() => {})); // never settles
      const body = await get();
      expect(body.insight_refreshing).toBe(true);
      expect(body.insight_error).toBeNull();
      expect(body.ai_insight).toBeNull();
      expect(scheduled).toHaveLength(1);
      expect(sdk.create).not.toHaveBeenCalled();
    });

    it("schedules nothing and reports not refreshing when the brief is fresh", async () => {
      seedData();
      const { saveInsight } = await import("@/lib/db/summary");
      const { insightToday } = await import("@/lib/insights");
      saveInsight(1, insightToday(1), "Fresh brief");
      const body = await get();
      expect(body.insight_refreshing).toBe(false);
      expect(body.insight_error).toBeNull();
      expect(body.ai_insight).toMatchObject({ text: "Fresh brief", is_stale: false });
      expect(scheduled).toHaveLength(0);
    });

    it("does not schedule a second generation while the lock is held, and still reports refreshing", async () => {
      seedData();
      sdk.create.mockReturnValue(new Promise(() => {}));
      expect((await get()).insight_refreshing).toBe(true);
      const second = await get();
      expect(second.insight_refreshing).toBe(true);
      expect(scheduled).toHaveLength(1);
    });

    it("honors backoff after a failed generation and exposes the error class", async () => {
      seedData();
      sdk.create.mockRejectedValue(new Error("provider unavailable"));
      expect((await get()).insight_refreshing).toBe(true);
      await scheduled[0]();
      for (let i = 0; i < 5; i++) {
        const body = await get();
        expect(body.insight_refreshing).toBe(false);
        expect(body.insight_error).toBe("provider_error");
      }
      expect(scheduled).toHaveLength(1);
      expect(sdk.create).toHaveBeenCalledTimes(1);
    });

    it("persists a visible no_key failure instead of throwing", async () => {
      seedData();
      apiKey = null;
      const res = await route.GET(makeIosRequest("/api/ios/dashboard?range=30d"));
      expect(res.status).toBe(200);
      const body = (await res.json()) as Record<string, unknown>;
      expect(body.insight_refreshing).toBe(false);
      expect(body.insight_error).toBe("no_key");
      expect(scheduled).toHaveLength(0);
      expect(sdk.create).not.toHaveBeenCalled();
    });

    it("reports no refresh and no error on an empty DB", async () => {
      const body = await get();
      expect(body.insight_refreshing).toBe(false);
      expect(body.insight_error).toBeNull();
      expect(scheduled).toHaveLength(0);
    });
  });
});
