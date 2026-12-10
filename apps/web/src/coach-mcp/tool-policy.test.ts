import { describe, expect, it, vi } from "vitest";
import { COACH_MCP_TOOL_NAMES, isCoachMcpToolName } from "./tool-policy";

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

  it("exposes every tool in TOOLS to Cursor, and nothing TOOLS does not define", async () => {
    const { TOOLS } = await import("@/lib/coach/tools");
    const defined: string[] = TOOLS.map((tool) => tool.name);
    const missing = defined.filter((name) => !COACH_MCP_TOOL_NAMES.has(name));
    expect(
      missing,
      "Add these tools to COACH_MCP_TOOL_NAMES in src/coach-mcp/tool-policy.ts; " +
        "a tool only in TOOLS is invisible to every Cursor-backed model",
    ).toEqual([]);
    const MCP_ONLY = new Set(["view_chat_image"]);
    const stray = [...COACH_MCP_TOOL_NAMES].filter(
      (name) => !defined.includes(name) && !MCP_ONLY.has(name),
    );
    expect(stray, "allowlisted names with no TOOLS definition").toEqual([]);
  });
});
