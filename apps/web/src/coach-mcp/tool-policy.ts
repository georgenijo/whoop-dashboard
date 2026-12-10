import { COACH_TOOL_REGISTRY } from "@/lib/coach/tool-registry";

// Every Cursor-backed Coach model runs through the same allowlisted MCP
// server. The names come from the provider-neutral Coach tool registry, so
// switching models never silently removes a Coach capability and a new registry
// tool reaches Cursor with no second list to update. This is the superset any
// user could be offered; the server lists and allows only the tools the
// registry selects for its user (a Garmin tool needs Garmin Connect linked).
// The underlying executeTool path still enforces tenant scoping, per-turn
// write deduplication, and sync cooldowns.

/** The one MCP-only extra: it reads a chat attachment, not user health data. */
export const MCP_ONLY_TOOL_NAMES: readonly string[] = ["view_chat_image"];

export const COACH_MCP_TOOL_NAMES: ReadonlySet<string> = new Set([
  ...COACH_TOOL_REGISTRY.map((tool) => tool.name),
  ...MCP_ONLY_TOOL_NAMES,
]);

export function isCoachMcpToolName(name: unknown): name is string {
  return typeof name === "string" && COACH_MCP_TOOL_NAMES.has(name);
}
