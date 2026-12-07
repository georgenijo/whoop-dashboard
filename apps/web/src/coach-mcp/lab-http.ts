// LAB ONLY. Stateless MCP Streamable-HTTP endpoint (POST /api/mcp) that lets
// the Coach Lab bridge read ONE user's data with that user's own session
// bearer token. Mounted only when COACH_LAB_MCP=1 (see app/api/mcp/route.ts);
// never enabled in production.
//
// Transport subset: one JSON-RPC 2.0 message per POST, plain application/json
// responses, no SSE, no Mcp-Session-Id (accepted and ignored). Tool execution
// reuses the app's `executeTool`, so `forUser(userId)` scoping is identical to
// the Anthropic and stdio-MCP paths.
import { requireAuth } from "@/lib/auth";
import { countToolRows, executeTool } from "@/lib/coach/tools";
import { newToolTurnState } from "@/lib/coach/tool-turn-state";
import { coachToolDefinitions } from "./tool-definitions";
import { COACH_LAB_MCP_TOOL_NAMES, isCoachLabMcpToolName } from "./tool-policy";

export const LAB_MCP_SERVER_NAME = "coach-lab";
export const LAB_MCP_SERVER_VERSION = "1.0.0";
export const LAB_MCP_DEFAULT_PROTOCOL = "2025-06-18";
export const LAB_MCP_PROTOCOL_VERSIONS: readonly string[] = [
  "2025-06-18",
  "2025-03-26",
  "2024-11-05",
];
const MAX_BODY_BYTES = 1_000_000;

type JsonRpcId = string | number | null;

export function isLabMcpEnabled(): boolean {
  return process.env.COACH_LAB_MCP === "1";
}

function jsonRpcError(
  status: number,
  id: JsonRpcId,
  code: number,
  message: string,
  headers?: Record<string, string>,
): Response {
  return Response.json(
    { jsonrpc: "2.0", id, error: { code, message } },
    { status, headers: { "Cache-Control": "no-store", ...headers } },
  );
}

function jsonRpcResult(id: JsonRpcId, result: unknown): Response {
  return Response.json(
    { jsonrpc: "2.0", id, result },
    { headers: { "Cache-Control": "no-store" } },
  );
}

async function authenticate(req: Request): Promise<{ userId: number } | null> {
  // Bearer only: a browser cookie must never authenticate this endpoint.
  const authz = req.headers.get("authorization");
  if (!authz || !/^Bearer\s+\S/i.test(authz)) return null;
  try {
    const { user } = await requireAuth(req);
    return { userId: user.id };
  } catch (err) {
    if (err instanceof Response && err.status === 401) return null;
    throw err;
  }
}

async function callTool(
  id: JsonRpcId,
  userId: number,
  params: unknown,
): Promise<Response> {
  const p = (params && typeof params === "object" ? params : {}) as {
    name?: unknown;
    arguments?: unknown;
  };
  const name = p.name;
  const toolError = (message: string) =>
    jsonRpcResult(id, {
      content: [{ type: "text", text: JSON.stringify({ error: message }) }],
      isError: true,
    });
  if (!isCoachLabMcpToolName(name)) {
    return toolError(`Unknown or unavailable tool: ${String(name).slice(0, 80)}`);
  }
  const startedAt = Date.now();
  try {
    const result = await executeTool(name, p.arguments ?? {}, {
      userId,
      turnState: newToolTurnState(),
    });
    // Metadata only — never log tool inputs or outputs here.
    console.info("[coach-lab-mcp] tool_call", {
      user_id: userId,
      name,
      status: "ok",
      rows: countToolRows(result),
      ms: Date.now() - startedAt,
    });
    return jsonRpcResult(id, {
      content: [{ type: "text", text: JSON.stringify(result) }],
      isError: false,
    });
  } catch (err) {
    const message = err instanceof Error ? err.message : String(err);
    console.warn("[coach-lab-mcp] tool_call", {
      user_id: userId,
      name,
      status: "error",
      ms: Date.now() - startedAt,
    });
    return toolError(message.slice(0, 500));
  }
}

export async function handleLabMcpPost(req: Request): Promise<Response> {
  const auth = await authenticate(req);
  if (!auth) {
    return jsonRpcError(401, null, -32001, "Unauthorized", {
      "WWW-Authenticate": "Bearer",
    });
  }

  const declared = Number(req.headers.get("content-length") ?? 0);
  if (declared > MAX_BODY_BYTES) {
    return jsonRpcError(413, null, -32600, "Request body too large");
  }
  const raw = await req.text();
  if (raw.length > MAX_BODY_BYTES) {
    return jsonRpcError(413, null, -32600, "Request body too large");
  }
  let msg: unknown;
  try {
    msg = JSON.parse(raw);
  } catch {
    return jsonRpcError(400, null, -32700, "Parse error");
  }
  if (!msg || typeof msg !== "object" || Array.isArray(msg)) {
    return jsonRpcError(
      400,
      null,
      -32600,
      "Expected a single JSON-RPC message object (batches are not supported)",
    );
  }
  const m = msg as { id?: unknown; method?: unknown; params?: unknown };

  // A message without an `id` is a notification (or a client response to a
  // server request, which this stateless server never sends): acknowledge.
  if (m.id === undefined || typeof m.method !== "string") {
    return new Response(null, {
      status: 202,
      headers: { "Cache-Control": "no-store" },
    });
  }
  if (
    m.id !== null &&
    typeof m.id !== "string" &&
    typeof m.id !== "number"
  ) {
    return jsonRpcError(400, null, -32600, "Invalid request id");
  }
  const id = m.id as JsonRpcId;

  switch (m.method) {
    case "initialize": {
      const requested = (m.params as { protocolVersion?: unknown } | undefined)
        ?.protocolVersion;
      const protocolVersion =
        typeof requested === "string" &&
        LAB_MCP_PROTOCOL_VERSIONS.includes(requested)
          ? requested
          : LAB_MCP_DEFAULT_PROTOCOL;
      return jsonRpcResult(id, {
        protocolVersion,
        capabilities: { tools: {} },
        serverInfo: {
          name: LAB_MCP_SERVER_NAME,
          version: LAB_MCP_SERVER_VERSION,
        },
      });
    }
    case "ping":
      return jsonRpcResult(id, {});
    case "tools/list":
      return jsonRpcResult(id, {
        tools: coachToolDefinitions(COACH_LAB_MCP_TOOL_NAMES),
      });
    case "tools/call":
      return callTool(id, auth.userId, m.params);
    default:
      return jsonRpcError(200, id, -32601, `Method not found: ${m.method}`);
  }
}
