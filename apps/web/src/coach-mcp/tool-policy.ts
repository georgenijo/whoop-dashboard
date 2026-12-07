// Every Cursor-backed Coach model runs through the same allowlisted MCP
// server. Keep this list provider-agnostic so switching models never silently
// removes a Coach capability. The underlying executeTool path still enforces
// tenant scoping, per-turn write deduplication, and sync cooldowns.
export const COACH_MCP_TOOL_NAMES = new Set([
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
  "trigger_whoop_sync",
  "view_chat_image",
]);

// LAB ONLY (POST /api/mcp, COACH_LAB_MCP=1): the read-only subset exposed to a
// remote bridge. Writes (save_workout_plan), upstream sync triggers
// (trigger_whoop_sync) and the local-file image tool (view_chat_image) never
// cross that boundary.
const LAB_EXCLUDED_TOOL_NAMES = new Set([
  "trigger_whoop_sync",
  "save_workout_plan",
  "view_chat_image",
]);
export const COACH_LAB_MCP_TOOL_NAMES: ReadonlySet<string> = new Set(
  [...COACH_MCP_TOOL_NAMES].filter((name) => !LAB_EXCLUDED_TOOL_NAMES.has(name)),
);

export function isCoachLabMcpToolName(name: unknown): name is string {
  return typeof name === "string" && COACH_LAB_MCP_TOOL_NAMES.has(name);
}

export function isCoachMcpToolName(name: unknown): name is string {
  return typeof name === "string" && COACH_MCP_TOOL_NAMES.has(name);
}
