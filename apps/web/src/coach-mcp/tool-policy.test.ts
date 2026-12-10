import { describe, expect, it, vi } from "vitest";
import { COACH_MCP_TOOL_NAMES, isCoachMcpToolName, MCP_ONLY_TOOL_NAMES } from "./tool-policy";

vi.mock("server-only", () => ({}));

describe("Cursor Coach MCP tool policy", () => {
  it("gives every Cursor-backed model the complete Coach tool surface", () => {
    expect([...COACH_MCP_TOOL_NAMES]).toEqual([
      "query_recovery",
      "query_sleep",
      "query_strain",
      "query_workouts",
      "query_naps",
      "query_steps",
      "query_journal",
      "query_daily_snapshot",
      "query_workout_plans",
      "save_workout_plan",
      "schedule_garmin_workouts",
      "list_scheduled_workouts",
      "remove_scheduled_workout",
      "trigger_whoop_sync",
      "estimate_food",
      "log_food",
      "query_food",
      "view_chat_image",
    ]);
    for (const name of COACH_MCP_TOOL_NAMES) {
      expect(isCoachMcpToolName(name)).toBe(true);
    }
  });

  it("keeps unapproved built-in capabilities outside the Coach tool surface", () => {
    expect(isCoachMcpToolName("shell")).toBe(false);
    expect(isCoachMcpToolName("web_fetch")).toBe(false);
    expect(isCoachMcpToolName(undefined)).toBe(false);
  });

  it("is the tool registry plus MCP-only extras, and nothing else", async () => {
    const { COACH_TOOL_REGISTRY } = await import("@/lib/coach/tool-registry");
    const defined: string[] = COACH_TOOL_REGISTRY.map((tool) => tool.name);
    const missing = defined.filter((name) => !COACH_MCP_TOOL_NAMES.has(name));
    expect(
      missing,
      "every registry tool must be reachable from Cursor-backed models",
    ).toEqual([]);
    const stray = [...COACH_MCP_TOOL_NAMES].filter(
      (name) => !defined.includes(name) && !MCP_ONLY_TOOL_NAMES.includes(name),
    );
    expect(stray, "allowlisted names with no registry entry").toEqual([]);
  });
});
