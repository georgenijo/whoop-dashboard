import { describe, expect, it } from "vitest";
import { joinItems, readDuration, readLine, readSentence, runningText } from "./read-summary";

describe("readSentence", () => {
  it("names what Coach read, in the order the tools first appeared", () => {
    expect(
      readSentence([
        { name: "query_recovery", rows: 30 },
        { name: "query_sleep", rows: 7 },
        { name: "query_workouts", rows: 2 },
      ]),
    ).toBe("Read 30 days of recovery, 7 nights of sleep and 2 workouts.");
  });

  it("adds up calls of one tool and keeps singular units", () => {
    expect(
      readSentence([
        { name: "query_workouts", rows: 1 },
        { name: "query_workouts", rows: 0 },
        { name: "query_sleep", rows: 1 },
      ]),
    ).toBe("Read 1 workout and 1 night of sleep.");
  });

  it("says none when a read came back empty", () => {
    expect(readSentence([{ name: "query_recovery", rows: 0 }])).toBe("Read no recovery.");
  });

  it("caps the list with 'and N more'", () => {
    expect(
      readSentence([
        { name: "query_recovery", rows: 3 },
        { name: "query_sleep", rows: 3 },
        { name: "query_strain", rows: 3 },
        { name: "query_workouts", rows: 3 },
        { name: "query_naps", rows: 3 },
      ]),
    ).toBe("Read 3 days of recovery, 3 nights of sleep, 3 days of strain and 2 more.");
  });

  it("reports actions and failures separately from reads", () => {
    expect(
      readSentence([
        { name: "query_recovery", rows: 5 },
        { name: "save_workout_plan", rows: null },
        { name: "query_sleep", rows: null, failed: true },
        { name: "trigger_whoop_sync", rows: null, failed: true },
      ]),
    ).toBe("Read 5 days of recovery. Saved a workout plan. Syncing Whoop failed. Couldn’t read sleep.");
  });

  it("is null without tools", () => {
    expect(readSentence([])).toBeNull();
  });

  it("falls back to the tool's own words for an unknown tool", () => {
    expect(readSentence([{ name: "query_heart_zones", rows: 4 }])).toBe("Read 4 rows of heart zones.");
  });
});

describe("joinItems", () => {
  it("joins with commas and 'and'", () => {
    expect(joinItems(["a"], 3)).toBe("a");
    expect(joinItems(["a", "b"], 3)).toBe("a and b");
    expect(joinItems(["a", "b", "c"], 3)).toBe("a, b and c");
    expect(joinItems(["a", "b", "c", "d"], 3)).toBe("a, b, c and 1 more");
  });
});

describe("readLine", () => {
  it("gives a read a figure, a unit, a label and its duration", () => {
    expect(readLine({ name: "query_sleep", rows: 7, durationMs: 420 })).toEqual({
      figure: "7",
      unit: "nights",
      label: "Sleep",
      note: "420ms",
    });
  });

  it("marks a failed call and a missing row count", () => {
    expect(readLine({ name: "query_recovery", rows: null, failed: true, durationMs: 1200 })).toEqual({
      figure: "—",
      unit: null,
      label: "Recovery",
      note: "Failed. 1.2s",
    });
  });

  it("gives an action no figure", () => {
    expect(readLine({ name: "trigger_whoop_sync", rows: null })).toEqual({
      figure: "",
      unit: null,
      label: "Syncing Whoop",
      note: null,
    });
  });
});

describe("readDuration and runningText", () => {
  it("formats durations", () => {
    expect(readDuration(400)).toBe("400ms");
    expect(readDuration(4200)).toBe("4.2s");
    expect(readDuration(12_400)).toBe("12s");
    expect(readDuration(65_000)).toBe("1m 5s");
  });

  it("says what the running step is doing", () => {
    expect(runningText("query_workouts")).toBe("Reading workouts…");
    expect(runningText("trigger_whoop_sync")).toBe("Syncing Whoop…");
  });
});
