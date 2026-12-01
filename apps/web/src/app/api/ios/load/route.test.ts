import { afterAll, afterEach, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";
import { initIosTestDb, makeIosRequest } from "../_helpers.test";
import { rmSync } from "node:fs";

vi.mock("server-only", () => ({}));

let authShouldReject = false;
const requireAuth = vi.fn(async () => {
  if (authShouldReject) {
    throw new Response("Unauthorized", { status: 401 });
  }
  return {
    user: { id: 1, email: "t@example.com", name: null, apple_sub: "s", timezone: null },
    source: "ios" as const,
  };
});
vi.mock("@/lib/auth", () => ({ requireAuth: () => requireAuth() }));

const testDb = initIosTestDb("ios-load-db");

type RouteModule = typeof import("./route");
let route: RouteModule;

/** No user_settings row → the route dates "today" in UTC. */
function utcDay(offset: number): string {
  return new Date(Date.now() + offset * 86_400_000).toISOString().slice(0, 10);
}

beforeAll(async () => {
  const settings = await import("@/lib/db/settings");
  settings.setSetting("test_bootstrap", "1");
  route = await import("./route");
  testDb.reset();
});

beforeEach(() => {
  authShouldReject = false;
  requireAuth.mockClear();
  testDb.reset();
});

afterEach(() => {
  vi.unstubAllEnvs();
});

afterAll(() => {
  rmSync(testDb.tmpRoot, { recursive: true, force: true });
});

describe("GET /api/ios/load", () => {
  it.each([undefined, "", "0", "true"])(
    "404s with TRAINING_LOAD=%s before auth or any DB read",
    async (v) => {
      vi.stubEnv("TRAINING_LOAD", v as string);
      const db = await import("@/lib/db");
      const strainSpy = vi.spyOn(db, "getStrainRange");
      const res = await route.GET(makeIosRequest("/api/ios/load"));
      expect(res.status).toBe(404);
      expect(requireAuth).not.toHaveBeenCalled();
      expect(strainSpy).not.toHaveBeenCalled();
      strainSpy.mockRestore();
    },
  );

  it("returns 401 when auth rejects", async () => {
    vi.stubEnv("TRAINING_LOAD", "1");
    authShouldReject = true;
    const res = await route.GET(makeIosRequest("/api/ios/load"));
    expect(res.status).toBe(401);
  });

  it("returns the ACWR summary for a steady 60-day history", async () => {
    vi.stubEnv("TRAINING_LOAD", "1");
    for (let i = 0; i < 60; i++) testDb.seedCycle(utcDay(-i), { strain: 10 });

    const res = await route.GET(makeIosRequest("/api/ios/load"));
    expect(res.status).toBe(200);
    const body = (await res.json()) as Record<string, any>;

    expect(body.today).toBe(utcDay(0));
    expect(body.acute_window_days).toBe(7);
    expect(body.chronic_window_days).toBe(28);
    expect(body.current).toMatchObject({
      date: utcDay(0),
      acute: 10,
      chronic: 10,
      ratio: 1,
      zone: "sweet-spot",
      status: "ok",
      acute_days: 7,
      chronic_days: 28,
    });
    expect(body.series).toHaveLength(84);
    expect(body.series[83].date).toBe(utcDay(0));
    expect(body.history_days).toBe(60);
    expect(body.baseline_days_remaining).toBe(0);
    expect(body.projection.date).toBe(utcDay(1));
    expect(body.projection.rest_strain).toBe(4);
    expect(body.projection.hard_strain).toBe(16);
    expect(body.projection.rest.ratio).toBeLessThan(1);
    expect(body.projection.hard.ratio).toBeGreaterThan(1);
    expect(typeof body.suggestion).toBe("string");
    expect(body.suggestion.length).toBeGreaterThan(0);
    expect(body.zones).toEqual([
      { zone: "undertrained", label: "Undertrained", min: 0, max: 0.8 },
      { zone: "sweet-spot", label: "Sweet spot", min: 0.8, max: 1.3 },
      { zone: "caution", label: "Caution", min: 1.3, max: 1.5 },
      { zone: "high", label: "High", min: 1.5, max: null },
    ]);
  });

  it("reports building baseline with a short history", async () => {
    vi.stubEnv("TRAINING_LOAD", "1");
    for (let i = 0; i < 10; i++) testDb.seedCycle(utcDay(-i), { strain: 8 });
    const res = await route.GET(makeIosRequest("/api/ios/load"));
    const body = (await res.json()) as Record<string, any>;
    expect(body.current.status).toBe("building");
    expect(body.current.ratio).toBeNull();
    expect(body.baseline_days_remaining).toBe(18);
  });

  it("returns no-data on an empty DB", async () => {
    vi.stubEnv("TRAINING_LOAD", "1");
    const res = await route.GET(makeIosRequest("/api/ios/load"));
    expect(res.status).toBe(200);
    const body = (await res.json()) as Record<string, any>;
    expect(body.current.status).toBe("no-data");
    expect(body.history_days).toBe(0);
    expect(body.series.every((p: { ratio: unknown }) => p.ratio === null)).toBe(true);
  });
});
