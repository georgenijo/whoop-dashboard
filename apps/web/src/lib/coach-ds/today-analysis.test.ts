import { describe, expect, it } from "vitest";
import { REVIEW_PROMPTS, reviewPrompt, todayAnalysis } from "./today-analysis";

const NOW = new Date("2026-12-10T17:00:00Z"); // 12:00 in New York
const tz = "America/New_York";

describe("reviewPrompt", () => {
  it("asks about the brief, the readings, or what is missing, as the app does", () => {
    expect(reviewPrompt({ isFallback: false, hasCurrentAnalysis: true })).toBe(REVIEW_PROMPTS.brief);
    expect(reviewPrompt({ isFallback: false, hasCurrentAnalysis: false })).toBe(REVIEW_PROMPTS.readings);
    expect(reviewPrompt({ isFallback: true, hasCurrentAnalysis: true })).toBe(REVIEW_PROMPTS.fallback);
  });
});

describe("todayAnalysis", () => {
  it("is nothing without written words", () => {
    expect(todayAnalysis(null, { tz, now: NOW })).toBeNull();
    expect(todayAnalysis({ text: "  ", createdAt: null, isCurrent: true }, { tz, now: NOW })).toBeNull();
  });

  it("names today's analysis and when it was written, in the reader's zone", () => {
    const analysis = todayAnalysis(
      { text: "Easy day.", createdAt: "2026-12-10 07:35:00", isCurrent: true },
      { tz, now: NOW },
    );
    expect(analysis).toMatchObject({
      link: "Today’s analysis",
      title: "Today’s analysis",
      written: "Written today at 2:35 AM.",
      text: "Easy day.",
    });
  });

  it("dates an older analysis and says newer data has arrived", () => {
    const analysis = todayAnalysis(
      { text: "Rest.", createdAt: "2026-12-04T03:00:00Z", isCurrent: false },
      { tz, now: NOW },
    );
    // 3:00 UTC on the 4th is still the 3rd in New York.
    expect(analysis).toMatchObject({
      link: "Last analysis, Dec 3",
      title: "Last analysis",
      written: "Written Thu, Dec 3. Newer data has arrived since.",
    });
  });

  it("is a stale analysis from earlier today too, without a date in its link", () => {
    const analysis = todayAnalysis(
      { text: "Rest.", createdAt: "2026-12-10 13:00:00", isCurrent: false },
      { tz, now: NOW },
    );
    expect(analysis?.link).toBe("Last analysis, Dec 10");
    expect(analysis?.written).toBe("Written today at 8:00 AM. Newer data has arrived since.");
    expect(todayAnalysis({ text: "Rest.", createdAt: null, isCurrent: false }, { tz, now: NOW })).toMatchObject({
      link: "Last analysis",
      written: "Newer data has arrived since this was written.",
    });
  });
});
