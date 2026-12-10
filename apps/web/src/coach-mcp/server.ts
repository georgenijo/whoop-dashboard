// Stdio MCP server that exposes Coach tools to the Cursor Composer
// provider. Spawned as a subprocess BY cursor-agent (see cursor-loop.ts), one
// process per coach turn. It reuses the app's real `executeTool` and tool registry, so
// tool output shapes and `forUser(userId)` scoping are identical to the
// Anthropic path — no SQL duplication, and the CI scoped-SQL guard stays happy.
//
// MUST be run with the react-server condition so the `server-only` import in
// tools.ts no-ops instead of throwing:
//   node --conditions=react-server --import tsx <abs path>/server.ts
//
// Tenant binding: `userId` comes from the COACH_MCP_USER_ID env var set on the
// spawn (via mcp.json `env`). A separate process pinned to one userId cannot
// cross tenants. The DB is selected via the inherited WHOOP_DB_PATH.
//
// Protocol: newline-delimited JSON-RPC 2.0 over stdio (the transport
// cursor-agent speaks). stdout carries ONLY protocol frames — all diagnostics
// go to stderr, or cursor-agent will fail to parse the stream.
import { isCoachToolAvailable, selectCoachTools } from "@/lib/coach/tool-selection";
import {
  captureToolInput,
  captureToolResponse,
  countToolRows,
  executeTool,
} from "@/lib/coach/tools";
import { MAX_COACH_MCP_TOOL_CALLS } from "@/lib/coach/tool-turn-state";
import { randomUUID } from "node:crypto";
import { appendFile } from "node:fs/promises";
import {
  COACH_MCP_AUDIT_MAX_LINE_CHARS,
  COACH_MCP_AUDIT_VERSION,
  type CoachMcpAuditEvent,
} from "./audit-events";
import { viewChatImage } from "./chat-image-tool";
import { MCP_ONLY_TOOL_NAMES } from "./tool-policy";
import { CoachMcpTurnState } from "./turn-state";

// Tools surfaced to Composer: the Coach tool registry's selection for this
// process's user, plus MCP-only extras (view_chat_image). One registry feeds
// every provider, so there is no separate Cursor list to keep in sync.
//
// `trigger_whoop_sync` and `save_workout_plan` are exposed despite being
// writes: both are core Coach features, and their existing executeTool paths
// enforce user scoping, per-turn limits/deduplication, and sync cooldowns. The
// cli.json `permissions.allow: ["Mcp(whoop:*)"]` permits only our MCP surface;
// `--mode ask` plus the explicit deny list still block Cursor's built-in
// Shell/Write/WebFetch tools.

const USER_ID = Number(process.env.COACH_MCP_USER_ID);
const ATTACHMENT_MANIFEST = process.env.COACH_MCP_ATTACHMENT_MANIFEST ?? "";
const TURN_EPOCH_PATH = process.env.COACH_MCP_TURN_EPOCH_PATH ?? "";
const AUDIT_PATH = process.env.COACH_MCP_AUDIT_PATH ?? "";
const AUDIT_RUNTIME_ID = process.env.COACH_MCP_AUDIT_RUNTIME_ID ?? "";

const TURN_STATE = new CoachMcpTurnState(TURN_EPOCH_PATH);
let auditWriteTail = Promise.resolve();

function log(msg: string, extra?: unknown) {
  process.stderr.write(
    `[coach-mcp] ${msg}${extra === undefined ? "" : " " + JSON.stringify(extra)}\n`,
  );
}

type JsonRpcId = string | number | null;
function send(msg: Record<string, unknown>) {
  process.stdout.write(JSON.stringify(msg) + "\n");
}
function reply(id: JsonRpcId, result: unknown) {
  send({ jsonrpc: "2.0", id, result });
}
function replyError(id: JsonRpcId, code: number, message: string) {
  send({ jsonrpc: "2.0", id, error: { code, message } });
}

async function emitAudit(event: CoachMcpAuditEvent): Promise<void> {
  if (!AUDIT_PATH || !AUDIT_RUNTIME_ID) return;
  const line = `${JSON.stringify(event)}\n`;
  if (line.length > COACH_MCP_AUDIT_MAX_LINE_CHARS) {
    log("audit_event_too_large", {
      call_id: event.call_id,
      phase: event.phase,
      chars: line.length,
    });
    return;
  }
  const previous = auditWriteTail;
  let release: (() => void) | undefined;
  auditWriteTail = new Promise<void>((resolve) => {
    release = resolve;
  });
  await previous;
  try {
    await appendFile(AUDIT_PATH, line, { encoding: "utf8", mode: 0o600 });
  } catch (error) {
    log("audit_write_failed", {
      call_id: event.call_id,
      phase: event.phase,
      message: error instanceof Error ? error.message : String(error),
    });
  } finally {
    release?.();
  }
}

function listTools() {
  const tools: Array<{
    name: string;
    description: string;
    inputSchema: unknown;
  }> = selectCoachTools(USER_ID).map((t) => ({
    name: t.name,
    description: t.description,
    inputSchema: t.input_schema,
  }));
  tools.push({
    name: "view_chat_image",
    description:
      "View one private image attached to this Coach conversation. Call this before analyzing an attachment marker in the transcript.",
    inputSchema: {
      type: "object",
      properties: {
        attachment_id: {
          type: "string",
          description: "Opaque attachment UUID shown in the transcript.",
        },
      },
      required: ["attachment_id"],
      additionalProperties: false,
    },
  });
  return tools;
}

