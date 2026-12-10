// @vitest-environment node
import { beforeEach, describe, expect, it, vi } from "vitest";
import type { CoachMcpAuditEvent } from "@/coach-mcp/audit-events";
import { CursorAgentError } from "./cursor-errors";

vi.mock("server-only", () => ({}));
vi.mock("@/lib/db", () => ({
  getUserSettings: vi.fn(() => ({
    coach_goals: null,
    system_prompt: null,
  })),
}));
vi.mock("@/lib/db/daily-source", () => ({ getDailySource: () => "whoop" }));
vi.mock("@/lib/db/connection", () => ({
  dbPath: vi.fn(() => "/tmp/test-whoop.db"),
}));
vi.mock("./prompts", () => ({
  buildCursorSystemPrompt: vi.fn(() => "System prompt"),
}));
vi.mock("./cursor-key", async (importOriginal) => {
  const actual = await importOriginal<typeof import("./cursor-key")>();
  return {
    ...actual,
    resolveCursorKey: vi.fn(() => ({ key: "key", origin: "user" })),
  };
});
vi.mock("./tool-selection", async () => {
  const { COACH_TOOL_REGISTRY } = await import("./tool-registry");
  return { selectCoachTools: () => [...COACH_TOOL_REGISTRY], isCoachToolAvailable: () => true };
});
vi.mock("./tools", () => ({
  captureToolResponse: vi.fn((value: unknown) => value),
  redactToolPayload: vi.fn((value: unknown) => value),
  newToolTurnState: vi.fn(() => ({
    syncAttempts: 0,
    savedPlanHashes: new Map(),
  })),
  executeTool: vi.fn(),
}));

const runtime = vi.hoisted(() => ({
  hasPrompted: false,
  historyFingerprint: null,
  diagnostics: {
    protocolVersion: 1,
    agentName: "fake-cursor",
    agentVersion: "1.0",
    sessionId: "session-1",
    requestedModel: "gpt-5.6-luna",
    resolvedModel: "gpt-5.6-luna",
    appliedParameters: [{ id: "reasoning", value: "low" }],
    stderr: "",
    process: {
      exitCode: null,
      signal: null,
      cancelled: false,
      timedOut: false,
    },
    timing: {
      spawnMs: 1,
      initializeMs: 2,
      authenticateMs: 1,
      sessionMs: 2,
      modelConfigMs: 1,
      firstEventMs: 3,
      promptMs: 10,
    },
  },
  prepareTurn: vi.fn(async () => "turn-1"),
  listenForMcpAudit: vi.fn<
    (
      turnEpoch: string,
      onEvent: (event: CoachMcpAuditEvent) => void,
      onFailure: (error: Error) => void,
    ) => { drainAndStop: () => Promise<void> }
  >(() => ({
      drainAndStop: vi.fn(async () => {}),
    })),
  applyModel: vi.fn(async () => {}),
  sessionConfigMatches: vi.fn(() => false),
  cancelActiveTurn: vi.fn(async () => {}),
  usageDelta: vi.fn(() => ({
    totalTokens: 15,
    inputTokens: 10,
    outputTokens: 5,
    cachedReadTokens: 2,
    cachedWriteTokens: 1,
  })),
  prompt: vi.fn(async (_text, _signal, onUpdate) => {
    onUpdate({
      sessionId: "session-1",
      update: {
        sessionUpdate: "tool_call",
        toolCallId: "tool-1",
        title: "Query recovery",
        status: "in_progress",
        rawInput: { start_date: "2026-08-18", end_date: "2026-08-18" },
      },
    });
    onUpdate({
      sessionId: "session-1",
      update: {
        sessionUpdate: "tool_call_update",
        toolCallId: "tool-1",
        status: "completed",
        rawOutput: {
          content: [
            { type: "text", text: JSON.stringify([{ recovery_score: 81 }]) },
          ],
          isError: false,
        },
      },
    });
    onUpdate({
      sessionId: "session-1",
      update: {
        sessionUpdate: "agent_message_chunk",
        content: { type: "text", text: "Recovery is 81%." },
      },
    });
    runtime.hasPrompted = true;
    return { stopReason: "end_turn", usage: {} };
  }),
}));

vi.mock("./cursor-acp-registry", () => ({
  cursorCredentialFingerprint: vi.fn(() => "credential"),
  cursorPromptFingerprint: vi.fn(() => "prompt"),
  cursorAcpSessions: {
    run: vi.fn(async (_input, operation) =>
      operation(runtime, { reused: false }),
    ),
  },
}));

