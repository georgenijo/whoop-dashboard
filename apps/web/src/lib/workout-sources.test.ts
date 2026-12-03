import { describe, expect, it } from "vitest";
import {
  buildWorkoutSourceMap,
  classifyWorkoutSources,
  type WorkoutSourceMarker,
} from "./workout-sources";

const WHOOP_ID = "99aabc24-ef23-41c2-a48f-bf4b2846f3a9";
const m = (source: string | null, hasHealthKitLink = false): WorkoutSourceMarker => ({
  source,
  hasHealthKitLink,
});

describe("classifyWorkoutSources", () => {
  it("whoop row (source 'whoop')", () => {
    expect(classifyWorkoutSources(WHOOP_ID, m("whoop"), false)).toEqual(["whoop"]);
  });

  it("whoop row with a null source or no marker at all", () => {
    expect(classifyWorkoutSources(WHOOP_ID, m(null), false)).toEqual(["whoop"]);
    expect(classifyWorkoutSources(WHOOP_ID, undefined, false)).toEqual(["whoop"]);
  });

  it("healthkit-only row", () => {
    expect(classifyWorkoutSources("hk:abc", m("healthkit"), false)).toEqual(["healthkit"]);
    // id prefix alone is enough even if the source column is missing
    expect(classifyWorkoutSources("hk:abc", m(null), false)).toEqual(["healthkit"]);
  });

  it("garmin-only row, by source or by id prefix, never also 'whoop'", () => {
    expect(classifyWorkoutSources("garmin:25251408343", m("garmin"), true)).toEqual(["garmin"]);
    expect(classifyWorkoutSources("garmin:1", m(null), false)).toEqual(["garmin"]);
  });

  it("whoop row linked to a garmin activity shows Whoop + Garmin", () => {
    expect(classifyWorkoutSources(WHOOP_ID, m("whoop"), true)).toEqual(["whoop", "garmin"]);
  });

  it("whoop row enriched by HealthKit shows Whoop + Apple Health (+ Garmin)", () => {
    expect(classifyWorkoutSources(WHOOP_ID, m("whoop", true), false)).toEqual(["whoop", "healthkit"]);
    expect(classifyWorkoutSources(WHOOP_ID, m("whoop", true), true)).toEqual([
      "whoop",
      "healthkit",
      "garmin",
    ]);
  });

  it("healthkit row linked to garmin shows Apple Health + Garmin", () => {
    expect(classifyWorkoutSources("hk:abc", m("healthkit", true), true)).toEqual([
      "healthkit",
      "garmin",
    ]);
  });
});

describe("buildWorkoutSourceMap", () => {
  it("keys every id and uses the linked set", () => {
    const map = buildWorkoutSourceMap(
      [WHOOP_ID, "w2", "hk:1"],
      new Map([["hk:1", m("healthkit")]]),
      new Set([WHOOP_ID]),
    );
    expect(map).toEqual({
      [WHOOP_ID]: ["whoop", "garmin"],
      w2: ["whoop"],
      "hk:1": ["healthkit"],
    });
  });
});
