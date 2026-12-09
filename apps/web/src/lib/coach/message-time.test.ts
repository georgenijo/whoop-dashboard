import { describe, expect, it } from "vitest";
import { formatMessageTime, parseMessageTime } from "./message-time";

const zone = "America/New_York";
const now = new Date("2026-12-09T21:30:00Z"); // 4:30 PM in New York

describe("formatMessageTime", () => {
  it("says Today and Yesterday by the reader's calendar day", () => {
    expect(formatMessageTime("2026-12-09T21:12:00Z", now, zone)?.label).toBe("Today 4:12 PM");
    expect(formatMessageTime("2026-12-08T14:03:00Z", now, zone)?.label).toBe("Yesterday 9:03 AM");
    // 11:30 PM on the 8th in New York is already the 9th in UTC.
    expect(formatMessageTime("2026-12-09T04:30:00Z", now, zone)?.label).toBe("Yesterday 11:30 PM");
  });

  it("gives the date for older messages, and the year only when it differs", () => {
    expect(formatMessageTime("2026-12-03T21:12:00Z", now, zone)?.label).toBe("Dec 3, 4:12 PM");
    expect(formatMessageTime("2025-12-03T21:12:00Z", now, zone)?.label).toBe("Dec 3, 2025, 4:12 PM");
  });

  it("offers the long form for a tooltip", () => {
    expect(formatMessageTime("2026-12-09T21:12:00Z", now, zone)?.full).toBe(
      "Wednesday, December 9, 2026 at 4:12 PM",
    );
  });

  it("reads SQLite's naive timestamps as UTC and rejects junk", () => {
    expect(parseMessageTime("2026-12-09 21:12:00")?.toISOString()).toBe("2026-12-09T21:12:00.000Z");
    expect(formatMessageTime("not a date", now, zone)).toBeNull();
    expect(formatMessageTime(undefined, now, zone)).toBeNull();
  });
});
