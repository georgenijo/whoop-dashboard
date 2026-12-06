// @vitest-environment node
import { isValidElement, type ReactElement, type ReactNode } from "react";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

vi.mock("server-only", () => ({}));

const m = vi.hoisted(() => ({
  loadTodayHome: vi.fn((_u: number, today: string) => ({ today })),
  getUserSettings: vi.fn(
    () => ({ onboarded_at: "2026-01-01", tz: "America/New_York", timezone: null }) as {
      onboarded_at: string;
      tz: string | null;
      timezone: string | null;
    },
  ),
}));

vi.mock("next/headers", () => ({ headers: async () => new Headers() }));
vi.mock("next/navigation", () => ({ redirect: vi.fn() }));
vi.mock("next/server", () => ({ after: vi.fn() }));
vi.mock("@/lib/auth", () => ({
  requireAuthOrSignin: vi.fn(async () => ({ user: { id: 7 }, source: "web" })),
}));
vi.mock("@/lib/db", () => ({
  getDailySummaryForDates: vi.fn(() => []),
  getOverviewSnapshot: vi.fn(() => ({
    latestRecovery: null,
    previousRecovery: null,
    latestCycle: null,
    previousCycle: null,
    latestSleep: null,
    previousSleep: null,
    latestSteps: null,
    previousSteps: null,
  })),
  getPRStats: vi.fn(),
  getRecoveryRange: vi.fn(),
  getUserSettings: m.getUserSettings,
}));
vi.mock("@/lib/db/integrations", () => ({
  getIntegrationStatus: vi.fn(() => ({ exists: true, needs_reauth: false })),
}));
vi.mock("@/lib/today-home", () => ({ loadTodayHome: m.loadTodayHome }));
vi.mock("@/lib/insights", () => ({ scheduleInsightRegeneration: vi.fn() }));

import OverviewPage from "./page";

function findByName(node: ReactNode, name: string): ReactElement | null {
  if (Array.isArray(node)) {
    for (const child of node) {
      const hit = findByName(child, name);
      if (hit) return hit;
    }
    return null;
  }
  if (!isValidElement(node)) return null;
  const type = node.type as { name?: string };
  if (typeof node.type === "function" && type.name === name) return node;
  return findByName((node.props as { children?: ReactNode }).children, name);
}

describe("Overview TODAY_HOME flag", () => {
  beforeEach(() => {
    vi.useFakeTimers();
    // 03:30Z Dec 6 = 22:30 Dec 5 in New York: the user's "today" is still Dec 5.
    vi.setSystemTime(new Date("2026-12-06T03:30:00Z"));
  });

  afterEach(() => {
    vi.useRealTimers();
    vi.unstubAllEnvs();
    m.loadTodayHome.mockClear();
  });

  it("flag unset: the existing overview renders and Today is never loaded", async () => {
    vi.stubEnv("TODAY_HOME", "");
    const tree = await OverviewPage({ searchParams: Promise.resolve({}) });
    expect(findByName(tree, "TodayHome")).toBeNull();
    expect(findByName(tree, "KPIStrip")).not.toBeNull();
    expect(findByName(tree, "RecoveryHero")).not.toBeNull();
    expect(m.loadTodayHome).not.toHaveBeenCalled();
  });

  it("flag on: renders the Today layout for the user's local date, not the old KPI strip", async () => {
    vi.stubEnv("TODAY_HOME", "1");
    const tree = await OverviewPage({ searchParams: Promise.resolve({}) });
    const today = findByName(tree, "TodayHome");
    expect(today).not.toBeNull();
    expect(m.loadTodayHome).toHaveBeenCalledWith(7, "2026-12-05", "America/New_York");
    expect(findByName(tree, "KPIStrip")).toBeNull();
    expect(findByName(tree, "RecoveryHero")).toBeNull();
    expect(findByName(tree, "TzBackfill")).not.toBeNull();
  });

  it("a user without a stored tz gets UTC midnight", async () => {
    vi.stubEnv("TODAY_HOME", "1");
    m.getUserSettings.mockReturnValueOnce({ onboarded_at: "2026-01-01", tz: null, timezone: null });
    await OverviewPage({ searchParams: Promise.resolve({}) });
    expect(m.loadTodayHome).toHaveBeenCalledWith(7, "2026-12-06", "UTC");
  });

  it("earlier-days nav follows DAY_DETAIL", async () => {
    vi.stubEnv("TODAY_HOME", "1");
    vi.stubEnv("DAY_DETAIL", "");
    let tree = await OverviewPage({ searchParams: Promise.resolve({}) });
    expect(findByName(tree, "TodayHome")!.props).toMatchObject({ dayDetailEnabled: false });
    vi.stubEnv("DAY_DETAIL", "1");
    tree = await OverviewPage({ searchParams: Promise.resolve({}) });
    expect(findByName(tree, "TodayHome")!.props).toMatchObject({ dayDetailEnabled: true });
  });
});
