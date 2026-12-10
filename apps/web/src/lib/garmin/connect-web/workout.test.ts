// @vitest-environment node
import { readFileSync } from "node:fs";
import path from "node:path";
import { describe, expect, it, vi } from "vitest";

vi.mock("server-only", () => ({}));

import { EASY_RUN_INPUT, THREE_MILE_REPEATS_INPUT, TWO_BLOCKS_INPUT } from "./__fixtures__/inputs";
import { toGarminWorkoutJson } from "./workout-json";
import {
  estimateDurationSeconds,
  parseStructuredWorkout,
  WorkoutValidationError,
} from "./workout-model";

const golden = (file: string) =>
  JSON.parse(readFileSync(path.join(__dirname, "__fixtures__", file), "utf8")) as unknown;

describe("toGarminWorkoutJson (golden fixtures)", () => {
  it("easy run: steady step with an HR zone, lap-button cooldown", () => {
    const w = parseStructuredWorkout(EASY_RUN_INPUT, "km");
    expect(toGarminWorkoutJson("Easy run", w)).toEqual(golden("easy-run.garmin.json"));
  });

  it("3 x 1 mi at a pace range with jog recoveries", () => {
    const w = parseStructuredWorkout(THREE_MILE_REPEATS_INPUT, "mi");
    expect(toGarminWorkoutJson("3 x 1 mi threshold", w)).toEqual(golden("three-mile-repeats.garmin.json"));
  });

  it("two repeat blocks, distance steps, HR range, lap-button rest", () => {
    const w = parseStructuredWorkout(TWO_BLOCKS_INPUT, "km");
    expect(toGarminWorkoutJson("Track mix", w)).toEqual(golden("two-repeat-blocks.garmin.json"));
  });

  it("numbers steps depth-first and links repeat children to their group", () => {
    const json = toGarminWorkoutJson("t", parseStructuredWorkout(TWO_BLOCKS_INPUT, "km")) as {
      workoutSegments: { workoutSteps: { stepOrder: number; childStepId: number | null; workoutSteps?: { stepOrder: number; childStepId: number }[] }[] }[];
    };
    const top = json.workoutSegments[0].workoutSteps;
    expect(top.map((s) => s.stepOrder)).toEqual([1, 2, 5, 6, 9]);
    expect(top[1].childStepId).toBe(1);
    expect(top[1].workoutSteps?.map((c) => [c.stepOrder, c.childStepId])).toEqual([[3, 1], [4, 1]]);
    expect(top[3].childStepId).toBe(2);
    expect(top[3].workoutSteps?.map((c) => c.stepOrder)).toEqual([7, 8]);
  });
});

describe("parseStructuredWorkout", () => {
  it("stores SI: miles to meters and per-mile pace to m/s", () => {
    const w = parseStructuredWorkout(THREE_MILE_REPEATS_INPUT, "mi");
    const repeat = w.steps[1];
    if (repeat.kind !== "repeat") throw new Error("expected a repeat");
    const rep = repeat.steps[0];
    expect(rep.end).toEqual({ type: "distance", meters: 1609.3 });
    expect(rep.target).toEqual({ type: "pace", min_mps: 3.5763, max_mps: 3.7427 });
  });

  it("uses the user's unit when a step leaves it out", () => {
    const step = { kind: "interval", end: { type: "distance", distance: 5 }, target: { type: "pace", pace_fast: "5:00", pace_slow: "5:10" } };
    const km = parseStructuredWorkout({ sport: "running", steps: [step] }, "km").steps[0];
    const mi = parseStructuredWorkout({ sport: "running", steps: [step] }, "mi").steps[0];
    if (km.kind === "repeat" || mi.kind === "repeat") throw new Error("flat");
    expect(km.end).toEqual({ type: "distance", meters: 5000 });
    expect(mi.end).toEqual({ type: "distance", meters: 8046.7 });
    expect(km.target).toEqual({ type: "pace", min_mps: 3.2258, max_mps: 3.3333 });
    expect(mi.target?.type === "pace" && mi.target.max_mps).toBeCloseTo(1609.344 / 300, 3);
  });

  const bad: [string, unknown][] = [
    ["a non-object", "run"],
    ["an unknown sport", { sport: "swimming", steps: [{ kind: "interval", end: { type: "lap_button" } }] }],
    ["no steps", { sport: "running", steps: [] }],
    ["an unknown step kind", { sport: "running", steps: [{ kind: "sprint", end: { type: "lap_button" } }] }],
    ["a step without an end", { sport: "running", steps: [{ kind: "interval" }] }],
    ["a time under five seconds", { sport: "running", steps: [{ kind: "interval", end: { type: "time", seconds: 2 } }] }],
    ["a distance in a bad unit", { sport: "running", steps: [{ kind: "interval", end: { type: "distance", distance: 1, distance_unit: "yd" } }] }],
    ["pace_fast slower than pace_slow", { sport: "running", steps: [{ kind: "interval", end: { type: "lap_button" }, target: { type: "pace", pace_fast: "8:00", pace_slow: "7:00" } }] }],
    ["a malformed pace", { sport: "running", steps: [{ kind: "interval", end: { type: "lap_button" }, target: { type: "pace", pace_fast: "7.5", pace_slow: "8:00" } }] }],
    ["an impossible pace", { sport: "running", steps: [{ kind: "interval", end: { type: "lap_button" }, target: { type: "pace", pace_fast: "0:20", pace_slow: "0:30" } }] }],
    ["a pace target on a bike", { sport: "cycling", steps: [{ kind: "interval", end: { type: "lap_button" }, target: { type: "pace", pace_fast: "4:00", pace_slow: "4:10" } }] }],
    ["an inverted HR range", { sport: "running", steps: [{ kind: "interval", end: { type: "lap_button" }, target: { type: "hr_range", hr_min: 170, hr_max: 150 } }] }],
    ["HR zone 6", { sport: "running", steps: [{ kind: "interval", end: { type: "lap_button" }, target: { type: "hr_zone", zone: 6 } }] }],
    ["a repeat with one iteration", { sport: "running", steps: [{ kind: "repeat", iterations: 1, steps: [{ kind: "interval", end: { type: "lap_button" } }] }] }],
    ["an empty repeat", { sport: "running", steps: [{ kind: "repeat", iterations: 3, steps: [] }] }],
    ["a nested repeat", { sport: "running", steps: [{ kind: "repeat", iterations: 3, steps: [{ kind: "repeat", iterations: 2, steps: [] }] }] }],
  ];
  it.each(bad)("rejects %s with a path to the problem", (_name, input) => {
    expect(() => parseStructuredWorkout(input, "km")).toThrow(WorkoutValidationError);
  });

  it("estimates duration only when every step has a time or a distance with a pace", () => {
    expect(estimateDurationSeconds(parseStructuredWorkout(THREE_MILE_REPEATS_INPUT, "mi"))).toBe(2879);
    expect(estimateDurationSeconds(parseStructuredWorkout(EASY_RUN_INPUT, "km"))).toBeNull();
  });
});
