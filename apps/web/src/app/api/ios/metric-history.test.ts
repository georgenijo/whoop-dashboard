import { rmSync } from "node:fs";
import { afterAll, afterEach, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";
import { initIosTestDb, makeIosRequest } from "./_helpers.test";
import { localToday } from "@/lib/ios/range";

vi.mock("server-only", () => ({}));
vi.mock("@/lib/auth", () => ({
  requireAuth: async () => ({
    user: { id: 1, timezone: "America/New_York" },
    source: "ios",
  }),
}));

const testDb = initIosTestDb("ios-metric-history");
const metricCases = [
  ["recovery", "recovery_trend", "recovery", 70],
  ["sleep", "duration_trend", "sleep", 7],
  ["strain", "strain_trend", "strain", 7],
  ["steps", "steps_trend", "steps", 7000],
] as const;
type Metric = (typeof metricCases)[number][0];
type Handler = (request: Request) => Promise<Response>;
let routes: Record<Metric, Handler>;

beforeAll(async () => {
  const { setSetting } = await import("@/lib/db/settings");
  setSetting("test_bootstrap", "1");
  routes = {
    recovery: (await import("./recovery/route")).GET,
    sleep: (await import("./sleep/route")).GET,
    strain: (await import("./strain/route")).GET,
    steps: (await import("./steps/route")).GET,
  };
});

beforeEach(async () => {
  testDb.reset();
  const { upsertUserSettings } = await import("@/lib/db/user_settings");
  vi.useFakeTimers({ toFake: ["Date"] });
  vi.setSystemTime(new Date("2026-01-01T02:00:00Z"));
  const db = testDb.db();
  try {
    db.prepare("DELETE FROM user_settings WHERE user_id = 1").run();
    db.prepare("UPDATE users SET timezone = 'America/New_York' WHERE id = 1").run();
  } finally {
    db.close();
  }
  upsertUserSettings({ user_id: 1, tz: "America/New_York" });
});

afterEach(() => vi.useRealTimers());
afterAll(() => rmSync(testDb.tmpRoot, { recursive: true, force: true }));

function get(metric: Metric, query = "") {
  return routes[metric](makeIosRequest(`/api/ios/${metric}${query}`));
}

function seedMetrics(day: string, value: number) {
  testDb.seedRecovery(day, { score: value * 10, hrv: value * 5, rhr: 60 - value, spo2: 90 + value / 2 });
  testDb.seedSleep(day, { in_bed_ms: value * 3_600_000, performance: value * 10 });
  testDb.seedCycle(day, { strain: value, kilojoule: value * 100, avg_hr: 80 + value });
  testDb.seedSteps(day, value * 1000);
}

describe("iOS daily metric history", () => {
  it.each(metricCases)("bounds %s data and KPIs to the selected inclusive window", async (metric, series, kpi, value) => {
    seedMetrics("2024-02-22", 2);
    seedMetrics("2024-02-23", 3);
    seedMetrics("2024-02-29", 7);
    seedMetrics("2024-03-01", 9);
    testDb.seedSleep("2024-02-29", { in_bed_ms: 15 * 3_600_000, nap: 1 });
    testDb.seedWorkout("before-cutoff", "2024-02-29", { sport: "Running", duration_sec: 1300, kilojoule: 700 });
    testDb.seedWorkout("after-cutoff", "2024-03-01", { sport: "Running", duration_sec: 700, kilojoule: 900 });

    const response = await get(metric, "?range=7d&end=2024-02-29");
    expect(response.status).toBe(200);
    const body = await response.json();
    expect(body.account_today).toBe("2025-12-31");
    expect(body.range_label).toBe("7 days");
    expect(body[series].map((point: { date: string }) => point.date)).toEqual(["2024-02-23", "2024-02-29"]);
    expect(body.kpi).toContainEqual(expect.objectContaining({ key: kpi, value }));
    if (metric === "recovery") {
      expect(body.spo2_trend.best).toBe(93.5);
    } else if (metric === "sleep") {
      expect(body.latest_sleep.date).toBe("2024-02-29");
    } else if (metric === "strain") {
      expect(body.today).toMatchObject({ date: "2024-02-29", total_kilojoule: 700, workout_count: 1 });
      expect(body.today.workouts).toEqual([expect.objectContaining({ id: "before-cutoff" })]);
    } else {
      expect(body.today).toEqual({ date: "2024-02-29", steps: 7000, vs_7d_avg: 5000 });
    }
  });

  it.each(metricCases)("rejects bad %s end dates and honours the account's year rollover", async (metric, series) => {
    for (const end of ["", "tomorrow", "2025-2-01", "2025-02-29", "2025-12-31T00:00:00Z", "2026-01-01"]) {
      const response = await get(metric, `?end=${encodeURIComponent(end)}`);
      expect(response.status).toBe(400);
    }

    seedMetrics("2025-12-31", 7);
    seedMetrics("2026-01-01", 9);
    const response = await get(metric, "?end=today");
    expect(response.status).toBe(200);
    const body = await response.json();
    expect(body.account_today).toBe("2025-12-31");
    expect(body[series]).toEqual([expect.objectContaining({ date: "2025-12-31" })]);

    const defaultResponse = await get(metric);
    expect(defaultResponse.status).toBe(200);
    expect((await defaultResponse.json())[series].at(-1)).toMatchObject({ date: localToday() });
  });

  it("gives the saved time zone precedence at a DST boundary", async () => {
    const { upsertUserSettings } = await import("@/lib/db/user_settings");
    upsertUserSettings({ user_id: 1, tz: "Europe/London" });
    vi.setSystemTime(new Date("2026-03-29T23:30:00Z"));

    const response = await get("steps", "?end=today");
    expect(response.status).toBe(200);
    expect(await response.json()).toMatchObject({
      account_today: "2026-03-30",
      today: { date: "2026-03-30" },
    });
    expect((await get("steps", "?end=2026-03-30")).status).toBe(200);
    expect((await get("steps", "?end=2026-03-31")).status).toBe(400);
  });

  it("accepts the same UTC day as Today when onboarding has no timezone", async () => {
    const db = testDb.db();
    try {
      db.prepare("DELETE FROM user_settings WHERE user_id = 1").run();
    } finally {
      db.close();
    }
    const calendar = await import("./calendar/route");
    const response = await calendar.GET(makeIosRequest("/api/ios/calendar"));
    const { today } = await response.json();
    expect(today).toBe("2026-01-01");
    expect((await get("sleep", `?end=${today}`)).status).toBe(200);
    const activity = await get("steps", "?end=today&source=activity");
    expect((await activity.json()).account_today).toBe("2025-12-31");
  });

  it("keeps Activity's per-day WHOOP sum distinct from Today's Apple Health steps", async () => {
    const { upsertWhoopCycleSteps } = await import("@/lib/whoop/upsert");
    const day = "2025-12-28";
    testDb.seedSteps(day, 4321);
    for (const [id, hour, steps] of [[51, 10, 2000], [52, 17, 3000]]) {
      upsertWhoopCycleSteps({
        id, start: `${day}T${hour}:00:00Z`, created_at: `${day}T${hour}:00:00Z`, step_count: steps, score_state: "SCORED",
      }, 1, "UTC");
    }
    try {
      const body = await (await get("steps", `?end=${day}&source=activity`)).json();
      expect(body.steps_trend).toEqual([expect.objectContaining({ date: day, raw: 5000 })]);
      expect(body.today.steps).toBe(5000);
      expect(body.kpi).toContainEqual(expect.objectContaining({ key: "steps", value: 5000 }));
      expect((await (await get("steps", `?end=${day}`)).json()).today.steps).toBe(4321);
    } finally {
      const db = testDb.db();
      try { db.prepare("DELETE FROM whoop_cycle_steps WHERE user_id = 1").run(); } finally { db.close(); }
    }
  });

  it("returns empty historical data and KPIs when only newer or other-account rows exist", async () => {
    const db = testDb.db();
    try {
      db.prepare("INSERT OR IGNORE INTO users (id, timezone) VALUES (2, 'Pacific/Kiritimati')").run();
    } finally {
      db.close();
    }
    testDb.seedSteps("2025-12-31", 8000);
    testDb.seedSteps("2025-12-02", 5000, "apple_health", 2);
    const response = await get("steps", "?end=2025-12-02");
    expect(response.status).toBe(200);
    const body = await response.json();
    expect(body.steps_trend).toEqual([]);
    expect(body.today).toEqual({ date: "2025-12-02", steps: null, vs_7d_avg: null });
    expect(body.kpi).toContainEqual(expect.objectContaining({ key: "steps", value: null }));
  });
});
