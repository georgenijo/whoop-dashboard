import { afterAll, afterEach, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";
import { initIosTestDb, makeIosRequest } from "../_helpers.test";
import { rmSync } from "node:fs";
import { shiftIsoDate } from "@/lib/analytics/dataHealth";

vi.mock("server-only", () => ({}));

const m = vi.hoisted(() => ({ authShouldReject: false }));

vi.mock("@/lib/auth", () => ({
  requireAuth: vi.fn(async () => {
    if (m.authShouldReject) {
      throw new Response("Unauthorized", { status: 401 });
    }
    return {
      user: { id: 1, email: "t@example.com", name: null, apple_sub: "s", timezone: null },
      source: "ios" as const,
    };
  }),
}));

vi.mock("@/lib/data-health-summary", async (importOriginal) => {
  const orig = await importOriginal<typeof import("@/lib/data-health-summary")>();
  return { ...orig, loadDataHealthSummary: vi.fn(orig.loadDataHealthSummary) };
});

const testDb = initIosTestDb("ios-data-health-db");

type RouteModule = typeof import("./route");
let route: RouteModule;
let auth: typeof import("@/lib/auth");
let loader: typeof import("@/lib/data-health-summary");

// No user_settings row → the route resolves "today" in UTC.
const today = () => new Date().toISOString().slice(0, 10);

type Body = {
  today: string;
  window: number;
  windows: number[];
  tz: string;
  start: string;
  dates: string[];
  overallPct: number | null;
  metrics: Array<{ key: string; present: number; expected: number; days: Array<{ date: string; state: string }> }>;
  warnings: Array<{ kind: string; date: string; title: string }>;
  warningTotal: number;
  sync: unknown[];
  latestDataDate: string | null;
  requirements: unknown[];
};

beforeAll(async () => {
  const settings = await import("@/lib/db/settings");
  settings.setSetting("test_bootstrap", "1");
  route = await import("./route");
  auth = await import("@/lib/auth");
  loader = await import("@/lib/data-health-summary");
});

beforeEach(() => {
  m.authShouldReject = false;
  vi.clearAllMocks();
  testDb.reset();
  const d = testDb.db();
  try {
    d.prepare("DELETE FROM recovery WHERE user_id = 2").run();
  } finally {
    d.close();
  }
});

afterEach(() => {
  vi.unstubAllEnvs();
});

afterAll(() => {
  rmSync(testDb.tmpRoot, { recursive: true, force: true });
});

describe("GET /api/ios/data-health", () => {
  it.each([undefined, "", "0", "true", "yes"])(
    "404s with DATA_HEALTH=%s before auth or any DB read",
    async (v) => {
      vi.stubEnv("DATA_HEALTH", v as string);
      const res = await route.GET(makeIosRequest("/api/ios/data-health"));
      expect(res.status).toBe(404);
      expect(await res.json()).toEqual({ error: "not_found" });
      expect(auth.requireAuth).not.toHaveBeenCalled();
      expect(loader.loadDataHealthSummary).not.toHaveBeenCalled();
    },
  );

  it("passes a 401 from auth through without reading data", async () => {
    vi.stubEnv("DATA_HEALTH", "1");
    m.authShouldReject = true;
    const res = await route.GET(makeIosRequest("/api/ios/data-health"));
    expect(res.status).toBe(401);
    expect(loader.loadDataHealthSummary).not.toHaveBeenCalled();
  });

  it("returns the web page's summary for the signed-in user, plus tz and windows", async () => {
    vi.stubEnv("DATA_HEALTH", "1");
    const t = today();
    for (let i = 1; i <= 10; i++) testDb.seedRecovery(shiftIsoDate(t, -i), { score: 60, hrv: 70, rhr: 50 });
    // Another user's rows must never count.
    const d = testDb.db();
    try {
      d.exec("INSERT OR IGNORE INTO users (id) VALUES (2)");
      d.prepare("INSERT OR REPLACE INTO recovery (user_id, date, recovery_score, hrv, rhr) VALUES (2, ?, 80, 80, 40)").run(
        shiftIsoDate(t, -15),
      );
    } finally {
      d.close();
    }
    // Two main sleeps filed on one date → a duplicate warning.
    const dup = shiftIsoDate(t, -3);
    testDb.seedSleep(dup, { in_bed_ms: 8 * 3_600_000, sleep_id: "a" });
    testDb.seedSleep(dup, { in_bed_ms: 3_600_000, sleep_id: "b" });

    const res = await route.GET(makeIosRequest("/api/ios/data-health", { Authorization: "Bearer x" }));
    expect(res.status).toBe(200);
    expect(res.headers.get("cache-control")).toBe("no-store, private");
    const body = (await res.json()) as Body;
    expect(loader.loadDataHealthSummary).toHaveBeenCalledWith(1, 30);

    expect(body.today).toBe(t);
    expect(body.tz).toBe("UTC");
    expect(body.window).toBe(30);
    expect(body.windows).toEqual([30, 90]);
    expect(body.dates).toHaveLength(30);
    expect(body.dates.at(-1)).toBe(t);

    const recovery = body.metrics.find((x) => x.key === "recovery")!;
    expect(recovery.present).toBe(10);
    expect(recovery.expected).toBe(29); // today is pending
    expect(recovery.days).toHaveLength(30);
    expect(recovery.days.at(-1)).toEqual({ date: t, state: "pending" });
    expect(recovery.days.find((x) => x.date === shiftIsoDate(t, -15))?.state).toBe("missing");

    expect(body.warningTotal).toBe(1);
    expect(body.warnings[0]).toMatchObject({ kind: "duplicate-sleep", date: dup, title: "2 main sleeps on one day" });
    expect(body.latestDataDate).toBe(shiftIsoDate(t, -1));
    expect(body.sync).toEqual([]);
    expect(body.requirements).toEqual([]);
  });

  it.each([
    ["90", 90],
    ["30", 30],
    ["7", 30],
    ["abc", 30],
  ])("window=%s → %d days", async (raw, n) => {
    vi.stubEnv("DATA_HEALTH", "1");
    const res = await route.GET(makeIosRequest(`/api/ios/data-health?window=${raw}`));
    expect(res.status).toBe(200);
    const body = (await res.json()) as Body;
    expect(body.window).toBe(n);
    expect(body.dates).toHaveLength(n);
    expect(body.metrics.every((x) => x.days.length === n)).toBe(true);
  });

  it("lists requirements only for the features that are on", async () => {
    vi.stubEnv("DATA_HEALTH", "1");
    vi.stubEnv("SLEEP_PLAN", "1");
    const res = await route.GET(makeIosRequest("/api/ios/data-health"));
    const body = (await res.json()) as { requirements: Array<{ key: string }> };
    expect(body.requirements.map((r) => r.key)).toContain("sleep-plan");
  });
});
