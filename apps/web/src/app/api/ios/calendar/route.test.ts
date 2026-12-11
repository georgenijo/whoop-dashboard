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

const testDb = initIosTestDb("ios-calendar-db");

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
    d.prepare("DELETE FROM recovery WHERE user_id = 2").run();
  } finally {
    d.close();
  }
});

afterAll(() => {
  rmSync(testDb.tmpRoot, { recursive: true, force: true });
});

type Calendar = { today: string; days: Array<{ date: string; recovery: number | null }> };
const get = () => route.GET(makeIosRequest("/api/ios/calendar"));
const getCal = async () => (await (await get()).json()) as Calendar;
const today = () => todayInTz(new Date(), "UTC");
const ago = (n: number) => addDays(today(), -n);

describe("GET /api/ios/calendar", () => {
  it("returns 401 when auth rejects", async () => {
    authShouldReject = true;
    expect((await get()).status).toBe(401);
  });

  it("returns today and no days on an empty DB", async () => {
    expect(await getCal()).toEqual({ today: today(), days: [] });
  });

  it("lists scored days oldest first, skipping unscored readings", async () => {
    testDb.seedRecovery(ago(1), { score: 40 });
    testDb.seedRecovery(ago(10), { score: 88 });
    testDb.seedRecovery(ago(5), { score: null, hrv: 50 });
    testDb.seedRecovery(today(), { score: 67 });
    expect(await getCal()).toEqual({
      today: today(),
      days: [
        { date: ago(10), recovery: 88 },
        { date: ago(1), recovery: 40 },
        { date: today(), recovery: 67 },
      ],
    });
  });

  it("never lists another user's days", async () => {
    const d = testDb.db();
    try {
      d.prepare("INSERT OR IGNORE INTO users (id, timezone) VALUES (2, 'UTC')").run();
      d.prepare("INSERT INTO recovery (user_id, date, recovery_score) VALUES (2, ?, 99)").run(ago(3));
    } finally {
      d.close();
    }
    testDb.seedRecovery(ago(2), { score: 50 });
    expect((await getCal()).days).toEqual([{ date: ago(2), recovery: 50 }]);
  });

  it("reads the Apple Health score table when that is the main device", async () => {
    testDb.seedRecovery(ago(2), { score: 80 });
    const d = testDb.db();
    try {
      d.prepare("INSERT OR REPLACE INTO user_settings (user_id, primary_device, updated_at) VALUES (1, 'apple_health', datetime('now'))").run();
      d.prepare("INSERT INTO apple_recovery (user_id, date, recovery_score) VALUES (1, ?, 62)").run(ago(4));
    } finally {
      d.close();
    }
    expect((await getCal()).days).toEqual([{ date: ago(4), recovery: 62 }]);
  });

  it("dates today in the user's saved timezone", async () => {
    const { upsertUserSettings } = await import("@/lib/db/user_settings");
    const tz = "Pacific/Kiritimati";
    const local = todayInTz(new Date(), tz);
    upsertUserSettings({ user_id: 1, tz });
    testDb.seedRecovery(local, { score: 55 });
    // A reading dated after the user's today is not part of their calendar.
    testDb.seedRecovery(addDays(local, 1), { score: 33 });
    expect(await getCal()).toEqual({ today: local, days: [{ date: local, recovery: 55 }] });
  });
});
