// @vitest-environment node
import { isValidElement, type ReactElement, type ReactNode } from "react";
import { beforeEach, describe, expect, it, vi } from "vitest";

const state = vi.hoisted(() => ({
  settings: null as null | { onboarded_at: string | null; tz?: string | null; timezone?: string | null; distance_unit?: string | null },
  whoop: { exists: true, needs_reauth: false },
}));

vi.mock("next/headers", () => ({ headers: async () => new Headers() }));
vi.mock("next/navigation", () => ({
  redirect: (to: string): never => {
    throw new Error(`NEXT_REDIRECT:${to}`);
  },
}));
vi.mock("next/link", () => ({ default: () => null }));
vi.mock("@/lib/auth", () => ({ requireAuthOrSignin: async () => ({ user: { id: 7 } }) }));
vi.mock("@/lib/db", () => ({ getUserSettings: () => state.settings }));
vi.mock("@/lib/db/integrations", () => ({ getIntegrationStatus: () => state.whoop }));
vi.mock("@/lib/day-detail-flag", () => ({ isDayDetailEnabled: () => false }));
vi.mock("@/lib/today-page", () => ({ loadTodayPage: () => ({}) }));
vi.mock("@/components/onboarding/TzBackfill", () => ({ default: () => null }));
vi.mock("@/components/today/TodayScreen", () => ({ default: () => null, TodayFallback: () => null }));

import TodayPage from "./page";

/** Every element in a tree, depth first (the tree is shallow: a fragment, a boundary, a body). */
function elements(node: ReactNode): ReactElement[] {
  if (Array.isArray(node)) return node.flatMap(elements);
  if (!isValidElement(node)) return [];
  const props = node.props as { children?: ReactNode };
  return [node, ...elements(props.children)];
}

const body = (tree: ReactNode) =>
  elements(tree).find((e) => typeof e.type === "function" && e.type.name === "TodayBody") as ReactElement<{
    nudge: ReactElement | null;
    tz: string;
    userId: number;
  }>;

describe("Today page", () => {
  beforeEach(() => {
    state.settings = { onboarded_at: "2026-12-01T00:00:00Z", tz: "America/Denver", timezone: "UTC", distance_unit: "mi" };
    state.whoop = { exists: true, needs_reauth: false };
  });

  it("sends a user who has not been onboarded to the wizard", async () => {
    state.settings = { onboarded_at: null };
    await expect(TodayPage()).rejects.toThrow("NEXT_REDIRECT:/welcome");
    state.settings = null;
    await expect(TodayPage()).rejects.toThrow("NEXT_REDIRECT:/welcome");
  });

  it("reads the day in the saved tz, then the account's, then UTC", async () => {
    expect(body(await TodayPage()).props.tz).toBe("America/Denver");
    state.settings = { onboarded_at: "x", tz: null, timezone: "Europe/Paris" };
    expect(body(await TodayPage()).props.tz).toBe("Europe/Paris");
    state.settings = { onboarded_at: "x", tz: null, timezone: null };
    expect(body(await TodayPage()).props.tz).toBe("UTC");
  });

  it("shows no nudge for a connected Whoop", async () => {
    expect(body(await TodayPage()).props.nudge).toBeNull();
  });

  it("nudges to finish setup when there is no Whoop connection", async () => {
    state.whoop = { exists: false, needs_reauth: false };
    const nudge = body(await TodayPage()).props.nudge;
    expect(nudge?.props).toMatchObject({ href: "/welcome?stage=connect", action: "Connect Whoop" });
  });

  it("nudges to reconnect when the connection has expired", async () => {
    state.whoop = { exists: true, needs_reauth: true };
    const nudge = body(await TodayPage()).props.nudge;
    expect(nudge?.props).toMatchObject({ href: "/settings", action: "Reconnect" });
  });
});
