import { describe, expect, it } from "vitest";
import { drawsOwnTitle, titleForPath } from "./TopBar";

describe("titleForPath", () => {
  it("uses the exact title for top-level routes", () => {
    expect(titleForPath("/logs")).toBe("Logs");
    expect(titleForPath("/")).toBe("Today");
  });

  it("gives nested routes their section's title", () => {
    expect(titleForPath("/logs/x")).toBe("Logs");
  });

  it("falls back to Today for unknown sections", () => {
    expect(titleForPath("/nope/x")).toBe("Today");
  });
});

describe("drawsOwnTitle", () => {
  it("is true for Today, Plans, the Activity log and Year, a session, and a metric history", () => {
    for (const path of ["/", "/plans", "/activity", "/activity/year", "/workouts/abc-123", "/history/recovery"]) {
      expect(drawsOwnTitle(path)).toBe(true);
    }
  });

  it("is false for every page that still has the bar", () => {
    for (const path of ["/coach", "/settings", "/logs", "/perf"]) {
      expect(drawsOwnTitle(path)).toBe(false);
    }
  });
});
