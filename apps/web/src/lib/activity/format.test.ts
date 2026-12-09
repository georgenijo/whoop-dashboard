import { describe, expect, it } from "vitest";
import {
  addDaysKey,
  capitalizedNumber,
  climbText,
  compactDuration,
  count,
  daysBetween,
  distanceText,
  distanceWithUnit,
  duration,
  durationFigure,
  isDayKey,
  mondayOf,
  monthDay,
  numberWord,
  paceFromSecPerKm,
  paceFromTime,
  paceLabel,
  paceText,
  round,
  sportKind,
  sportName,
  weekRange,
  weekdayMonthDay,
} from "./format";

describe("distance and pace", () => {
  it("formats distance in the user's unit", () => {
    expect(distanceText(9414, "mi")).toBe("5.85");
    expect(distanceWithUnit(9414, "mi")).toBe("5.85 mi");
    expect(distanceWithUnit(19_800, "km", 1)).toBe("19.8 km");
    expect(distanceText(1_234_567, "km", 0)).toBe("1,235");
  });

  it("converts and formats pace", () => {
    expect(paceLabel("mi")).toBe("/mi");
    expect(paceLabel("km")).toBe("/km");
    expect(paceFromSecPerKm(300, "km")).toBe(300);
    expect(paceFromSecPerKm(300, "mi")).toBeCloseTo(482.8, 1);
    expect(paceFromTime(1800, 5000, "km")).toBe(360);
    expect(paceFromTime(0, 5000, "km")).toBeNull();
    expect(paceFromTime(1800, 0, "mi")).toBeNull();
    expect(paceText(836)).toBe("13:56");
    expect(paceText(605)).toBe("10:05");
    expect(paceText(0)).toBe("—");
    expect(paceText(Number.NaN)).toBe("—");
  });

  it("formats climb in feet or meters", () => {
    expect(climbText(85.6, "mi")).toBe("281 ft");
    expect(climbText(85.6, "km")).toBe("86 m");
  });
});

describe("durations and counts", () => {
  it("rounds half away from zero", () => {
    expect(round(2.5)).toBe(3);
    expect(round(-2.5)).toBe(-3);
    expect(round(2.4)).toBe(2);
  });

  it("spells durations", () => {
    expect(duration(88 * 60)).toBe("1 h 28 min");
    expect(duration(38 * 60)).toBe("38 min");
    expect(duration(7200)).toBe("2 h 00 min");
    expect(duration(-5)).toBe("0 min");
    expect(compactDuration(88 * 60)).toBe("1h 28m");
    expect(compactDuration(45 * 60)).toBe("45m");
    expect(compactDuration(7200)).toBe("2h");
  });

  it("gives a duration as a hero figure", () => {
    expect(durationFigure(38 * 60)).toEqual({ figure: "38", unit: "min" });
    expect(durationFigure(6.6 * 3600)).toEqual({ figure: "6.6", unit: "h" });
  });

  it("counts with a noun and spells small numbers", () => {
    expect(count(1, "run", "runs")).toBe("1 run");
    expect(count(5, "session", "sessions")).toBe("5 sessions");
    expect(numberWord(6)).toBe("six");
    expect(numberWord(21)).toBe("21");
    expect(capitalizedNumber(6)).toBe("Six");
  });
});

describe("sports", () => {
  it("names a sport", () => {
    expect(sportName("TRAIL_RUNNING")).toBe("Trail Running");
    expect(sportName("weightlifting")).toBe("Weightlifting");
    expect(sportName(null)).toBe("Workout");
  });

  it("sorts sports into run, walk and other", () => {
    expect(sportKind("Running")).toBe("run");
    expect(sportKind("treadmill_running")).toBe("run");
    expect(sportKind("Walking")).toBe("walk");
    expect(sportKind("Cycling")).toBe("other");
    expect(sportKind(undefined)).toBe("other");
  });
});

describe("calendar days", () => {
  it("adds days across month and year ends", () => {
    expect(addDaysKey("2026-12-30", 3)).toBe("2027-01-02");
    expect(addDaysKey("2026-03-01", -1)).toBe("2026-02-28");
    expect(daysBetween("2026-12-01", "2026-12-09")).toBe(8);
    expect(daysBetween("2026-12-09", "2026-12-01")).toBe(-8);
  });

  it("finds the Monday of a week, with Sunday closing it", () => {
    expect(mondayOf("2026-12-09")).toBe("2026-12-07"); // Wednesday
    expect(mondayOf("2026-12-07")).toBe("2026-12-07");
    expect(mondayOf("2026-12-13")).toBe("2026-12-07"); // Sunday
    expect(mondayOf("2026-12-14")).toBe("2026-12-14");
  });

  it("names days the same wherever the server runs", () => {
    expect(monthDay("2026-12-06")).toBe("Dec 6");
    expect(weekdayMonthDay("2026-12-06")).toBe("Sunday, December 6");
    expect(isDayKey("2026-12-06")).toBe(true);
    expect(isDayKey("yesterday")).toBe(false);
    expect(isDayKey(null)).toBe(false);
  });

  it("writes a week's range, once across a month", () => {
    expect(weekRange("2026-11-23", "2026-11-29")).toBe("November 23 to 29");
    expect(weekRange("2026-11-30", "2026-12-06")).toBe("November 30 to December 6");
    expect(weekRange("2026-11-30", "2026-12-06", true)).toBe("Nov 30 to Dec 6");
    expect(weekRange("2026-11-23", "2026-11-29", true)).toBe("Nov 23 to 29");
  });
});
