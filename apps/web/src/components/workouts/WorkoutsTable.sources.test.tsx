import { afterEach, describe, expect, it } from "vitest";
import { cleanup, render, screen, within } from "@testing-library/react";
import WorkoutsTable from "./WorkoutsTable";
import type { WorkoutRow } from "@/lib/db";
import type { WorkoutSource } from "@/lib/workout-sources";

function row(over: Partial<WorkoutRow>): WorkoutRow {
  return {
    id: "x",
    date: "2026-11-30",
    sport: "Running",
    duration_sec: 3600,
    avg_hr: 150,
    max_hr: 175,
    strain: 12,
    kilojoule: 2500,
    distance_m: 10_000,
    zone_0_ms: 0,
    zone_1_ms: 600_000,
    zone_2_ms: 1_200_000,
    zone_3_ms: 0,
    zone_4_ms: 0,
    zone_5_ms: 0,
    start_utc: null,
    end_utc: null,
    ...over,
  };
}

afterEach(cleanup);

describe("WorkoutsTable source badges", () => {
  const rows = [
    row({ id: "merged" }),
    row({ id: "whoop-only", date: "2026-11-29" }),
    row({ id: "hk:1", date: "2026-11-28" }),
    row({ id: "garmin:1", date: "2026-11-27" }),
  ];
  const sources: Record<string, WorkoutSource[]> = {
    merged: ["whoop", "garmin"],
    "whoop-only": ["whoop"],
    "hk:1": ["healthkit"],
    "garmin:1": ["garmin"],
  };

  it("renders one badge per source on every row, with the matching class", () => {
    render(<WorkoutsTable rows={rows} sources={sources} />);
    const labels = (id: string) =>
      within(screen.getAllByRole("link").find((l) => l.getAttribute("href") === `/workouts/${id}`)!)
        .getAllByTestId("workout-sources")[0]
        .textContent;
    expect(labels("merged")).toBe("WhoopGarmin");
    expect(labels("whoop-only")).toBe("Whoop");
    expect(labels("hk:1")).toBe("Apple Health");
    expect(labels("garmin:1")).toBe("Garmin");

    const garmin = screen.getAllByText("Garmin").map((e) => e.closest(".source-badge")!);
    expect(garmin).toHaveLength(2);
    for (const b of garmin) {
      expect(b).toHaveClass("sm", "garmin");
      expect(b).not.toHaveClass("healthkit");
    }
    expect(screen.getByText("Apple Health").closest(".source-badge")).toHaveClass("healthkit", "sm");
    const whoop = screen.getAllByText("Whoop").map((e) => e.closest(".source-badge")!);
    expect(whoop).toHaveLength(2);
    for (const b of whoop) expect(b).not.toHaveClass("garmin", "healthkit");
  });

  it("renders no badges when `sources` is not provided", () => {
    render(<WorkoutsTable rows={rows} />);
    expect(screen.queryByTestId("workout-sources")).toBeNull();
  });
});
