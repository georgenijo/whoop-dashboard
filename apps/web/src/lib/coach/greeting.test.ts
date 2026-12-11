import { describe, expect, it } from "vitest";
import { dayPart, firstName, greetingLine, hourIn } from "./greeting";

describe("greeting", () => {
  it("splits the day as the app does", () => {
    expect([4, 5, 11, 12, 16, 17, 21, 22, 0].map(dayPart)).toEqual([
      "late", "morning", "morning", "afternoon", "afternoon", "evening", "evening", "late", "late",
    ]);
  });

  it("greets by the time of day, and by first name when there is one", () => {
    expect(greetingLine(8)).toBe("Good morning.");
    expect(greetingLine(13)).toBe("Good afternoon.");
    expect(greetingLine(19)).toBe("Good evening.");
    expect(greetingLine(2)).toBe("Up late?");
    expect(greetingLine(8, "George Nijo")).toBe("Morning, George.");
    expect(greetingLine(2, "  George ")).toBe("Up late, George?");
    expect(greetingLine(19, "  ")).toBe("Good evening.");
    expect(firstName(null)).toBeNull();
  });

  it("reads the hour in the account's time zone", () => {
    const date = new Date("2026-12-11T03:30:00Z");
    expect(hourIn(date, "America/New_York")).toBe(22);
    expect(hourIn(date, "UTC")).toBe(3);
    expect(hourIn(date, "Asia/Kolkata")).toBe(9);
    expect(() => hourIn(date, "Not/AZone")).not.toThrow();
  });
});
