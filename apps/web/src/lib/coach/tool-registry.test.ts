import { readFileSync } from "node:fs";
import path from "node:path";
import { describe, expect, it } from "vitest";
import {
  COACH_TOOL_REGISTRY,
  COACH_WRITE_TOOL_NAMES,
  hasGarminWorkoutTools,
} from "./tool-registry";

describe("Coach tool registry", () => {
  it("has unique tool names, descriptions and object input schemas", () => {
    const names = COACH_TOOL_REGISTRY.map((tool) => tool.name);
    expect(new Set(names).size).toBe(names.length);
    for (const tool of COACH_TOOL_REGISTRY) {
      expect(tool.description.length, tool.name).toBeGreaterThan(20);
      expect(tool.input_schema.type, tool.name).toBe("object");
    }
  });

  it("gates exactly the Garmin workout kit on Garmin Connect", () => {
    const gated = COACH_TOOL_REGISTRY.filter((tool) => "requires" in tool).map((tool) => tool.name);
    expect(gated).toEqual(["schedule_garmin_workouts", "list_scheduled_workouts", "remove_scheduled_workout"]);
    expect(COACH_TOOL_REGISTRY.filter((tool) => tool.kit === "garmin_workouts").map((tool) => tool.name)).toEqual(gated);
    expect(hasGarminWorkoutTools(COACH_TOOL_REGISTRY)).toBe(true);
    expect(hasGarminWorkoutTools(COACH_TOOL_REGISTRY.filter((tool) => tool.kit !== "garmin_workouts"))).toBe(false);
  });

  it("marks the tools that change data as writes", () => {
    expect([...COACH_WRITE_TOOL_NAMES]).toEqual([
      "save_workout_plan",
      "schedule_garmin_workouts",
      "remove_scheduled_workout",
      "trigger_whoop_sync",
      "estimate_food",
      "log_food",
    ]);
  });

  // The handler side lives in tools.ts `runTool`. Reading its source keeps this
  // check free of database and Garmin mocks.
  it("has an executeTool handler for every registry tool, and a registry entry for every handler", () => {
    const source = readFileSync(path.join(__dirname, "tools.ts"), "utf8");
    const start = source.indexOf("async function runTool(");
    const end = source.indexOf("export type ToolDetail");
    expect(start).toBeGreaterThan(0);
    expect(end).toBeGreaterThan(start);
    const body = source.slice(start, end);
    const handled = new Set([...body.matchAll(/(?:case |name === )"([a-z_]+)"/g)].map((match) => match[1]));
    const registered = new Set<string>(COACH_TOOL_REGISTRY.map((tool) => tool.name));
    expect(
      [...registered].filter((name) => !handled.has(name)),
      "registry tools with no handler in runTool (src/lib/coach/tools.ts)",
    ).toEqual([]);
    expect(
      [...handled].filter((name) => !registered.has(name)),
      "runTool handlers with no entry in COACH_TOOL_REGISTRY (src/lib/coach/tool-registry.ts)",
    ).toEqual([]);
  });
});
