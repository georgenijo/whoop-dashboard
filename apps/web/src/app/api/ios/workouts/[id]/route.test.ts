import { afterAll, afterEach, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";
import { initIosTestDb, makeIosRequest } from "../../_helpers.test";
import { rmSync } from "node:fs";
import { localToday } from "@/lib/ios/range";

vi.mock("server-only", () => ({}));

let userId = 1;
vi.mock("@/lib/auth", () => ({
  requireAuth: vi.fn(async () => ({
    user: { id: userId, email: "t@example.com", name: null, apple_sub: "s", timezone: null },
    source: "ios" as const,
  })),
}));

const testDb = initIosTestDb("ios-workout-detail-db");

type RouteModule = typeof import("./route");
let route: RouteModule;

beforeAll(async () => {
  const settings = await import("@/lib/db/settings");
  settings.setSetting("test_bootstrap", "1");
  route = await import("./route");
  testDb.reset();
});

beforeEach(() => {
  userId = 1;
  testDb.reset();
});

afterEach(() => {
  delete process.env.GARMIN;
});

afterAll(() => {
  rmSync(testDb.tmpRoot, { recursive: true, force: true });
});

const params = (id: string) => ({ params: Promise.resolve({ id }) });
const get = async (id: string) => {
  const res = await route.GET(makeIosRequest(`/api/ios/workouts/${id}`), params(id));
  return { res, body: (await res.json()) as Record<string, unknown> };
};

const SERIES = {
  step_sec: 5,
  hr: [120, 130, null],
  speed: [2.5, 2.6, 2.7],
  alt: [10, 11, 12],
  cad: [170, 171, 172],
  pwr: null,
  dist: [0, 12, 25],
  stride: [900, 905, 910],
};
const ROUTE = {
  points: [
    [51.5, -0.12],
    [51.51, -0.11],
  ],
  bbox: [51.5, -0.12, 51.51, -0.11],
};
const LAP = {
  index: 1,
  start_sec: 0,
  duration_sec: 300,
  distance_m: 1000,
  avg_hr: 150,
  max_hr: 160,
  avg_speed_mps: 3.3,
  elev_gain_m: 4,
  elev_loss_m: 2,
  avg_cadence_spm: 172,
  avg_power_w: null,
};

describe("GET /api/ios/workouts/[id] — Garmin", () => {
  it("flag off: no garmin and no sources even with a linked activity", async () => {
    testDb.seedWorkout("w1", localToday(), { sport: "running", duration_sec: 3600 });
    testDb.seedGarmin("w1", { streams: { series: SERIES, route: ROUTE, laps: [LAP] } });
    const { res, body } = await get("w1");
    expect(res.status).toBe(200);
    expect(body).not.toHaveProperty("garmin");
    expect(body).not.toHaveProperty("sources");
    expect(JSON.stringify(body)).not.toContain("51.5");
  });

  it("flag on, no linked activity: garmin absent, sources is the plain origin", async () => {
    process.env.GARMIN = "1";
    testDb.seedWorkout("w1", localToday(), { sport: "running" });
    const { body } = await get("w1");
    expect(body).not.toHaveProperty("garmin");
    expect(body.sources).toEqual(["whoop"]);
  });

  it("flag on + linked activity: metrics, streams, route, laps, session, humanised extras", async () => {
    process.env.GARMIN = "1";
    testDb.seedWorkout("w1", localToday(), { sport: "running", duration_sec: 3600 });
    testDb.seedGarmin("w1", {
      hrZones: [60, 600, 1200, 900, 300],
      raw: {
        aerobicTrainingEffect: 4.6,
        trainingEffectLabel: "LACTATE_THRESHOLD",
        aerobicTrainingEffectMessage: "HIGHLY_IMPROVING_LACTATE_THRESHOLD_13",
        activityTrainingLoad: 157.5,
        movingDuration: 3590,
        differenceBodyBattery: -20,
      },
      streams: { series: SERIES, route: ROUTE, laps: [LAP], session: { feel: 75, rpe: 7 } },
    });
    const { res, body } = await get("w1");
    expect(res.status).toBe(200);
    const g = body.garmin as {
      activity_id: string;
      type_key: string;
      avg_pace_sec_per_km: number;
      hr_zone_seconds: number[];
      extras: Record<string, unknown>;
      series: { stride: number[]; hr: (number | null)[] };
      route: { points: unknown[] };
      laps: unknown[];
      session: unknown;
    };
    expect(g.activity_id).toBe("act-w1");
    expect(g.type_key).toBe("running");
    expect(g.avg_pace_sec_per_km).toBeCloseTo(400, 5);
    expect(g.hr_zone_seconds).toEqual([60, 600, 1200, 900, 300]);
    expect(g.extras.aerobic_te).toBe(4.6);
    expect(g.extras.te_label).toBe("Lactate threshold");
    expect(g.extras.aerobic_te_message).toBe("Highly improving lactate threshold");
    expect(g.extras.body_battery_delta).toBe(-20);
    expect(g.extras.steps).toBeNull();
    expect(g.series.stride).toEqual([900, 905, 910]);
    expect(g.series.hr).toEqual([120, 130, null]);
    expect(g.route.points).toHaveLength(2);
    expect(g.laps).toHaveLength(1);
    expect(g.session).toEqual({ feel: 75, rpe: 7 });
    expect(body.sources).toEqual(["whoop", "garmin"]);
  });

  it("linked activity without a usable file: scalars and extras only, no streams keys", async () => {
    process.env.GARMIN = "1";
    testDb.seedWorkout("w1", localToday(), { sport: "running" });
    testDb.seedGarmin("w1", { avgSpeedMps: null });
    const { body } = await get("w1");
    const g = body.garmin as Record<string, unknown>;
    for (const k of ["series", "route", "laps", "session", "hr_zone_seconds", "avg_pace_sec_per_km"]) {
      expect(g).not.toHaveProperty(k);
    }
    expect(g.activity_id).toBe("act-w1");
  });

  it("Garmin-only row is labelled garmin alone", async () => {
    process.env.GARMIN = "1";
    testDb.seedWorkout("garmin:77", localToday(), { sport: "running" });
    testDb.seedGarmin("garmin:77", { activityId: "77" });
    const { body } = await get("garmin:77");
    expect(body.sources).toEqual(["garmin"]);
  });

  it("never returns another user's Garmin data", async () => {
    process.env.GARMIN = "1";
    testDb.seedWorkout("w1", localToday(), { sport: "running" });
    // Same workout id, activity owned by user 2: user 1 must not see it.
    testDb.seedGarmin("w1", { userId: 2, streams: { route: ROUTE, series: SERIES } });
    const { body } = await get("w1");
    expect(body).not.toHaveProperty("garmin");
    expect(JSON.stringify(body)).not.toContain("51.5");
  });

  it("404 for an unknown workout", async () => {
    process.env.GARMIN = "1";
    const { res } = await get("nope");
    expect(res.status).toBe(404);
  });

  it("does not log coordinates", async () => {
    process.env.GARMIN = "1";
    const spies = (["log", "info", "warn", "error", "debug"] as const).map((m) =>
      vi.spyOn(console, m).mockImplementation(() => {}),
    );
    try {
      testDb.seedWorkout("w1", localToday(), { sport: "running" });
      testDb.seedGarmin("w1", { streams: { route: ROUTE, series: SERIES } });
      await get("w1");
      const logged = JSON.stringify(spies.flatMap((s) => s.mock.calls));
      expect(logged).not.toContain("51.5");
    } finally {
      spies.forEach((s) => s.mockRestore());
    }
  });
});
