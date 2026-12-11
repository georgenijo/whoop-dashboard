import { afterAll, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";
import { initIosTestDb, makeIosRequest } from "../_helpers.test";
import { rmSync } from "node:fs";
import { addDays, todayInTz } from "@/lib/analytics/calendarDate";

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

const testDb = initIosTestDb("ios-day-db");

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
  testDb.reset();
  const d = testDb.db();
  try {
    d.prepare("DELETE FROM apple_recovery WHERE user_id = 1").run();
    d.prepare("DELETE FROM user_settings WHERE user_id = 1").run();
    d.prepare("DELETE FROM workouts WHERE user_id = 2").run();
    for (const t of ["recovery", "sleep", "cycles", "daily_steps"]) d.prepare(`DELETE FROM ${t} WHERE user_id = 2`).run();
  } finally {
    d.close();
  }
});

afterAll(() => {
  rmSync(testDb.tmpRoot, { recursive: true, force: true });
});

type Day = {
  date: string;
  recovery: { score: number | null; hrv_ms: number | null; rhr_bpm: number | null; score_note: string | null } | null;
  previous: { date: string; hrv_ms: number | null; rhr_bpm: number | null; steps: number | null };
  averages: { recovery_30d: number | null; hrv_30d: number | null; rhr_30d: number | null };
  sleep: { hours: number | null; need_hours: number | null } | null;
  strain: { value: number | null; hardest_since: string | null; hardest_on_record: boolean };
  steps: number | null;
  workouts: Array<Record<string, unknown>>;
  recovery_trend: Array<{ date: string; raw: number | null; ma7: number | null }>;
};

const today = () => todayInTz(new Date(), "UTC");
const ago = (n: number) => addDays(today(), -n);
const get = (date: string | null) =>
  route.GET(makeIosRequest(date === null ? "/api/ios/day" : `/api/ios/day?date=${date}`));
const getDay = async (date: string) => (await (await get(date)).json()) as Day;

function withDb(fn: (d: ReturnType<typeof testDb.db>) => void) {
  const d = testDb.db();
  try { fn(d); } finally { d.close(); }
}

