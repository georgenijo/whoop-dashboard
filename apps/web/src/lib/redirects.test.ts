import { describe, expect, it } from "vitest";
import { REMOVED_PAGE_REDIRECTS } from "./redirects";

const find = (source: string) => REMOVED_PAGE_REDIRECTS.find((r) => r.source === source);

describe("removed page redirects", () => {
  it("sends the training pages to the Activity log", () => {
    for (const source of ["/workouts", "/weekly", "/load", "/stats", "/stats/:sport"]) {
      expect(find(source)?.destination).toBe("/activity");
    }
  });

  it("sends records and year to the year page", () => {
    expect(find("/records")?.destination).toBe("/activity/year");
    expect(find("/year")?.destination).toBe("/activity/year");
  });

  it("sends the daily metric pages to their history", () => {
    for (const metric of ["recovery", "sleep", "strain", "steps"]) {
      expect(find(`/${metric}`)?.destination).toBe(`/history/${metric}`);
    }
  });

  it("is permanent and leaves pages that still exist alone", () => {
    expect(REMOVED_PAGE_REDIRECTS.every((r) => r.permanent)).toBe(true);
    const sources = REMOVED_PAGE_REDIRECTS.map((r) => r.source);
    expect(sources).not.toContain("/recovery/drivers");
    expect(sources).not.toContain("/sleep/regularity");
    expect(sources.some((s) => s.startsWith("/workouts/"))).toBe(false);
    expect(sources.some((s) => s.includes("*"))).toBe(false);
  });
});
