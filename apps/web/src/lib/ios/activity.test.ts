import { describe, expect, it } from "vitest";
import { dateInTz, isRunSport, newestWeekStart, weekStart } from "./activity";

describe("weekStart", () => {
  it("returns the Monday of the calendar week for every weekday", () => {
    // 2026-12-07 is a Monday.
    for (const d of ["2026-12-07", "2026-12-08", "2026-12-10", "2026-12-13"]) {
      expect(weekStart(d)).toBe("2026-12-07");
    }
    expect(weekStart("2026-12-14")).toBe("2026-12-14");
  });

  it("crosses month and year boundaries", () => {
    expect(weekStart("2027-01-01")).toBe("2026-12-28"); // Friday
    expect(weekStart("2026-03-01")).toBe("2026-02-23"); // Sunday
  });
});

describe("newestWeekStart", () => {
  it("is the current week with no before, and the last Monday before `before`", () => {
    expect(newestWeekStart("2026-12-08", null)).toBe("2026-12-07");
    expect(newestWeekStart("2026-12-08", "2026-12-07")).toBe("2026-11-30");
    expect(newestWeekStart("2026-12-08", "2026-12-08")).toBe("2026-12-07");
    expect(newestWeekStart("2026-12-08", "2030-01-01")).toBe("2026-12-07");
  });
});

describe("dateInTz", () => {
  it("uses the local calendar day, with a UTC fallback for a bad zone", () => {
    const late = new Date("2026-12-07T03:30:00Z");
    expect(dateInTz(late, "America/New_York")).toBe("2026-12-06");
    expect(dateInTz(late, "UTC")).toBe("2026-12-07");
    expect(dateInTz(late, "Not/AZone")).toBe("2026-12-07");
  });
});

describe("isRunSport", () => {
  it("matches running in any case and rejects other sports", () => {
    expect(isRunSport("running")).toBe(true);
    expect(isRunSport("Running")).toBe(true);
    expect(isRunSport("walking")).toBe(false);
    expect(isRunSport("cycling")).toBe(false);
    expect(isRunSport(null)).toBe(false);
  });
});
