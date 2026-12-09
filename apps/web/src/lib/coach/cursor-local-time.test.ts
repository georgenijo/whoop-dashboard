// @vitest-environment node
import { beforeEach, describe, expect, it, vi } from "vitest";

const getUserSettingsMock = vi.hoisted(() =>
  vi.fn(() => ({ tz: "Asia/Tokyo" }) as Record<string, unknown> | null),
);
const executeToolMock = vi.hoisted(() => vi.fn(async () => ({ rows: [] })));

vi.mock("server-only", () => ({}));
vi.mock("@/lib/db", () => ({ getUserSettings: getUserSettingsMock }));
vi.mock("@/lib/db/connection", () => ({ dbPath: vi.fn(() => "/tmp/test-whoop.db") }));
vi.mock("./tools", async (importOriginal) => {
  const actual = await importOriginal<typeof import("./tools")>();
  return { ...actual, executeTool: executeToolMock };
});

import {
  buildCursorPrompt,
  coachTodayForUser,
  planRecentPrefetch,
  preloadRecentContext,
} from "./cursor-loop";
import type { CoachUserTurn } from "./image-types";

// Wednesday 23:37 in New York, already Thursday 13:37 in Tokyo.
const NOW = new Date("2026-12-03T04:37:00Z");

const turn = {
  displayText: "how was my sleep last night",
  modelText: "how was my sleep last night",
  images: [],
} as unknown as CoachUserTurn;

function prompt(includeBootstrap: boolean, now = NOW) {
  return buildCursorPrompt(
    1,
    turn,
    [],
    new Set(),
    null,
    includeBootstrap,
    "SYSTEM",
    now,
  );
}

describe("Cursor per-turn local clock", () => {
  beforeEach(() => {
    getUserSettingsMock.mockReset();
    getUserSettingsMock.mockReturnValue({ tz: "Asia/Tokyo" });
    executeToolMock.mockClear();
  });

  it("puts the user's local 'Now:' line before the current request on the first turn", () => {
    const text = prompt(true);

    expect(text).toContain("Now: Thursday 2026-12-03 13:37 Asia/Tokyo (UTC+09:00).");
    expect(text.indexOf("Now: ")).toBeLessThan(text.indexOf("## Current request"));
  });

  it("repeats the clock on persistent-session follow-ups that skip the bootstrap", () => {
    const text = prompt(false, new Date("2026-12-03T04:52:00Z"));

    expect(text).not.toContain("SYSTEM");
    expect(text).toContain("Now: Thursday 2026-12-03 13:52 Asia/Tokyo (UTC+09:00).");
  });

  it("falls back to America/New_York without a stored tz", () => {
    getUserSettingsMock.mockReturnValue(null);

    expect(prompt(true)).toContain(
      "Now: Wednesday 2026-12-02 23:37 America/New_York (UTC-05:00).",
    );
  });

  it("prefetches 'today' in the user's zone, not New York's", async () => {
    vi.useFakeTimers({ now: NOW });
    try {
      const plan = planRecentPrefetch("how was my sleep last night", coachTodayForUser(1));
      expect(plan).not.toBeNull();
      await preloadRecentContext(1, plan!);
    } finally {
      vi.useRealTimers();
    }

    // Tokyo is already on the 3rd; a sleep read-ahead covers the week to it.
    expect(executeToolMock).toHaveBeenCalledWith(
      "query_sleep",
      { start_date: "2026-11-27", end_date: "2026-12-03" },
      expect.anything(),
    );
  });
});