describe("GET /api/ios/day", () => {
  it("returns 401 when auth rejects", async () => {
    authShouldReject = true;
    expect((await get(ago(3))).status).toBe(401);
  });

  it.each([null, "", "yesterday", "2026-5-1", "2026-02-30", "2026-13-01", "20260501", "2026-05-01T00:00"])(
    "returns 400 for a missing or malformed date (%s)",
    async (bad) => {
      const res = await get(bad);
      expect(res.status).toBe(400);
      expect(((await res.json()) as { error: string }).error).toMatch(/date/i);
    },
  );

  it("returns 400 for a day after today, and allows today itself", async () => {
    expect((await get(addDays(today(), 1))).status).toBe(400);
    expect((await get(today())).status).toBe(200);
  });

  it("measures today in the user's saved timezone", async () => {
    const { upsertUserSettings } = await import("@/lib/db/user_settings");
    const tz = "Pacific/Kiritimati"; // UTC+14, so its today can be tomorrow in UTC
    const local = todayInTz(new Date(), tz);
    upsertUserSettings({ user_id: 1, tz });
    expect((await get(local)).status).toBe(200);
    expect((await get(addDays(local, 1))).status).toBe(400);
  });

  it("returns every figure for a day that has them all", async () => {
    const day = ago(5);
    testDb.seedRecovery(day, { score: 71, hrv: 52, rhr: 54 });
    testDb.seedRecovery(addDays(day, -1), { score: 60, hrv: 48, rhr: 57 });
    testDb.seedSleep(day, { in_bed_ms: 7.5 * 3_600_000, sleep_need_ms: 8.25 * 3_600_000 });
    testDb.seedCycle(day, { strain: 13.4 });
    testDb.seedSteps(day, 8200);
    testDb.seedSteps(addDays(day, -1), 6400);
    testDb.seedWorkout("early", day, {
      sport: "Running", duration_sec: 1800, avg_hr: 150, max_hr: 175, strain: 9.5, distance_m: 5000,
      raw: JSON.stringify({ start: "2026-05-10T06:00:00.000Z" }),
    });
    testDb.seedWorkout("late", day, {
      sport: "Cycling", duration_sec: 3600,
      raw: JSON.stringify({ start: "2026-05-10T18:00:00.000Z" }),
    });

    const body = await getDay(day);
    expect(body.date).toBe(day);
    expect(body.recovery).toEqual({ score: 71, hrv_ms: 52, rhr_bpm: 54, score_note: null });
    expect(body.previous).toEqual({ date: addDays(day, -1), hrv_ms: 48, rhr_bpm: 57, steps: 6400 });
    expect(body.sleep?.hours).toBeCloseTo(7.5, 5);
    expect(body.sleep?.need_hours).toBeCloseTo(8.25, 5);
    expect(body.strain).toEqual({ value: 13.4, hardest_since: null, hardest_on_record: false });
    expect(body.steps).toBe(8200);
    expect(body.workouts.map((w) => w.id)).toEqual(["late", "early"]);
    expect(body.workouts[1]).toEqual({
      id: "early", sport: "Running", start_time_iso: "2026-05-10T06:00:00.000Z", duration_sec: 1800,
      distance_m: 5000, avg_hr: 150, max_hr: 175, strain: 9.5,
    });
    expect(body.recovery_trend.at(-1)).toEqual({ date: day, raw: 71, ma7: 65.5 });
    expect(Object.keys(body).sort()).toEqual([
      "averages", "date", "previous", "recovery", "recovery_trend", "sleep", "steps", "strain", "workouts",
    ]);
  });

  it("returns nulls and an empty list for a day with nothing", async () => {
    const day = ago(9);
    expect(await getDay(day)).toEqual({
      date: day,
      recovery: null,
      previous: { date: addDays(day, -1), hrv_ms: null, rhr_bpm: null, steps: null },
      averages: { recovery_30d: null, hrv_30d: null, rhr_30d: null },
      sleep: null,
      strain: { value: null, hardest_since: null, hardest_on_record: false },
      steps: null,
      workouts: [],
      recovery_trend: [],
    });
  });

  it("ignores naps, other days' rows and later readings", async () => {
    const day = ago(6);
    testDb.seedSleep(day, { in_bed_ms: 8 * 3_600_000, sleep_need_ms: 9 * 3_600_000 });
    testDb.seedSleep(day, { nap: 1, in_bed_ms: 1 * 3_600_000, sleep_need_ms: 1 * 3_600_000 });
    testDb.seedSleep(addDays(day, 1), { in_bed_ms: 5 * 3_600_000 });
    testDb.seedRecovery(addDays(day, 1), { score: 99, hrv: 99, rhr: 40 });
    testDb.seedRecovery(day, { score: 50, hrv: 40, rhr: 60 });
    const body = await getDay(day);
    expect(body.sleep?.hours).toBeCloseTo(8, 5);
    expect(body.sleep?.need_hours).toBeCloseTo(9, 5);
    expect(body.recovery_trend.map((p) => p.date)).toEqual([day]);
    expect(body.averages.hrv_30d).toBe(40);
  });

  it("reports a day with only a nap as having no sleep", async () => {
    const day = ago(6);
    testDb.seedSleep(day, { nap: 1, in_bed_ms: 3_600_000 });
    expect((await getDay(day)).sleep).toBeNull();
  });

  it("keeps an unscored reading's score null", async () => {
    const day = ago(4);
    testDb.seedRecovery(day, { score: null, hrv: 44, rhr: 58 });
    const body = await getDay(day);
    expect(body.recovery).toEqual({ score: null, hrv_ms: 44, rhr_bpm: 58, score_note: null });
    expect(body.recovery_trend).toEqual([{ date: day, raw: null, ma7: null }]);
    expect(body.averages.recovery_30d).toBeNull();
  });

  it("averages recovery only from 7 readings, over the 30 days ending that day", async () => {
    const day = ago(2);
    for (let i = 0; i < 6; i++) testDb.seedRecovery(addDays(day, -i), { score: 60, hrv: 50, rhr: 55 });
    expect((await getDay(day)).averages.recovery_30d).toBeNull();
    testDb.seedRecovery(addDays(day, -6), { score: 74, hrv: 62, rhr: 51 });
    // Outside the 30 days, so it must not count.
    testDb.seedRecovery(addDays(day, -30), { score: 5, hrv: 5, rhr: 99 });
    const body = await getDay(day);
    expect(body.averages.recovery_30d).toBeCloseTo((6 * 60 + 74) / 7, 5);
    expect(body.averages.hrv_30d).toBeCloseTo((6 * 50 + 62) / 7, 5);
    expect(body.averages.rhr_30d).toBeCloseTo((6 * 55 + 51) / 7, 5);
    expect(body.recovery_trend).toHaveLength(7);
    expect(body.recovery_trend[0].date).toBe(addDays(day, -6));
  });

  it("names the last day at least as hard, or a record with enough history", async () => {
    const day = ago(3);
    testDb.seedCycle(day, { strain: 15 });
    testDb.seedCycle(addDays(day, -20), { strain: 16 });
    testDb.seedCycle(addDays(day, 1), { strain: 21 }); // later days never count
    let body = await getDay(day);
    expect(body.strain).toEqual({ value: 15, hardest_since: addDays(day, -20), hardest_on_record: false });
    withDb((d) => d.prepare("DELETE FROM cycles WHERE user_id = 1 AND strain = 16").run());
    for (let i = 1; i <= 14; i++) testDb.seedCycle(addDays(day, -i), { strain: 8 });
    body = await getDay(day);
    expect(body.strain).toEqual({ value: 15, hardest_since: null, hardest_on_record: true });
  });

  it("never reads another user's rows", async () => {
    const day = ago(5);
    withDb((d) => {
      d.prepare("INSERT OR IGNORE INTO users (id, timezone) VALUES (2, 'UTC')").run();
      d.prepare("INSERT INTO recovery (user_id, date, recovery_score, hrv, rhr) VALUES (2, ?, 99, 99, 40)").run(day);
      d.prepare("INSERT INTO sleep (user_id, sleep_id, date, in_bed_ms, sleep_need_ms, nap) VALUES (2, 'theirs', ?, 36000000, 36000000, 0)").run(day);
      d.prepare("INSERT INTO cycles (user_id, date, strain) VALUES (2, ?, 21)").run(addDays(day, -3));
      d.prepare("INSERT INTO daily_steps (user_id, date, steps, source, updated_at) VALUES (2, ?, 99999, 'apple_health', datetime('now'))").run(day);
      d.prepare("INSERT INTO workouts (user_id, id, date, sport) VALUES (2, 'theirs', ?, 'Running')").run(day);
    });
    testDb.seedCycle(day, { strain: 12 });
    const body = await getDay(day);
    expect(body.recovery).toBeNull();
    expect(body.sleep).toBeNull();
    expect(body.steps).toBeNull();
    expect(body.workouts).toEqual([]);
    expect(body.recovery_trend).toEqual([]);
    expect(body.strain.hardest_since).toBeNull();
  });

  it("reads Coach's Apple Health score, with its note, when that is the main device", async () => {
    const day = ago(3);
    testDb.seedRecovery(day, { score: 80, hrv: 70, rhr: 45 }); // Whoop row must not show
    withDb((d) => {
      d.prepare("INSERT OR REPLACE INTO user_settings (user_id, primary_device, updated_at) VALUES (1, 'apple_health', datetime('now'))").run();
      d.prepare("INSERT INTO apple_recovery (user_id, date, recovery_score, hrv, rhr) VALUES (1, ?, 62, 48, 55)").run(day);
    });
    const body = await getDay(day);
    expect(body.recovery).toEqual({ score: 62, hrv_ms: 48, rhr_bpm: 55, score_note: "Calculated by Coach from Apple Health." });
    expect(body.recovery_trend).toEqual([{ date: day, raw: 62, ma7: 62 }]);
  });
});
