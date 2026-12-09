import { describe, expect, it } from "vitest";
import { weekTitle } from "./week-title";

describe("weekTitle", () => {
  it("names a week inside one month", () => {
    expect(weekTitle("2026-11-23")).toBe("November 23 to 29");
  });
  it("names both months when the week crosses one, and the year end", () => {
    expect(weekTitle("2026-11-30")).toBe("November 30 to December 6");
    expect(weekTitle("2026-12-28")).toBe("December 28 to January 3");
  });
});
