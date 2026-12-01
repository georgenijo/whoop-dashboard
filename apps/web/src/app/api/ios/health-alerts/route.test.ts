import { afterAll, afterEach, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";
import { initIosTestDb, makeIosRequest } from "../_helpers.test";
import { rmSync } from "node:fs";
import { shiftDate } from "@/lib/range";

vi.mock("server-only", () => ({}));

let authShouldReject = false;
const requireAuth = vi.fn(async () => {
  if (authShouldReject) throw new Response("Unauthorized", { status: 401 });
  return {
    user: { id: 1, email: "t@example.com", name: null, apple_sub: "s", timezone: null },
    source: "ios" as const,
  };
});
vi.mock("@/lib/auth", () => ({ requireAuth }));

const testDb = initIosTestDb("ios-health-alerts-db");
type RouteModule = typeof import("./route");
let route: RouteModule;

/** Users without a stored timezone evaluate "today" in UTC. */
function utcToday(): string {
  return new Date().toISOString().slice(0, 10);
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
  process.env.HEALTH_ALERTS = "1";
  testDb.reset();
});

afterEach(() => {
  delete process.env.HEALTH_ALERTS;
});

afterAll(() => rmSync(testDb.tmpRoot, { recursive: true, force: true }));

describe("GET /api/ios/health-alerts", () => {
  it("404s before auth when HEALTH_ALERTS is unset", async () => {
    delete process.env.HEALTH_ALERTS;
    const res = await route.GET(makeIosRequest("/api/ios/health-alerts"));
    expect(res.status).toBe(404);
    expect(requireAuth).not.toHaveBeenCalled();
  });

  it("404s for any value other than exactly 1", async () => {
    process.env.HEALTH_ALERTS = "true";
    const res = await route.GET(makeIosRequest("/api/ios/health-alerts"));
    expect(res.status).toBe(404);
    expect(requireAuth).not.toHaveBeenCalled();
  });

  it("returns 401 when auth rejects", async () => {
    authShouldReject = true;
    const res = await route.GET(makeIosRequest("/api/ios/health-alerts"));
    expect(res.status).toBe(401);
  });

  it("reports the no-data freshness alert when the user has no rows", async () => {
    const res = await route.GET(makeIosRequest("/api/ios/health-alerts"));
    expect(res.status).toBe(200);
    const body = await res.json();
    expect(body.as_of).toBeNull();
    expect(body.badge_count).toBe(0);
    expect(body.alerts).toHaveLength(1);
    expect(body.alerts[0]).toMatchObject({
      kind: "freshness",
      severity: "info",
      title: "No Whoop data yet",
      href: "/settings",
    });
    expect(body.checks).toHaveLength(8);
    expect(body.checks[0]).toEqual({ kind: "freshness", label: "Data freshness", status: "flagged" });
  });

  it("flags stale data and marks metric checks insufficient", async () => {
    const stale = shiftDate(utcToday(), -6);
    testDb.seedRecovery(stale, { score: 60, hrv: 55, rhr: 52 });
    testDb.seedCycle(stale, { strain: 10 });
    const res = await route.GET(makeIosRequest("/api/ios/health-alerts"));
    const body = await res.json();
    expect(body.as_of).toBe(stale);
    expect(body.badge_count).toBe(1);
    expect(body.alerts[0]).toMatchObject({ kind: "freshness", severity: "act", title: "Data is 6 days old", since: stale, days: 6 });
    const statuses = Object.fromEntries(body.checks.map((c: { kind: string; status: string }) => [c.kind, c.status]));
    expect(statuses.freshness).toBe("flagged");
    expect(statuses.hrv_low).toBe("insufficient");
    expect(statuses.sleep_debt).toBe("insufficient");
  });

  it("returns a sleep-debt alert with the same copy the web page shows", async () => {
    const today = utcToday();
    testDb.seedRecovery(today, { score: 60, hrv: 55, rhr: 52 });
    testDb.seedSleep(today, { in_bed_ms: 28_800_000, need_from_debt_ms: 100 * 60_000 });
    const res = await route.GET(makeIosRequest("/api/ios/health-alerts"));
    const body = await res.json();
    const debt = body.alerts.find((a: { kind: string }) => a.kind === "sleep_debt");
    expect(debt).toMatchObject({ severity: "watch", title: "Sleep debt 1 h 40 min", href: "/sleep" });
    expect(typeof debt.help).toBe("string");
  });

  it("never reads another user's rows", async () => {
    const d = testDb.db();
    d.prepare("INSERT OR IGNORE INTO users (id, apple_sub, email) VALUES (?, ?, ?)").run(2, "other-sub", "other@example.com");
    d.prepare(
      "INSERT OR REPLACE INTO recovery (user_id, date, recovery_score, hrv, rhr) VALUES (2, ?, 20, 30, 90)",
    ).run(utcToday());
    d.close();
    const res = await route.GET(makeIosRequest("/api/ios/health-alerts"));
    const body = await res.json();
    expect(body.as_of).toBeNull();
    expect(body.alerts[0].title).toBe("No Whoop data yet");
  });
});
