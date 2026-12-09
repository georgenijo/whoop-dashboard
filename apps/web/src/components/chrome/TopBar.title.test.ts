import { describe, expect, it } from "vitest";
import { drawsOwnTitle, titleForPath } from "./TopBar";

describe("titleForPath", () => {
  it("uses the exact title for top-level routes", () => {
    expect(titleForPath("/compare")).toBe("Compare periods");
    expect(titleForPath("/")).toBe("Today");
  });

  it("gives nested routes their section's title", () => {
    expect(titleForPath("/day/2026-11-27")).toBe("Day detail");
  });

  it("falls back to Today for unknown sections", () => {
    expect(titleForPath("/nope/x")).toBe("Today");
  });

  it("titles /data-health instead of falling back to Overview", () => {
    expect(titleForPath("/data-health")).toBe("Data health");
  });

  it("titles /share/today instead of falling back to Overview", () => {
    expect(titleForPath("/share/today")).toBe("Share today");
  });

  it("titles /day instead of falling back to Overview", () => {
    expect(titleForPath("/day")).toBe("Day detail");
    expect(titleForPath("/day/2026-11-27")).toBe("Day detail");
  });

  it("titles /sleep/regularity without changing /sleep", () => {
    expect(titleForPath("/sleep/regularity")).toBe("Sleep regularity");
    expect(titleForPath("/sleep")).toBe("Sleep");
  });

  it("titles the pages added in the Nov 27 frontier batch that still exist, never Overview", () => {
    const pages: Record<string, string> = {
      "/compare": "Compare periods",
      "/alerts": "Alerts",
      "/report": "Health report",
      "/day": "Day detail",
      "/day/2026-11-27": "Day detail",
    };
    for (const [path, title] of Object.entries(pages)) {
      expect(titleForPath(path)).toBe(title);
    }
  });
});

describe("drawsOwnTitle", () => {
  it("is true for Today, Plans, the Activity log and Year, a session, and a metric history", () => {
    for (const path of ["/", "/plans", "/activity", "/activity/year", "/workouts/abc-123", "/history/recovery"]) {
      expect(drawsOwnTitle(path)).toBe(true);
    }
  });

  it("is false for every page that still has the bar", () => {
    for (const path of ["/coach", "/settings", "/recovery/drivers", "/sleep/regularity", "/day/2026-11-27"]) {
      expect(drawsOwnTitle(path)).toBe(false);
    }
  });
});