import { runCursorAcpTurn } from "./cursor-acp-turn";
import { cursorAcpSessions } from "./cursor-acp-registry";
import type { DetailState } from "./loop";

function baseArgs(
  detailState: DetailState,
  overrides: Partial<Parameters<typeof runCursorAcpTurn>[0]> = {},
): Parameters<typeof runCursorAcpTurn>[0] {
  return {
    userId: 7,
    threadId: 150,
    model: "gpt-5.6-luna",
    modelParameters: [{ id: "reasoning", value: "low" }],
    turn: { displayText: "How is my recovery?", modelText: "How is my recovery?", images: [] },
    conversation: [],
    toolDetails: [],
    usage: {
      input_tokens_total: 0,
      output_tokens_total: 0,
      cache_creation_input_tokens_total: 0,
      cache_read_input_tokens_total: 0,
      calls: 0,
    },
    detailState,
    options: {},
    ...overrides,
  };
}

describe("runCursorAcpTurn", () => {
  beforeEach(() => {
    runtime.hasPrompted = false;
    runtime.prepareTurn.mockClear();
    runtime.listenForMcpAudit.mockClear();
    runtime.applyModel.mockClear();
    runtime.sessionConfigMatches.mockClear();
    runtime.cancelActiveTurn.mockClear();
    runtime.prompt.mockClear();
  });

  it("normalizes ACP text, tools, usage, and diagnostics into Coach contracts", async () => {
    const toolDetails: never[] = [];
    const usage = {
      input_tokens_total: 0,
      output_tokens_total: 0,
      cache_creation_input_tokens_total: 0,
      cache_read_input_tokens_total: 0,
      calls: 0,
    };
    const detailState = { iterations: 0 };
    const onTextDelta = vi.fn();
    const onToolUseStart = vi.fn();
    const onToolUseEnd = vi.fn();

    const result = await runCursorAcpTurn({
      userId: 7,
      threadId: 150,
      model: "gpt-5.6-luna",
      modelParameters: [{ id: "reasoning", value: "low" }],
      turn: {
        displayText: "USE_TOOL",
        modelText: "USE_TOOL",
        images: [],
      },
      conversation: [],
      toolDetails,
      usage,
      detailState,
      options: { onTextDelta, onToolUseStart, onToolUseEnd },
    });

    expect(result.reply).toBe("Recovery is 81%.");
    expect(result.messages.map((message) => message.role)).toEqual([
      "user",
      "assistant",
      "user",
      "assistant",
    ]);
    expect(onTextDelta).toHaveBeenCalledWith("Recovery is 81%.");
    expect(onToolUseStart).toHaveBeenCalledWith(
      expect.objectContaining({
        name: "query_recovery",
      }),
    );
    expect(onToolUseEnd).toHaveBeenCalledWith(
      expect.objectContaining({
        name: "query_recovery",
        rows: 1,
        status: "ok",
      }),
    );
    expect(usage).toEqual({
      input_tokens_total: 10,
      output_tokens_total: 5,
      cache_creation_input_tokens_total: 1,
      cache_read_input_tokens_total: 2,
      calls: 1,
      // Issue #608 — one per-turn figure: best available, flagged approximate.
      context_tokens: 13,
      context_approximate: true,
    });
    expect(detailState).toMatchObject({
      iterations: 2,
      cursor: {
        transport: "acp",
        resolved_model: "gpt-5.6-luna",
        attempted_tool_calls: 1,
        acp: { session_id: "session-1" },
      },
    });
  });

  it("names the read-ahead's dates in its work-log entry", async () => {
    const detailState: DetailState = { iterations: 0 };
    const onToolUseStart = vi.fn();
    const toolDetails: Array<{ id: string; input: unknown }> = [];

    await runCursorAcpTurn(baseArgs(detailState, { toolDetails: toolDetails as never[], options: { onToolUseStart } }));

    const dates = { start_date: expect.stringMatching(/^\d{4}-\d{2}-\d{2}$/), end_date: expect.stringMatching(/^\d{4}-\d{2}-\d{2}$/) };
    expect(onToolUseStart).toHaveBeenCalledWith({
      id: expect.stringMatching(/^prefetch:query_recovery:/),
      name: "query_recovery",
      input: { intent: "recent_context", ...dates },
    });
    expect(toolDetails[0]).toMatchObject({ input: { intent: "recent_context", ...dates } });
  });

  it("records every ACP phase timing on a successful turn", async () => {
    const detailState: DetailState = { iterations: 0 };

    await runCursorAcpTurn(baseArgs(detailState));

    const timing = detailState.cursor!.timing;
    expect(typeof timing.preload_ms).toBe("number");
    expect(typeof timing.session_acquire_ms).toBe("number");
    expect(typeof timing.prepare_turn_ms).toBe("number");
    expect(typeof timing.apply_model_ms).toBe("number");
    expect(typeof timing.first_text_ms).toBe("number");
    expect(typeof timing.first_tool_ms).toBe("number");
    expect(typeof timing.audit_drain_ms).toBe("number");
    expect(detailState.first_text_ms).toBe(timing.first_text_ms);
    expect(detailState.cursor!.acp!.session_reused).toBe(false);
    expect(timing.first_tool_ms!).toBeLessThanOrEqual(timing.turn_ms);
    expect(timing.first_text_ms!).toBeLessThanOrEqual(timing.turn_ms);
  });

  it("records the phases that ran when the provider turn fails", async () => {
    runtime.prompt.mockImplementationOnce(async (_text, _signal, onUpdate) => {
      onUpdate({
        sessionId: "session-1",
        update: {
          sessionUpdate: "tool_call",
          toolCallId: "tool-1",
          title: "Query recovery",
          status: "in_progress",
          rawInput: {},
        },
      });
      onUpdate({
        sessionId: "session-1",
        update: {
          sessionUpdate: "agent_message_chunk",
          content: { type: "text", text: "Partial" },
        },
      });
      throw new Error("provider failed");
    });
    const detailState: DetailState = { iterations: 0 };

    await expect(
      runCursorAcpTurn(baseArgs(detailState)),
    ).rejects.toThrow("provider failed");

    const timing = detailState.cursor!.timing;
    expect(typeof timing.preload_ms).toBe("number");
    expect(typeof timing.session_acquire_ms).toBe("number");
    expect(typeof timing.prepare_turn_ms).toBe("number");
    expect(typeof timing.apply_model_ms).toBe("number");
    expect(typeof timing.first_text_ms).toBe("number");
    expect(typeof timing.first_tool_ms).toBe("number");
    expect(typeof timing.audit_drain_ms).toBe("number");
  });

  it("records session_acquire_ms when acquisition rejects before the callback", async () => {
    vi.mocked(cursorAcpSessions.run).mockImplementationOnce(async () => {
      await new Promise((resolve) => setTimeout(resolve, 20));
      throw new Error("acquisition failed");
    });
    const detailState: DetailState = { iterations: 0 };

    await expect(
      runCursorAcpTurn(baseArgs(detailState)),
    ).rejects.toThrow("acquisition failed");

    const sessionAcquireMs = detailState.cursor!.timing.session_acquire_ms;
    expect(typeof sessionAcquireMs).toBe("number");
    expect(sessionAcquireMs!).toBeGreaterThanOrEqual(5);
  });

  it("skips applyModel when the warm session already matches", async () => {
    runtime.sessionConfigMatches.mockReturnValueOnce(true);
    const detailState: DetailState = { iterations: 0 };

    await runCursorAcpTurn(baseArgs(detailState, { model: "grok-4.6" }));

    expect(runtime.sessionConfigMatches).toHaveBeenCalledWith("grok-4.6", [
      { id: "reasoning", value: "low" },
    ]);
    expect(runtime.applyModel).not.toHaveBeenCalled();
    expect(detailState.cursor!.resolved_model).toBe("grok-4.6");
    expect(detailState.cursor!.acp!.applied_parameters).toEqual([
      { id: "reasoning", value: "low" },
    ]);
    expect(typeof detailState.cursor!.timing.apply_model_ms).toBe("number");
  });

  it("applies the model when the session does not match", async () => {
    runtime.sessionConfigMatches.mockReturnValueOnce(false);
    const detailState: DetailState = { iterations: 0 };

    await runCursorAcpTurn(baseArgs(detailState));

    expect(runtime.applyModel).toHaveBeenCalledWith("gpt-5.6-luna", [
      { id: "reasoning", value: "low" },
    ]);
  });

  it("keeps pre-tool narration live but out of persisted chat history", async () => {
    runtime.prompt.mockImplementationOnce(async (_text, _signal, onUpdate) => {
      onUpdate({
        sessionId: "session-1",
        update: {
          sessionUpdate: "agent_message_chunk",
          content: { type: "text", text: "Pulling your recovery now." },
        },
      });
      onUpdate({
        sessionId: "session-1",
        update: {
          sessionUpdate: "tool_call",
          toolCallId: "tool-1",
          title: "Query recovery",
          status: "in_progress",
          rawInput: { start_date: "2026-08-18", end_date: "2026-08-18" },
        },
      });
      onUpdate({
        sessionId: "session-1",
        update: {
          sessionUpdate: "tool_call_update",
          toolCallId: "tool-1",
          status: "completed",
          rawOutput: {
            content: [
              { type: "text", text: JSON.stringify([{ recovery_score: 81 }]) },
            ],
            isError: false,
          },
        },
      });
      onUpdate({
        sessionId: "session-1",
        update: {
          sessionUpdate: "agent_message_chunk",
          content: { type: "text", text: "Recovery is 81%." },
        },
      });
      return { stopReason: "end_turn", usage: {} };
    });
    const onTextDelta = vi.fn();

    const result = await runCursorAcpTurn({
      userId: 7,
      threadId: 168,
      model: "gpt-5.6-luna",
      turn: {
        displayText: "How is my recovery?",
        modelText: "How is my recovery?",
        images: [],
      },
      conversation: [],
      toolDetails: [],
      usage: {
        input_tokens_total: 0,
        output_tokens_total: 0,
        cache_creation_input_tokens_total: 0,
        cache_read_input_tokens_total: 0,
        calls: 0,
      },
      detailState: { iterations: 0 },
      options: { onTextDelta },
    });

    // The answer after the tool starts a new paragraph on the wire, so a
    // client that does not fold narration never shows "now.Recovery".
    expect(onTextDelta.mock.calls.flat()).toEqual([
      "Pulling your recovery now.",
      "\n\nRecovery is 81%.",
    ]);
    expect(result.messages.map(({ role, content }) => ({ role, content }))).toEqual([
      { role: "user", content: "How is my recovery?" },
      { role: "assistant", content: "" },
      { role: "user", content: "[tool_result]" },
      { role: "assistant", content: "Recovery is 81%." },
    ]);
  });

  it("rejects a provider refusal", async () => {
    runtime.prompt.mockResolvedValueOnce({ stopReason: "refusal", usage: {} });

    await expect(
      runCursorAcpTurn({
        userId: 7,
        threadId: 150,
        model: "gpt-5.6-luna",
        turn: { displayText: "No", modelText: "No", images: [] },
        conversation: [],
        toolDetails: [],
        usage: {
          input_tokens_total: 0,
          output_tokens_total: 0,
          cache_creation_input_tokens_total: 0,
          cache_read_input_tokens_total: 0,
          calls: 0,
        },
        detailState: { iterations: 0 },
        options: {},
      }),
    ).rejects.toThrow("Cursor refused the request");
  });

  it("raises Cursor's plan-limit notice as a quota error instead of an answer", async () => {
    runtime.prompt.mockImplementationOnce(async (_text, _signal, onUpdate) => {
      onUpdate({
        sessionId: "session-1",
        update: {
          sessionUpdate: "agent_message_chunk",
          content: { type: "text", text: "Upgrade your plan to continue" },
        },
      });
      return { stopReason: "end_turn", usage: {} };
    });
    const detailState: DetailState = { iterations: 0 };

    const error = await runCursorAcpTurn(baseArgs(detailState)).catch((e: unknown) => e);

    expect(error).toBeInstanceOf(CursorAgentError);
    expect(error).toMatchObject({ reason: "quota", origin: "user" });
    expect(detailState.cursor?.terminal_subtype).toBe("plan_limit");
  });

  it("honors an already-aborted turn before invoking the runtime", async () => {
    const signal = AbortSignal.abort(new Error("already aborted"));

    await expect(
      runCursorAcpTurn({
        userId: 7,
        threadId: 150,
        model: "gpt-5.6-luna",
        turn: { displayText: "Stop", modelText: "Stop", images: [] },
        conversation: [],
        toolDetails: [],
        usage: {
          input_tokens_total: 0,
          output_tokens_total: 0,
          cache_creation_input_tokens_total: 0,
          cache_read_input_tokens_total: 0,
          calls: 0,
        },
        detailState: { iterations: 0 },
        options: { signal },
      }),
    ).rejects.toThrow("already aborted");
    expect(runtime.prompt).not.toHaveBeenCalled();
  });

  it("cancels and fails on a thirteenth tool completion", async () => {
    runtime.prompt.mockImplementationOnce(async (_text, _signal, onUpdate) => {
      for (let index = 0; index < 13; index += 1) {
        onUpdate({
          sessionId: "session-1",
          update: {
            sessionUpdate: "tool_call",
            toolCallId: `tool-${index}`,
            title: "MCP: tool",
            status: "completed",
            rawInput: {},
            rawOutput: { success: true },
          },
        });
      }
      return { stopReason: "end_turn", usage: {} };
    });

    await expect(
      runCursorAcpTurn({
        userId: 7,
        threadId: 150,
        model: "gpt-5.6-luna",
        turn: { displayText: "Tools", modelText: "Tools", images: [] },
        conversation: [],
        toolDetails: [],
        usage: {
          input_tokens_total: 0,
          output_tokens_total: 0,
          cache_creation_input_tokens_total: 0,
          cache_read_input_tokens_total: 0,
          calls: 0,
        },
        detailState: { iterations: 0 },
        options: {},
      }),
    ).rejects.toThrow("exceeded 12 tool calls");
    expect(runtime.cancelActiveTurn).toHaveBeenCalledOnce();
  });

  it("cancels from the authoritative audit channel on its thirteenth start", async () => {
    runtime.listenForMcpAudit.mockImplementationOnce(
      (_turnEpoch, onEvent) => ({
        drainAndStop: vi.fn(async () => {
          for (let index = 0; index < 13; index += 1) {
            onEvent({
              version: 1,
              runtime_id: "runtime-1",
              turn_epoch: "turn-1",
              call_id: `exact-${index}`,
              tool_name: "query_recovery",
              phase: "start",
              at_ms: Date.now(),
              input: {},
            });
          }
        }),
      }),
    );
    runtime.prompt.mockResolvedValueOnce({ stopReason: "end_turn", usage: {} });

    await expect(
      runCursorAcpTurn({
        userId: 7,
        threadId: 150,
        model: "gpt-5.6-luna",
        turn: { displayText: "Tools", modelText: "Tools", images: [] },
        conversation: [],
        toolDetails: [],
        usage: {
          input_tokens_total: 0,
          output_tokens_total: 0,
          cache_creation_input_tokens_total: 0,
          cache_read_input_tokens_total: 0,
          calls: 0,
        },
        detailState: { iterations: 0 },
        options: {},
      }),
    ).rejects.toThrow("exceeded 12 tool calls");
    expect(runtime.cancelActiveTurn).toHaveBeenCalledOnce();
  });

  it("tracks Cursor's generic production MCP event without fabricating history", async () => {
    runtime.prompt.mockImplementationOnce(async (_text, _signal, onUpdate) => {
      onUpdate({
        sessionId: "session-1",
        update: {
          sessionUpdate: "tool_call",
          toolCallId: "generic-mcp-tool",
          title: "MCP: tool",
          kind: "other",
          status: "pending",
          rawInput: {},
        },
      });
      onUpdate({
        sessionId: "session-1",
        update: {
          sessionUpdate: "tool_call_update",
          toolCallId: "generic-mcp-tool",
          status: "completed",
          rawOutput: { success: true },
        },
      });
      onUpdate({
        sessionId: "session-1",
        update: {
          sessionUpdate: "agent_message_chunk",
          content: { type: "text", text: "Recovery is 81%." },
        },
      });
      return { stopReason: "end_turn", usage: {} };
    });
    const toolDetails: never[] = [];
    const detailState = { iterations: 0 };
    const onToolUseStart = vi.fn();
    const onToolUseEnd = vi.fn();

    const result = await runCursorAcpTurn({
      userId: 7,
      threadId: 150,
      model: "gpt-5.6-luna",
      turn: { displayText: "Check it", modelText: "Check it", images: [] },
      conversation: [],
      toolDetails,
      usage: {
        input_tokens_total: 0,
        output_tokens_total: 0,
        cache_creation_input_tokens_total: 0,
        cache_read_input_tokens_total: 0,
        calls: 0,
      },
      detailState,
      options: { onToolUseStart, onToolUseEnd },
    });

    expect(onToolUseStart).toHaveBeenCalledWith(
      expect.objectContaining({ name: "whoop_tool" }),
    );
    expect(onToolUseEnd).toHaveBeenCalledWith(
      expect.objectContaining({ name: "whoop_tool", status: "ok" }),
    );
    expect(toolDetails).toHaveLength(1);
    expect(result.messages.map((message) => message.role)).toEqual([
      "user",
      "assistant",
    ]);
    expect(detailState).toMatchObject({
      iterations: 2,
      cursor: {
        attempted_tool_calls: 1,
        mcp_audit: {
          status: "fallback",
          exact_starts: 0,
          exact_completions: 0,
          error: "No exact Coach MCP audit events were received",
        },
      },
    });
  });

  it("uses exact app-owned MCP events without double-counting provider hints", async () => {
    runtime.listenForMcpAudit.mockImplementationOnce(
      (_turnEpoch, onEvent) => ({
        drainAndStop: vi.fn(async () => {
          for (const [index, name] of [
            "query_recovery",
            "query_sleep",
          ].entries()) {
            const callId = `exact-${index}`;
            onEvent({
              version: 1,
              runtime_id: "runtime-1",
              turn_epoch: "turn-1",
              call_id: callId,
              tool_name: name,
              phase: "start",
              at_ms: 10 + index,
              input: { day: "2026-08-30" },
            });
            onEvent({
              version: 1,
              runtime_id: "runtime-1",
              turn_epoch: "turn-1",
              call_id: callId,
              tool_name: name,
              phase: "end",
              at_ms: 20 + index,
              duration_ms: 10,
              rows: 1,
              status: "ok",
              response: [{ score: 80 + index }],
            });
          }
        }),
      }),
    );
    runtime.prompt.mockImplementationOnce(async (_text, _signal, onUpdate) => {
      for (let index = 0; index < 2; index += 1) {
        onUpdate({
          sessionId: "session-1",
          update: {
            sessionUpdate: "tool_call",
            toolCallId: `provider-${index}`,
            title: "MCP: tool",
            status: "completed",
            rawInput: {},
            rawOutput: { success: true },
          },
        });
      }
      onUpdate({
        sessionId: "session-1",
        update: {
          sessionUpdate: "agent_message_chunk",
          content: { type: "text", text: "Exact answer." },
        },
      });
      return { stopReason: "end_turn", usage: {} };
    });
    const toolDetails: Array<{ name: string }> = [];
    const detailState = { iterations: 0 };
    const onToolUseStart = vi.fn();
    const onToolUseEnd = vi.fn();

    const result = await runCursorAcpTurn({
      userId: 7,
      threadId: 150,
      model: "gpt-5.6-luna",
      turn: { displayText: "Both", modelText: "Both", images: [] },
      conversation: [],
      toolDetails: toolDetails as never[],
      usage: {
        input_tokens_total: 0,
        output_tokens_total: 0,
        cache_creation_input_tokens_total: 0,
        cache_read_input_tokens_total: 0,
        calls: 0,
      },
      detailState,
      options: { onToolUseStart, onToolUseEnd },
    });

    expect(toolDetails.map((detail) => detail.name)).toEqual([
      "query_recovery",
      "query_sleep",
    ]);
    expect(onToolUseStart).toHaveBeenCalledTimes(2);
    expect(onToolUseEnd).toHaveBeenCalledTimes(2);
    expect(onToolUseStart).not.toHaveBeenCalledWith(
      expect.objectContaining({ name: "whoop_tool" }),
    );
    expect(result.messages.map((message) => message.role)).toEqual([
      "user",
      "assistant",
    ]);
    expect(detailState).toMatchObject({
      iterations: 3,
      cursor: {
        attempted_tool_calls: 2,
        mcp_audit: {
          status: "healthy",
          exact_starts: 2,
          exact_completions: 2,
          error: null,
        },
      },
    });
  });

  it("closes a started tool event when the prompt stops early", async () => {
    runtime.prompt.mockImplementationOnce(async (_text, _signal, onUpdate) => {
      onUpdate({
        sessionId: "session-1",
        update: {
          sessionUpdate: "tool_call",
          toolCallId: "pending-tool",
          title: "Query recovery",
          status: "in_progress",
          rawInput: {},
        },
      });
      return { stopReason: "max_tokens", usage: {} };
    });
    const onToolUseEnd = vi.fn();
    const toolDetails: never[] = [];

    await runCursorAcpTurn({
      userId: 7,
      threadId: 150,
      model: "gpt-5.6-luna",
      turn: { displayText: "Tools", modelText: "Tools", images: [] },
      conversation: [],
      toolDetails,
      usage: {
        input_tokens_total: 0,
        output_tokens_total: 0,
        cache_creation_input_tokens_total: 0,
        cache_read_input_tokens_total: 0,
        calls: 0,
      },
      detailState: { iterations: 0 },
      options: { onToolUseEnd },
    });

    expect(onToolUseEnd).toHaveBeenCalledWith(
      expect.objectContaining({ id: "pending-tool", status: "error" }),
    );
    expect(toolDetails).toHaveLength(1);
  });

  describe("abort and error compatibility (#552)", () => {
    function chunk(text: string) {
      return {
        sessionId: "session-1",
        update: {
          sessionUpdate: "agent_message_chunk" as const,
          content: { type: "text" as const, text },
        },
      };
    }

    it("leaves only consistent partial rows in the accumulator when a turn aborts mid-reply", async () => {
      const controller = new AbortController();
      const reason = new Error("user stopped");
      runtime.prompt.mockImplementationOnce(async (_text, _signal, onUpdate) => {
        onUpdate(chunk("Let me check. "));
        onUpdate({
          sessionId: "session-1",
          update: {
            sessionUpdate: "tool_call",
            toolCallId: "tool-1",
            title: "Query recovery",
            status: "in_progress",
            rawInput: {},
          },
        });
        onUpdate(chunk("Recovery is"));
        controller.abort(reason);
        throw reason;
      });
      const accumulator: Parameters<typeof runCursorAcpTurn>[0]["accumulator"] =
        [];
      const textDeltas: string[] = [];
      const detailState: DetailState = { iterations: 0 };

      await expect(
        runCursorAcpTurn(
          baseArgs(detailState, {
            accumulator,
            options: {
              signal: controller.signal,
              onTextDelta: (delta) => textDeltas.push(delta),
            },
          }),
        ),
      ).rejects.toBe(reason);

      // What persistence.flushAborted would write: the user turn plus the
      // reply streamed after the tool boundary. Pre-tool narration was live
      // only, and no tool_use row is left without its tool_result.
      expect(accumulator.map((row) => [row.role, row.content])).toEqual([
        ["user", "How is my recovery?"],
        ["assistant", "Recovery is"],
      ]);
      const blocks = accumulator.flatMap((row) =>
        Array.isArray(row.blocks) ? (row.blocks as Array<{ type: string }>) : [],
      );
      expect(blocks.filter((block) => block.type === "tool_use")).toHaveLength(
        blocks.filter((block) => block.type === "tool_result").length,
      );
      expect(textDeltas.join("")).toContain("Recovery is");
      expect(detailState.cursor).toMatchObject({
        requested_model: "gpt-5.6-luna",
        resolved_model: runtime.diagnostics.resolvedModel,
        transport: "acp",
        terminal_seen: false,
      });
    });

    it.each([
      ["auth", "Cursor API key rejected"],
      ["timeout", "Cursor coach timed out"],
      ["agent", "Cursor ACP prompt failed: ACP connection closed"],
    ] as const)(
      "propagates a %s classification unchanged with process diagnostics",
      async (reason, message) => {
        const { CursorAgentError } = await import("./cursor-errors");
        const failure = new CursorAgentError(reason, message);
        const previous = { ...runtime.diagnostics.process };
        runtime.diagnostics.process = {
          exitCode: null,
          signal: "SIGKILL",
          cancelled: reason === "timeout",
          timedOut: reason === "timeout",
        } as unknown as typeof runtime.diagnostics.process;
        runtime.prompt.mockRejectedValueOnce(failure);
        const detailState: DetailState = { iterations: 0 };
        try {
          await expect(runCursorAcpTurn(baseArgs(detailState))).rejects.toBe(
            failure,
          );
          expect(detailState.cursor!.acp!.process).toEqual({
            exit_code: null,
            signal: "SIGKILL",
            cancelled: reason === "timeout",
            timed_out: reason === "timeout",
          });
          expect(detailState.cursor!.requested_model).toBe("gpt-5.6-luna");
        } finally {
          runtime.diagnostics.process = previous;
        }
      },
    );
  });
});
