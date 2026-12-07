import { TOOLS } from "@/lib/coach/tools";

export type McpToolDefinition = {
  name: string;
  description: string;
  inputSchema: unknown;
};

/**
 * MCP `tools/list` entries for the Coach `TOOLS` whose names are in `names`.
 * Shared by the stdio server (src/coach-mcp/server.ts) and the lab HTTP
 * endpoint (src/coach-mcp/lab-http.ts) so both describe tools identically.
 */
export function coachToolDefinitions(
  names: ReadonlySet<string>,
): McpToolDefinition[] {
  return TOOLS.filter((t) => names.has(t.name)).map((t) => ({
    name: t.name,
    description: t.description,
    inputSchema: t.input_schema,
  }));
}
