import { describe, expect, it } from "vitest";
import {
  addLocalTimestamps,
  DEFAULT_COACH_TIME_ZONE,
  formatLocalIso,
  formatNowLine,
  localDate,
  resolveCoachTimeZone,
  utcOffsetLabel,
} from "./local-time";

const NY = "America/New_York";

describe("resolveCoachTimeZone", () => {
  it("keeps a valid IANA zone", () => {
    expect(resolveCoachTimeZone("Asia/Kolkata")).toBe("Asia/Kolkata");
    expect(resolveCoachTimeZone("  Europe/London ")).toBe("Europe/London");
  });

  it.each([null, undefined, "", "   ", "Not/AZone", "garbage"])(
    "falls back to America/New_York for %j",
    (value) => {
      expect(resolveCoachTimeZone(value)).toBe(DEFAULT_COACH_TIME_ZONE);
      expect(DEFAULT_COACH_TIME_ZONE).toBe(NY);
    },
  );
});

describe("formatLocalIso", () => {
  it("converts UTC to the zone's wall clock", () => {
    expect(formatLocalIso("2026-11-26T07:49:03.850Z", NY)).toBe("2026-11-26T02:49:03");
  });

  it("returns null for empty or unparseable input and bad zones", () => {
    expect(formatLocalIso(null, NY)).toBeNull();
    expect(formatLocalIso("", NY)).toBeNull();
    expect(formatLocalIso("not a date", NY)).toBeNull();
    expect(formatLocalIso("2026-11-26T07:49:03Z", "Not/AZone")).toBeNull();
  });

  it("never renders midnight as 24:00", () => {
    expect(formatLocalIso("2026-12-03T05:00:00Z", NY)).toBe("2026-12-03T00:00:00");
  });

  it("is DST-correct around the spring-forward gap (2026-03-08, NY)", () => {
    // 06:59Z is 01:59 EST; one minute later the clock jumps to 03:00 EDT.
    expect(formatLocalIso("2026-03-08T06:59:00Z", NY)).toBe("2026-03-08T01:59:00");
    expect(formatLocalIso("2026-03-08T07:00:00Z", NY)).toBe("2026-03-08T03:00:00");
  });

  it("is DST-correct around the fall-back overlap (2026-11-01, NY)", () => {
    // 05:30Z is 01:30 EDT; 06:30Z is the repeated 01:30, now EST.
    expect(formatLocalIso("2026-11-01T05:30:00Z", NY)).toBe("2026-11-01T01:30:00");
    expect(formatLocalIso("2026-11-01T06:30:00Z", NY)).toBe("2026-11-01T01:30:00");
    expect(formatLocalIso("2026-11-01T07:00:00Z", NY)).toBe("2026-11-01T02:00:00");
  });
});

describe("utcOffsetLabel and formatNowLine", () => {
  it("labels the offset on both sides of DST", () => {
    expect(utcOffsetLabel(new Date("2026-12-03T04:37:00Z"), NY)).toBe("UTC-05:00");
    expect(utcOffsetLabel(new Date("2026-07-03T04:37:00Z"), NY)).toBe("UTC-04:00");
    expect(utcOffsetLabel(new Date("2026-03-08T06:59:00Z"), NY)).toBe("UTC-05:00");
    expect(utcOffsetLabel(new Date("2026-03-08T07:00:00Z"), NY)).toBe("UTC-04:00");
  });

  it("handles half-hour and zero offsets", () => {
    expect(utcOffsetLabel(new Date("2026-12-03T00:00:00Z"), "Asia/Kolkata")).toBe("UTC+05:30");
    expect(utcOffsetLabel(new Date("2026-12-03T00:00:00Z"), "UTC")).toBe("UTC+00:00");
  });

  it("renders the weekday, local date and time, zone and offset", () => {
    expect(formatNowLine(new Date("2026-12-03T04:37:00Z"), NY)).toBe(
      "Now: Wednesday 2026-12-02 23:37 America/New_York (UTC-05:00)",
    );
  });

  it("uses the user's zone, which can be on a different calendar day than UTC", () => {
    // Same instant: Wednesday night in New York, already Thursday in Tokyo.
    const now = new Date("2026-12-03T04:37:00Z");
    expect(formatNowLine(now, "Asia/Tokyo")).toBe(
      "Now: Thursday 2026-12-03 13:37 Asia/Tokyo (UTC+09:00)",
    );
    expect(localDate(now, NY)).toBe("2026-12-02");
    expect(localDate(now, "Asia/Tokyo")).toBe("2026-12-03");
  });
});

