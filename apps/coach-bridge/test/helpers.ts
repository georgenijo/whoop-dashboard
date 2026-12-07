import type { AddressInfo } from "node:net";
import type { Server } from "node:http";
import type { Options, SDKMessage } from "@anthropic-ai/claude-agent-sdk";
import type { QueryFn } from "../src/agent.ts";
import type { ClaudeStatus } from "../src/claude-status.ts";
import { createBridgeServer, type BridgeDeps } from "../src/server.ts";
import { ThreadStore } from "../src/store.ts";

export const PAIRING_KEY = "test-pairing-key-0123456789abcdef0123456789";
export const TOKEN = "lab-session-token";

export type Scripted = unknown[] | ((options: Options | undefined) => unknown[]);

export interface Harness {
  base: string;
  store: ThreadStore;
  calls: Array<{ prompt: string; options: Options | undefined }>;
  validatorCalls: string[];
  setVerdict(verdict: "ok" | "unauthorized" | "unreachable"): void;
  setScript(script: Scripted): void;
  setStatus(status: ClaudeStatus): void;
  close(): Promise<void>;
}

export function successTurn(sessionId: string, reply: string): unknown[] {
  return [
    { type: "system", subtype: "init", session_id: sessionId },
    { type: "stream_event", parent_tool_use_id: null, session_id: sessionId, event: { type: "content_block_delta", delta: { type: "text_delta", text: reply } } },
    { type: "assistant", parent_tool_use_id: null, session_id: sessionId, message: { content: [{ type: "text", text: reply }] } },
    { type: "result", subtype: "success", is_error: false, session_id: sessionId, result: reply },
  ];
}

export function toolTurn(sessionId: string): unknown[] {
  const id = "toolu_1";
  return [
    { type: "system", subtype: "init", session_id: sessionId },
    { type: "stream_event", parent_tool_use_id: null, session_id: sessionId, event: { type: "content_block_delta", delta: { type: "text_delta", text: "Looking." } } },
    { type: "stream_event", parent_tool_use_id: null, session_id: sessionId, event: { type: "content_block_start", content_block: { type: "tool_use", id, name: "mcp__coach__query_recovery" } } },
    { type: "assistant", parent_tool_use_id: null, session_id: sessionId, message: { content: [{ type: "text", text: "Looking." }, { type: "tool_use", id, name: "mcp__coach__query_recovery" }] } },
    { type: "user", parent_tool_use_id: null, session_id: sessionId, message: { content: [{ type: "tool_result", tool_use_id: id, content: [{ type: "text", text: "[{\"d\":1},{\"d\":2}]" }] }] } },
    { type: "stream_event", parent_tool_use_id: null, session_id: sessionId, event: { type: "content_block_delta", delta: { type: "text_delta", text: "Recovery 71%." } } },
    { type: "assistant", parent_tool_use_id: null, session_id: sessionId, message: { content: [{ type: "text", text: "Recovery 71%." }] } },
    { type: "result", subtype: "success", is_error: false, session_id: sessionId, result: "Recovery 71%." },
  ];
}

export async function startHarness(overrides: Partial<BridgeDeps> = {}): Promise<Harness> {
  const store = new ThreadStore(null);
  const calls: Harness["calls"] = [];
  const validatorCalls: string[] = [];
  let verdict: "ok" | "unauthorized" | "unreachable" = "ok";
  let script: Scripted = successTurn("sess-1", "Hello there.");
  let status: ClaudeStatus = { loggedIn: true, authMethod: "claude.ai", subscriptionType: "max" };

  const query: QueryFn = (params) => {
    calls.push({ prompt: params.prompt, options: params.options });
    const messages = typeof script === "function" ? script(params.options) : script;
    return (async function* () {
      for (const message of messages) yield message as SDKMessage;
    })();
  };

  const server: Server = createBridgeServer({
    config: {
      pairingKey: PAIRING_KEY,
      claudeBin: "/usr/bin/claude",
      claudeConfigDir: "/tmp/coach-bridge-test/claude",
      workDir: "/tmp/coach-bridge-test/work",
      labServerUrl: "http://127.0.0.1:3790",
      model: undefined,
    },
    store,
    query,
    validator: {
      async check(token: string) {
        validatorCalls.push(token);
        return verdict;
      },
    },
    claudeStatus: async () => status,
    env: { PATH: "/usr/bin", ANTHROPIC_API_KEY: "sk-should-not-leak" },
    ...overrides,
  });
  await new Promise<void>((resolve) => server.listen(0, "127.0.0.1", resolve));
  const { port } = server.address() as AddressInfo;
  return {
    base: `http://127.0.0.1:${port}`,
    store,
    calls,
    validatorCalls,
    setVerdict: (v) => {
      verdict = v;
    },
    setScript: (s) => {
      script = s;
    },
    setStatus: (s) => {
      status = s;
    },
    close: () =>
      new Promise<void>((resolve) => {
        server.close(() => resolve());
        server.closeAllConnections();
      }),
  };
}

export function authHeaders(extra: Record<string, string> = {}): Record<string, string> {
  return { "X-Bridge-Key": PAIRING_KEY, Authorization: `Bearer ${TOKEN}`, ...extra };
}

export interface SseEvent {
  event: string;
  data: Record<string, unknown>;
}

export function parseSse(text: string): SseEvent[] {
  const events: SseEvent[] = [];
  for (const block of text.split("\n\n")) {
    const lines = block.split("\n").filter((line) => !line.startsWith(":") && line.length > 0);
    if (lines.length === 0) continue;
    const event = lines.find((line) => line.startsWith("event: "))?.slice(7);
    const data = lines.filter((line) => line.startsWith("data: ")).map((line) => line.slice(6)).join("\n");
    if (event) events.push({ event, data: JSON.parse(data) as Record<string, unknown> });
  }
  return events;
}

export async function chat(
  h: Harness,
  content: string,
  threadId: number | null = null,
): Promise<{ response: Response; events: SseEvent[] }> {
  const response = await fetch(`${h.base}/api/chat?stream=true`, {
    method: "POST",
    headers: authHeaders({ "Content-Type": "application/json", Accept: "text/event-stream" }),
    body: JSON.stringify({ messages: [{ role: "user", content }], thread_id: threadId }),
  });
  const text = await response.text();
  return { response, events: parseSse(text) };
}