async function callTool(id: JsonRpcId, params: unknown) {
  const p = (params ?? {}) as { name?: string; arguments?: unknown };
  const name = p.name;
  if (
    typeof name !== "string" ||
    !(MCP_ONLY_TOOL_NAMES.includes(name) || isCoachToolAvailable(USER_ID, name))
  ) {
    return replyError(id, -32601, `Unknown or unavailable tool: ${name}`);
  }
  const callId = randomUUID();
  const startedAt = Date.now();
  let turnEpoch = "unavailable";
  try {
    const turn = await TURN_STATE.currentContext();
    const turnState = turn.state;
    turnEpoch = turn.epoch;
    turnState.mcpToolCalls += 1;
    await emitAudit({
      version: COACH_MCP_AUDIT_VERSION,
      runtime_id: AUDIT_RUNTIME_ID,
      turn_epoch: turnEpoch,
      call_id: callId,
      tool_name: name,
      phase: "start",
      at_ms: startedAt,
      input: captureToolInput(p.arguments ?? {}),
    });
    if (turnState.mcpToolCalls > MAX_COACH_MCP_TOOL_CALLS) {
      throw new Error(
        `Coach turn exceeded ${MAX_COACH_MCP_TOOL_CALLS} MCP tool calls`,
      );
    }
    if (name === "view_chat_image") {
      const image = await viewChatImage(p.arguments, ATTACHMENT_MANIFEST);
      await emitAudit({
        version: COACH_MCP_AUDIT_VERSION,
        runtime_id: AUDIT_RUNTIME_ID,
        turn_epoch: turnEpoch,
        call_id: callId,
        tool_name: name,
        phase: "end",
        at_ms: Date.now(),
        duration_ms: Date.now() - startedAt,
        rows: null,
        status: "ok",
        response: { reviewed: true, mime_type: image.mimeType },
      });
      reply(id, {
        content: [{ type: "image", ...image }],
        isError: false,
      });
      return;
    }
    const result = await executeTool(name, p.arguments ?? {}, {
      userId: USER_ID,
      turnState,
    });
    await emitAudit({
      version: COACH_MCP_AUDIT_VERSION,
      runtime_id: AUDIT_RUNTIME_ID,
      turn_epoch: turnEpoch,
      call_id: callId,
      tool_name: name,
      phase: "end",
      at_ms: Date.now(),
      duration_ms: Date.now() - startedAt,
      rows: countToolRows(result),
      status: "ok",
      response: captureToolResponse(result),
    });
    reply(id, {
      content: [{ type: "text", text: JSON.stringify(result) }],
      isError: false,
    });
  } catch (err) {
    const message = err instanceof Error ? err.message : String(err);
    await emitAudit({
      version: COACH_MCP_AUDIT_VERSION,
      runtime_id: AUDIT_RUNTIME_ID,
      turn_epoch: turnEpoch,
      call_id: callId,
      tool_name: name,
      phase: "end",
      at_ms: Date.now(),
      duration_ms: Date.now() - startedAt,
      rows: null,
      status: "error",
      error: message.slice(0, 500),
      response: { error: message.slice(0, 500) },
    });
    log("tool_error", { name, message });
    // MCP convention: tool-level failures come back as a result with
    // isError:true (not a protocol error) so the model can react to them.
    reply(id, {
      content: [{ type: "text", text: JSON.stringify({ error: message }) }],
      isError: true,
    });
  }
}

async function handle(msg: { id?: JsonRpcId; method?: string; params?: unknown }) {
  const { id = null, method } = msg;
  switch (method) {
    case "initialize":
      reply(id, {
        protocolVersion:
          (msg.params as { protocolVersion?: string } | undefined)
            ?.protocolVersion ?? "2024-11-05",
        capabilities: { tools: {} },
        serverInfo: { name: "whoop-coach", version: "1.0.0" },
      });
      return;
    case "notifications/initialized":
      return; // notification, no response
    case "tools/list":
      reply(id, { tools: listTools() });
      return;
    case "tools/call":
      await callTool(id, msg.params);
      return;
    case "ping":
      reply(id, {});
      return;
    default:
      if (id !== null) replyError(id, -32601, `Method not found: ${method}`);
  }
}

function main() {
  if (!Number.isInteger(USER_ID) || USER_ID <= 0) {
    log("fatal: COACH_MCP_USER_ID missing or invalid");
    process.exit(1);
  }
  let buf = "";
  process.stdin.setEncoding("utf8");
  process.stdin.on("data", (chunk: string) => {
    buf += chunk;
    let nl: number;
    while ((nl = buf.indexOf("\n")) >= 0) {
      const line = buf.slice(0, nl).trim();
      buf = buf.slice(nl + 1);
      if (!line) continue;
      let msg: { id?: JsonRpcId; method?: string; params?: unknown };
      try {
        msg = JSON.parse(line);
      } catch {
        log("non-json line ignored");
        continue;
      }
      void handle(msg);
    }
  });
  process.stdin.on("end", () => process.exit(0));
  log(`ready (user_id=${USER_ID})`);
}

main();
