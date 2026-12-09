import { describe, expect, it, vi } from "vitest";
import { getRecoveryRange } from "@/lib/db";
import { loadPlansPage } from "./page-data";

vi.mock("server-only", () => ({}));
vi.mock("@/lib/db", () => ({
  getRecoveryRange: vi.fn(),
  getWorkoutPlans: () => [],
  getWorkoutRowsRange: () => [],
  getWorkoutSourceMarkers: () => new Map(),
}));
vi.mock("@/lib/today-page", () => ({ loadTodayPage: () => ({ facts: null }) }));

describe("Plans recovery guidance", () => {
  it("uses the user's date and keeps older recovery separate from today's guidance", () => {
    vi.mocked(getRecoveryRange).mockReturnValue([
      { date: "2026-12-06", recovery_score: 82 },
    ] as ReturnType<typeof getRecoveryRange>);

    const result = loadPlansPage(17, { tz: "America/Los_Angeles" }, new Date("2026-12-09T03:00:00Z"));

    expect(getRecoveryRange).toHaveBeenCalledWith(17, "2026-12-02", "2026-12-08");
    expect(result.hero).toEqual({
      sentence: "Plans follow your recovery.",
      lead: "Last reading: 82% on Dec 6.",
      rest: "Today’s reading hasn’t arrived.",
    });
  });
});
