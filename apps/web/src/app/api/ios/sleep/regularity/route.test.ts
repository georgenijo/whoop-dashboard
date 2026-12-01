import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { makeIosRequest } from "../../_helpers.test";

vi.mock("server-only", () => ({}));

const m = vi.hoisted(() => ({
  authShouldReject: false,
  requireAuth: vi.fn(),
  getSleepRange: vi.fn(),
  getUserSettings: vi.fn(),
}));

vi.mock("@/lib/auth", () => ({ requireAuth: m.requireAuth }));
vi.mock("@/lib/db", () => ({
  getSleepRange: m.getSleepRange,
  getUserSettings: m.getUserSettings,
}));

import { GET } from "./route";

function steadyNights(end: string, n: number, weekendLateHours = 0) {
  const endMs = Date.parse(`${end}T00:00:00Z`);
  return Array.from({ length: n }, (_, i) => {
    const wakeMs = endMs - (n - 1 - i) * 86_400_000;
    const wake = new Date(wakeMs).toISOString().slice(0, 10);
    const bed = new Date(wakeMs - 86_400_000).toISOString().slice(0, 10);
    const dow = new Date(wakeMs).getUTCDay();
    const late = dow === 0 || dow === 6 ? weekendLateHours : 0;
    const wakeHour = String(7 + late).padStart(2, "0");
    return { date: wake, start_local: `${bed}T23:00:00`, end_local: `${wake}T${wakeHour}:00:00` };
  });
}

const req = (q = "") => makeIosRequest(`/api/ios/sleep/regularity${q}`);

beforeEach(() => {
  vi.clearAllMocks();
  m.requireAuth.mockImplementation(async () => {
    if (m.authShouldReject) throw new Response("Unauthorized", { status: 401 });
    return { user: { id: 7 }, source: "ios" };
  });
  m.authShouldReject = false;
  m.getSleepRange.mockReturnValue([]);
  m.getUserSettings.mockReturnValue({ tz: "America/New_York" });
  vi.stubEnv("SLEEP_REGULARITY", "1");
});

afterEach(() => {
  vi.unstubAllEnvs();
  vi.useRealTimers();
});

describe("GET /api/ios/sleep/regularity", () => {
  it.each([undefined, "", "0", "true", "yes"])(
    "404s with SLEEP_REGULARITY=%s before auth or any DB read",
    async (v) => {
      vi.stubEnv("SLEEP_REGULARITY", v as string);
      const res = await GET(req());
      expect(res.status).toBe(404);
      expect(m.requireAuth).not.toHaveBeenCalled();
      expect(m.getSleepRange).not.toHaveBeenCalled();
      expect(m.getUserSettings).not.toHaveBeenCalled();
    },
  );

  it("returns 401 when auth rejects, without a DB read", async () => {
    m.authShouldReject = true;
    const res = await GET(req());
    expect(res.status).toBe(401);
    expect(m.getSleepRange).not.toHaveBeenCalled();
  });

  it.each(["7", "abc", "30d", ""])("returns 400 on window=%s", async (w) => {
    const res = await GET(req(`?window=${w}`));
    expect(res.status).toBe(400);
    expect(m.getSleepRange).not.toHaveBeenCalled();
  });

  it("defaults to 30 days, dated in the user's zone, scoped to the user", async () => {
    vi.useFakeTimers();
    // 03:30 UTC Nov 28 is still Nov 27 in New York.
    vi.setSystemTime(new Date("2026-11-28T03:30:00Z"));
    m.getSleepRange.mockReturnValue(steadyNights("2026-11-27", 30));
    const res = await GET(req());
    expect(res.status).toBe(200);
    expect(m.getSleepRange).toHaveBeenCalledWith(7, "2026-10-29", "2026-11-27");
    expect(m.getUserSettings).toHaveBeenCalledWith(7);
    const body = await res.json();
    expect(body).toMatchObject({
      status: "ok",
      window_days: 30,
      windows: [14, 30],
      min_nights: 7,
      min_sri_pairs: 5,
      start: "2026-10-29",
      end: "2026-11-27",
      sri: 100,
      match_pct: 100,
      sri_pairs: 29,
      rating: { label: "Very regular", tone: "good", basis: "sri" },
    });
    expect(body.nights).toHaveLength(30);
    expect(body.nights[0]).toEqual({
      date: "2026-10-29",
      bed_date: "2026-10-28",
      bed_from_anchor: 3,
      wake_from_anchor: 7,
      hours: 8,
      weekend: false,
    });
    expect(body.bedtime).toMatchObject({ median: 23, sd_min: 0 });
    expect(body.wake).toMatchObject({ median: 7, sd_min: 0 });
    expect(typeof body.tip).toBe("string");
  });

  it("?window=14 narrows the read and reports social jetlag", async () => {
    vi.useFakeTimers();
    vi.setSystemTime(new Date("2026-11-28T03:30:00Z"));
    m.getSleepRange.mockReturnValue(steadyNights("2026-11-27", 14, 2));
    const res = await GET(req("?window=14"));
    expect(res.status).toBe(200);
    expect(m.getSleepRange).toHaveBeenCalledWith(7, "2026-11-14", "2026-11-27");
    const body = await res.json();
    expect(body.window_days).toBe(14);
    expect(body.social_jetlag).toMatchObject({ minutes: 60, weekday_nights: 10, weekend_nights: 4 });
    expect(body.tip).toContain("weekend mid-sleep");
  });

  it("returns insufficient with null stats below the night minimum", async () => {
    vi.useFakeTimers();
    vi.setSystemTime(new Date("2026-11-28T03:30:00Z"));
    m.getSleepRange.mockReturnValue(steadyNights("2026-11-27", 3));
    const body = await (await GET(req())).json();
    expect(body).toMatchObject({
      status: "insufficient",
      sri: null,
      sri_pairs: null,
      bedtime: null,
      wake: null,
      social_jetlag: null,
      rating: null,
      tip: null,
    });
    expect(body.nights).toHaveLength(3);
  });

  it("falls back to UTC on a bad tz", async () => {
    vi.useFakeTimers();
    vi.setSystemTime(new Date("2026-11-28T03:30:00Z"));
    m.getUserSettings.mockReturnValue({ tz: "Not/AZone" });
    await GET(req());
    expect(m.getSleepRange).toHaveBeenCalledWith(7, "2026-10-30", "2026-11-28");
  });
});
