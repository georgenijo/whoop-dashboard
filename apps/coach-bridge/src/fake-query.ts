import type { SDKMessage } from "@anthropic-ai/claude-agent-sdk";
import type { QueryFn } from "./agent.ts";

// Deterministic stand-in for the Claude Agent SDK, used only for smoke tests
// (COACH_BRIDGE_FAKE_QUERY=1). It never starts Claude and never touches the lab server.
// The message shapes mirror what the SDK emits with includePartialMessages.

export const fakeQuery: QueryFn = ({ options }) => {
  const sessionId = options?.resume ?? "fake-session-1";
  const messages: unknown[] = [
    { type: "system", subtype: "init", session_id: sessionId },
    { type: "stream_event", parent_tool_use_id: null, session_id: sessionId, event: { type: "content_block_delta", delta: { type: "text_delta", text: "Checking " } } },
    { type: "stream_event", parent_tool_use_id: null, session_id: sessionId, event: { type: "content_block_delta", delta: { type: "text_delta", text: "your recovery." } } },
    { type: "stream_event", parent_tool_use_id: null, session_id: sessionId, event: { type: "content_block_start", content_block: { type: "tool_use", id: "toolu_fake_1", name: "mcp__coach__query_recovery" } } },
    { type: "assistant", parent_tool_use_id: null, session_id: sessionId, message: { content: [{ type: "text", text: "Checking your recovery." }, { type: "tool_use", id: "toolu_fake_1", name: "mcp__coach__query_recovery" }] } },
    { type: "user", parent_tool_use_id: null, session_id: sessionId, message: { content: [{ type: "tool_result", tool_use_id: "toolu_fake_1", content: [{ type: "text", text: "[{\"date\":\"2026-12-07\",\"recovery_score\":71}]" }] }] } },
    { type: "stream_event", parent_tool_use_id: null, session_id: sessionId, event: { type: "content_block_delta", delta: { type: "text_delta", text: "Recovery is 71% (green)." } } },
    { type: "assistant", parent_tool_use_id: null, session_id: sessionId, message: { content: [{ type: "text", text: "Recovery is 71% (green)." }] } },
    { type: "result", subtype: "success", is_error: false, session_id: sessionId, result: "Recovery is 71% (green)." },
  ];
  return (async function* () {
    for (const message of messages) yield message as SDKMessage;
  })();
};
