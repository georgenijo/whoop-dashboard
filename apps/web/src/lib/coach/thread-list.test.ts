import { describe, expect, it } from "vitest";
import {
  filterThreads,
  plainPreview,
  renamedTitle,
  threadBucket,
  threadSections,
  threadTitle,
} from "./thread-list";

const NY = "America/New_York";

function thread(id: number, title: string | null, updated_at: string, last_preview: string | null = null) {
  return { id, title, updated_at, last_preview };
}

describe("plainPreview", () => {
  it("reads a reply's start as one plain line", () => {
    expect(
      plainPreview("## Your week\n\n- **Monday:** rest\n- Tuesday: [easy run](https://x.test) `40 min`\n> Keep it _easy_."),
    ).toBe("Your week Monday: rest Tuesday: easy run 40 min Keep it easy.");
  });

  it("skips tables and code fences and keeps snake_case words", () => {
    expect(plainPreview("| a | b |\n|---|---|\n```\ncode\n```\nquery_recovery read 7 days")).toBe(
      "code query_recovery read 7 days",
    );
  });

  it("is nothing for an empty message", () => {
    expect(plainPreview(null)).toBeNull();
    expect(plainPreview("  \n# \n")).toBeNull();
  });

  it("stops near the limit", () => {
    const long = Array.from({ length: 200 }, (_, i) => `line ${i}`).join("\n");
    expect(plainPreview(long, 40)!.length).toBeLessThan(60);
  });
});

describe("filterThreads", () => {
  const threads = [
    thread(1, "Café run", "2026-12-10 12:00:00", "How did I sleep?"),
    thread(2, "Strain balance", "2026-12-09 12:00:00", "**Recovery** is _climbing_"),
    thread(3, null, "2026-12-08 12:00:00", null),
  ];

  it("matches the title or the preview, ignoring case and accents", () => {
    expect(filterThreads(threads, "cafe").map((t) => t.id)).toEqual([1]);
    expect(filterThreads(threads, "SLEEP").map((t) => t.id)).toEqual([1]);
    expect(filterThreads(threads, "recovery is climbing").map((t) => t.id)).toEqual([2]);
    expect(filterThreads(threads, "untitled").map((t) => t.id)).toEqual([3]);
  });

  it("keeps every thread for an empty query and none for a miss", () => {
    expect(filterThreads(threads, "  ")).toHaveLength(3);
    expect(filterThreads(threads, "marathon")).toHaveLength(0);
  });
});

describe("day headings", () => {
  // 10:30 PM on Dec 10 in New York is already Dec 11 in UTC.
  const now = new Date("2026-12-11T03:30:00Z");

  it("reads calendar days in the account's time zone", () => {
    expect(threadBucket("2026-12-10 14:00:00", now, NY)).toBe("today");
    expect(threadBucket("2026-12-10 04:59:00", now, NY)).toBe("yesterday");
    expect(threadBucket("2026-12-10 04:59:00", now, "UTC")).toBe("yesterday");
    expect(threadBucket("2026-12-11 03:00:00", now, "UTC")).toBe("today");
  });

  it("buckets by days before today", () => {
    expect(threadBucket("2026-12-12 12:00:00", now, NY)).toBe("today");
    expect(threadBucket("2026-12-03 18:00:00", now, NY)).toBe("previousWeek");
    expect(threadBucket("2026-12-02 18:00:00", now, NY)).toBe("previousMonth");
    expect(threadBucket("2026-11-10 18:00:00", now, NY)).toBe("previousMonth");
    expect(threadBucket("2026-11-09 18:00:00", now, NY)).toBe("older");
    expect(threadBucket("not a date", now, NY)).toBe("older");
  });

  it("lists non-empty sections in order, newest first", () => {
    const sections = threadSections(
      [
        thread(1, "Old", "2026-01-01 12:00:00"),
        thread(2, "Earlier today", "2026-12-10 14:00:00"),
        thread(3, "Just now", "2026-12-11T03:00:00Z"),
        thread(4, "Last week", "2026-12-05 12:00:00"),
      ],
      now,
      NY,
    );
    expect(sections.map((s) => s.title)).toEqual(["Today", "Previous 7 days", "Older"]);
    expect(sections[0].threads.map((t) => t.id)).toEqual([3, 2]);
  });

  it("falls back to the runtime's zone for an unknown name", () => {
    expect(() => threadBucket("2026-12-10 14:00:00", now, "Not/AZone")).not.toThrow();
  });
});

describe("renamedTitle", () => {
  it("saves a trimmed title with single spaces", () => {
    expect(renamedTitle("  Long   run\tbuild ", "Old")).toBe("Long run build");
  });

  it("saves nothing that is empty, unchanged or too long", () => {
    expect(renamedTitle("   ", "Old")).toBeNull();
    expect(renamedTitle(" Old ", "Old")).toBeNull();
    expect(renamedTitle("x".repeat(121), "Old")).toBeNull();
    expect(renamedTitle("x".repeat(120), "Old")).toHaveLength(120);
  });

  it("calls an untitled thread what the app calls it", () => {
    expect(threadTitle({ title: "  " })).toBe("Untitled thread");
  });
});