describe("addLocalTimestamps", () => {
  it("adds <field>_local next to UTC timestamps and keeps the UTC field", () => {
    const out = addLocalTimestamps(
      {
        date: "2026-11-26",
        cycle_start: "2026-11-26T07:49:03.850Z",
        cycle_end: null,
        updated_at: "2026-11-26T14:14:00.000Z",
        steps: 4200,
      },
      NY,
    );
    expect(out).toEqual({
      date: "2026-11-26",
      cycle_start: "2026-11-26T07:49:03.850Z",
      cycle_start_local: "2026-11-26T02:49:03",
      cycle_end: null,
      updated_at: "2026-11-26T14:14:00.000Z",
      updated_at_local: "2026-11-26T09:14:00",
      steps: 4200,
    });
  });

  it("maps *_utc fields to *_local", () => {
    expect(
      addLocalTimestamps({ start_utc: "2026-05-13T12:00:00.000Z" }, NY),
    ).toEqual({
      start_utc: "2026-05-13T12:00:00.000Z",
      start_local: "2026-05-13T08:00:00",
    });
  });

  it("walks nested objects and arrays, including _meta", () => {
    const out = addLocalTimestamps(
      {
        rows: [{ cycle_start: "2026-11-26T07:49:03Z", tags: ["2026-11-26T07:49:03Z"] }],
        steps: {
          rows: [{ fetched_at: "2026-11-26T14:14:00Z" }],
          _meta: { fetched_at: "2026-11-26T14:15:00Z", source: "whoop" },
        },
      },
      NY,
    ) as {
      rows: Array<Record<string, unknown>>;
      steps: { rows: Array<Record<string, unknown>>; _meta: Record<string, unknown> };
    };
    expect(out.rows[0].cycle_start_local).toBe("2026-11-26T02:49:03");
    // A bare string inside an array has no field name to hang a sibling on.
    expect(out.rows[0].tags).toEqual(["2026-11-26T07:49:03Z"]);
    expect(out.steps.rows[0].fetched_at_local).toBe("2026-11-26T09:14:00");
    expect(out.steps._meta.fetched_at_local).toBe("2026-11-26T09:15:00");
    expect(out.steps._meta.source).toBe("whoop");
  });

  it("decorates a top-level array of rows", () => {
    const out = addLocalTimestamps(
      [{ created_at: "2026-06-21T00:00:00.000Z" }, { created_at: null }],
      NY,
    );
    expect(out).toEqual([
      { created_at: "2026-06-21T00:00:00.000Z", created_at_local: "2026-06-20T20:00:00" },
      { created_at: null },
    ]);
  });

  it("leaves null values, dates, naive timestamps and other strings alone", () => {
    const input = {
      a: null,
      date: "2026-11-26",
      start_local: "2026-11-26T02:49:03",
      note: "slept until 2026-11-26T07:49:03Z maybe",
      n: 3,
      flag: true,
    };
    expect(addLocalTimestamps(input, NY)).toEqual(input);
  });

  it("never overwrites or duplicates an existing _local key", () => {
    const input = {
      start_utc: "2026-05-13T12:00:00.000Z",
      start_local: "2026-05-13T21:30:00", // already present (query_workouts)
      updated_at: "2026-05-13T12:00:00.000Z",
      updated_at_local: null,
    };
    const out = addLocalTimestamps(input, NY) as Record<string, unknown>;
    expect(out.start_local).toBe("2026-05-13T21:30:00");
    expect(out.updated_at_local).toBeNull();
    expect(Object.keys(out).sort()).toEqual(Object.keys(input).sort());
  });

  it("does not mutate its input and returns it untouched when there is nothing to add", () => {
    const withTs = { at: "2026-11-26T07:49:03Z" };
    const before = JSON.stringify(withTs);
    addLocalTimestamps(withTs, NY);
    expect(JSON.stringify(withTs)).toBe(before);

    const plain = { rows: [{ date: "2026-11-26", hrv: 61 }] };
    expect(addLocalTimestamps(plain, NY)).toBe(plain);
  });

  it("passes primitives through and tolerates a bad zone", () => {
    expect(addLocalTimestamps(null, NY)).toBeNull();
    expect(addLocalTimestamps("2026-11-26T07:49:03Z", NY)).toBe("2026-11-26T07:49:03Z");
    expect(addLocalTimestamps(5, NY)).toBe(5);
    const bad = { at: "2026-11-26T07:49:03Z" };
    expect(addLocalTimestamps(bad, "Not/AZone")).toEqual(bad);
  });

  it("converts across DST boundaries per timestamp", () => {
    const out = addLocalTimestamps(
      {
        before: "2026-03-08T06:59:00Z",
        after: "2026-03-08T07:00:00Z",
        fall_before: "2026-11-01T05:59:00Z",
        fall_after: "2026-11-01T06:00:00Z",
      },
      NY,
    ) as Record<string, string>;
    expect(out.before_local).toBe("2026-03-08T01:59:00");
    expect(out.after_local).toBe("2026-03-08T03:00:00");
    expect(out.fall_before_local).toBe("2026-11-01T01:59:00");
    expect(out.fall_after_local).toBe("2026-11-01T01:00:00");
  });

  it("accepts explicit offsets and stays cheap on a large payload", () => {
    expect(
      addLocalTimestamps({ at: "2026-11-26T02:49:03-05:00" }, NY),
    ).toMatchObject({ at_local: "2026-11-26T02:49:03" });

    const rows = Array.from({ length: 5_000 }, (_, i) => ({
      cycle_start: `2026-11-26T07:${String(i % 60).padStart(2, "0")}:00Z`,
      updated_at: "2026-11-26T14:14:00Z",
    }));
    const started = performance.now();
    const out = addLocalTimestamps(rows, NY);
    expect(performance.now() - started).toBeLessThan(1_000);
    expect(out).toHaveLength(5_000);
    expect(out[0]).toHaveProperty("cycle_start_local");
  });
});
