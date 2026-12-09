import { describe, expect, it } from "vitest";
import {
  dailyReadings,
  dayTitle,
  numberText,
  readingNearestToUnit,
  readingValueText,
  type Reading,
} from "./landform-readings";

const samples = [
  { day: 0, value: 62 },
  { day: 3, value: 55 },
  { day: 4, value: 40.5 },
  { day: 29, value: 71 },
];

describe("dailyReadings", () => {
  const r = dailyReadings(samples, 30, "2026-12-09", "%");

  it("titles each unit with its calendar day, the last being the last day", () => {
    expect(r.days).toBe(30);
    expect(r.readings.map((x) => x.title)).toEqual(["Tue, Nov 10", "Fri, Nov 13", "Sat, Nov 14", "Wed, Dec 9"]);
  });

  it("keeps the raw value, not the smoothed ridge, and sorts oldest first", () => {
    const shuffled = dailyReadings([...samples].reverse(), 30, "2026-12-09", "%");
    expect(shuffled.readings.map((x) => x.unit)).toEqual([0, 3, 4, 29]);
    expect(dailyReadings(samples, 30, "2026-12-09", "%", 1).readings[2].figure).toBe("40.5");
    expect(r.readings[2].figure).toBe("41"); // rounded for display only
  });

  it("drops units outside the window and values that aren't numbers", () => {
    const bad = dailyReadings(
      [
        { day: -1, value: 1 },
        { day: 30, value: 2 },
        { day: 1.5, value: 3 },
        { day: 5, value: Number.NaN },
        { day: 6, value: 4 },
      ],
      30,
      "2026-12-09",
      null,
    );
    expect(bad.readings.map((x) => x.unit)).toEqual([6]);
  });
});

describe("reading lookups", () => {
  const readings = dailyReadings(samples, 30, "2026-12-09", "%");

  it("finds the reading on a unit, or the nearest, the newer of two equally near", () => {
    expect(readingNearestToUnit(readings, 3)?.unit).toBe(3);
    expect(readingNearestToUnit(readings, 2)?.unit).toBe(3); // 3 is nearer than 0
    expect(readingNearestToUnit({ days: 30, readings: readings.readings.filter((x) => x.unit !== 4) }, 1)?.unit).toBe(0);
    const tie = dailyReadings([{ day: 2, value: 1 }, { day: 6, value: 2 }], 30, "2026-12-09", null);
    expect(readingNearestToUnit(tie, 4)?.unit).toBe(6);
    expect(readingNearestToUnit({ days: 30, readings: [] }, 4)).toBeNull();
  });

  it("writes a value with its unit", () => {
    const base: Reading = { unit: 0, figure: "63", unitText: "%", title: "" };
    expect(readingValueText(base)).toBe("63%");
    expect(readingValueText({ ...base, figure: "8.4", unitText: "mi" })).toBe("8.4 mi");
    expect(readingValueText({ ...base, figure: "6,240", unitText: null })).toBe("6,240");
  });

  it("formats numbers and days", () => {
    expect(numberText(6240, 0)).toBe("6,240");
    expect(numberText(8.4, 2)).toBe("8.40");
    expect(dayTitle("2026-12-02")).toBe("Wed, Dec 2");
  });
});
