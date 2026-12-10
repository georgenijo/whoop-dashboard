import { describe, expect, it } from "vitest";
import { addDays, todayInTz } from "./calendarDate";

describe("date math across DST and boundaries", () => {
  it("addDays steps whole calendar days across DST transitions", () => {
    // US DST start 2026-03-08, end 2026-11-01; EU end 2026-10-25.
    expect(addDays("2026-03-08", -1)).toBe("2026-03-07");
    expect(addDays("2026-03-08", 1)).toBe("2026-03-09");
    expect(addDays("2026-11-01", 1)).toBe("2026-11-02");
    expect(addDays("2026-10-25", -1)).toBe("2026-10-24");
  });

  it("addDays crosses month, year and leap boundaries", () => {
    expect(addDays("2026-12-31", 1)).toBe("2027-01-01");
    expect(addDays("2027-01-01", -1)).toBe("2026-12-31");
    expect(addDays("2024-02-28", 1)).toBe("2024-02-29");
    expect(addDays("2024-03-01", -1)).toBe("2024-02-29");
  });

  it("todayInTz uses the user's zone, not UTC", () => {
    // 03:30Z on Nov 28 is still Nov 27 evening in New York, Nov 28 in Tokyo.
    const now = new Date("2026-11-28T03:30:00Z");
    expect(todayInTz(now, "America/New_York")).toBe("2026-11-27");
    expect(todayInTz(now, "Asia/Tokyo")).toBe("2026-11-28");
    expect(todayInTz(now, "UTC")).toBe("2026-11-28");
  });

  it("todayInTz falls back to UTC for an unknown zone", () => {
    expect(todayInTz(new Date("2026-11-28T03:30:00Z"), "Not/AZone")).toBe("2026-11-28");
  });
});
