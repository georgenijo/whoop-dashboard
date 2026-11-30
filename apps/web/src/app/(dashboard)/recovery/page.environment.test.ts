// @vitest-environment node
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { renderToString } from "react-dom/server";

vi.mock("server-only", () => ({}));
vi.mock("next/headers", () => ({ headers: async () => new Headers() }));
vi.mock("@/lib/auth", () => ({
  requireAuthOrSignin: vi.fn(async () => ({ user: { id: 7 }, source: "web" })),
}));
vi.mock("@/lib/date", () => ({ localToday: () => "2026-11-27" }));

const db = vi.hoisted(() => ({
  getOverviewSnapshot: vi.fn(() => ({})),
  getRecoveryByDayOfWeek: vi.fn(() => []),
  getRecoveryRange: vi.fn(() => [] as unknown[]),
  getSleepRange: vi.fn(() => []),
  getStrainRange: vi.fn(() => [] as unknown[]),
  getWorkoutRowsRange: vi.fn(() => [] as unknown[]),
  getJournalRange: vi.fn(() => [] as unknown[]),
}));
vi.mock("@/lib/db", () => db);

import RecoveryPage from "./page";

const render = async () =>
  renderToString(await RecoveryPage({ searchParams: Promise.resolve({ range: "30d" }) }));

describe("/recovery Environment link (ENVIRONMENT_PAGE)", () => {
  beforeEach(() => vi.clearAllMocks());
  afterEach(() => vi.unstubAllEnvs());

  it.each(["", "0", "true"])("ENVIRONMENT_PAGE=%j: no link", async (v) => {
    vi.stubEnv("ENVIRONMENT_PAGE", v);
    expect(await render()).not.toContain('data-testid="environment-link"');
  });

  it("ENVIRONMENT_PAGE=1: links to /environment, with no extra reads", async () => {
    vi.stubEnv("ENVIRONMENT_PAGE", "1");
    const html = await render();
    expect(html).toContain('data-testid="environment-link"');
    expect(html).toContain('href="/environment"');
    expect(db.getRecoveryRange).toHaveBeenCalledTimes(1);
  });
});
