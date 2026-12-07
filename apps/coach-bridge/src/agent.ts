import type { Options, SDKMessage } from "@anthropic-ai/claude-agent-sdk";
import type { BridgeConfig } from "./config.ts";
import { buildClaudeEnv } from "./env.ts";
import { COACH_TOOL_PREFIX, buildSystemPrompt } from "./prompt.ts";
import type { ToolActivity, WorkLog } from "./store.ts";

/** The slice of the SDK's `query()` the bridge uses; injectable so tests run without Claude. */
export type QueryFn = (params: { prompt: string; options?: Options }) => AsyncIterable<SDKMessage>;

export const MAX_TURNS = 12;

/** Every built-in Claude Code tool we know of. `tools: []` already removes them; this is a second lock. */
export const DISALLOWED_BUILTIN_TOOLS = [
  "Bash",
  "BashOutput",
  "KillShell",
  "Read",
  "Write",
  "Edit",
  "MultiEdit",
  "NotebookEdit",
  "NotebookRead",
  "Glob",
  "Grep",
  "LS",
  "WebFetch",
  "WebSearch",
  "Task",
  "Agent",
  "TodoWrite",
  "Skill",
  "SlashCommand",
  "ExitPlanMode",
  "EnterPlanMode",
  "AskUserQuestion",
  "Monitor",
  "PowerShell",
  "REPL",
  "LSP",
];

export interface BuildOptionsInput {
  config: Pick<BridgeConfig, "claudeBin" | "claudeConfigDir" | "workDir" | "labServerUrl" | "model">;
  token: string;
  resumeSessionId: string | null;
  abortController: AbortController;
  parentEnv?: NodeJS.ProcessEnv;
  now?: Date;
  onStderr?: (data: string) => void;
}

/** Only tools served by the lab server's MCP endpoint (server name "coach") may run. */
export function isCoachTool(toolName: string): boolean {
  return toolName.startsWith(COACH_TOOL_PREFIX) && toolName.length > COACH_TOOL_PREFIX.length;
}

export function buildQueryOptions(input: BuildOptionsInput): Options {
  const { config } = input;
  const options: Options = {
    pathToClaudeCodeExecutable: config.claudeBin,
    cwd: config.workDir,
    env: buildClaudeEnv(input.parentEnv ?? process.env, config.claudeConfigDir),
    // Do not load ~/.claude settings, memory, CLAUDE.md, skills or project config.
    settingSources: [],
    systemPrompt: buildSystemPrompt(input.now),
    mcpServers: {
      coach: {
        type: "http",
        url: `${config.labServerUrl}/api/mcp`,
        headers: { Authorization: `Bearer ${input.token}` },
      },
    },
    strictMcpConfig: true,
    // Defense in depth: no built-in tools exist, the known ones are denied by
    // name, only coach MCP tools are pre-approved, and anything else that
    // still asks for permission is refused by canUseTool.
    tools: [],
    disallowedTools: [...DISALLOWED_BUILTIN_TOOLS],
    allowedTools: [`${COACH_TOOL_PREFIX}*`],
    permissionMode: "default",
    canUseTool: async (toolName) =>
      isCoachTool(toolName)
        ? { behavior: "allow" }
        : { behavior: "deny", message: "Coach can only read health data through its own data tools." },
    skills: [],
    plugins: [],
    agents: {},
    includePartialMessages: true,
    maxTurns: MAX_TURNS,
    persistSession: true,
    abortController: input.abortController,
  };
  if (input.resumeSessionId) options.resume = input.resumeSessionId;
  if (config.model) options.model = config.model;
  if (input.onStderr) options.stderr = input.onStderr;
  return options;
}

export type FailureKind = "claude_not_signed_in" | "rate_limited" | "overloaded" | "bridge_error";

export interface TurnFailure {
  kind: FailureKind;
  message: string;
}

export const LOGIN_COMMAND = "CLAUDE_CONFIG_DIR=~/.coach-bridge/claude claude auth login";

const NOT_SIGNED_IN =
  /not logged in|please run \/login|\/login|invalid api key|authentication[_ ]failed|oauth token|credentials|unauthenticated/i;
const RATE_LIMITED = /usage limit|rate[ _-]?limit|limit reached|too many requests|\b429\b|quota/i;

export function classifyFailure(input: { assistantError?: string | null; text?: string | null }): TurnFailure {
  const code = input.assistantError ?? "";
  const text = input.text ?? "";
  if (code === "authentication_failed" || NOT_SIGNED_IN.test(text)) {
    return {
      kind: "claude_not_signed_in",
      message: `Claude isn't signed in on your bridge computer. On that computer run \`${LOGIN_COMMAND}\`, then try again.`,
    };
  }
  if (code === "rate_limit" || code === "billing_error" || RATE_LIMITED.test(text)) {
    return {
      kind: "rate_limited",
      message: "Your Claude plan's usage limit was reached. Try again after it resets.",
    };
  }
  if (code === "overloaded") {
    return { kind: "overloaded", message: "Claude is overloaded right now. Try again in a moment." };
  }
  return {
    kind: "bridge_error",
    message: code
      ? `The Coach bridge hit an error (${code}). Check the bridge's terminal.`
      : "The Coach bridge hit an error. Check the bridge's terminal.",
  };
}

export type TurnEvent =
  | { type: "session"; sessionId: string }
  | { type: "text_delta"; text: string }
  | { type: "tool_use_start"; id: string; name: string }
  | {
      type: "tool_use_end";
      id: string;
      name: string;
      duration_ms: number;
      rows: number | null;
      status: "ok" | "error";
      error?: string;
    }
  | { type: "done"; reply: string; workLog: WorkLog }
  | { type: "error"; kind: string; message: string };

// Loose views of the SDK messages the bridge reads; the SDK's own types are
// very wide unions and the bridge only needs these few fields.
interface ContentBlock {
  type?: string;
  id?: string;
  name?: string;
  text?: string;
  tool_use_id?: string;
  is_error?: boolean;
  content?: unknown;
}
interface LooseMessage {
  type?: string;
  subtype?: string;
  session_id?: string;
  parent_tool_use_id?: string | null;
  error?: string;
  is_error?: boolean;
  result?: string;
  event?: {
    type?: string;
    content_block?: ContentBlock;
    delta?: { type?: string; text?: string };
  };
  message?: { content?: ContentBlock[] | string };
}

export function displayToolName(name: string): string {
  return name.startsWith(COACH_TOOL_PREFIX) ? name.slice(COACH_TOOL_PREFIX.length) : name;
}

function toolResultText(content: unknown): string {
  if (typeof content === "string") return content;
  if (Array.isArray(content)) {
    return content
      .map((part) => (part && typeof part === "object" && typeof (part as ContentBlock).text === "string" ? (part as ContentBlock).text : ""))
      .join("");
  }
  return "";
}

/** Best-effort row count from a tool result: a JSON array, or an object holding an array. */
export function countRows(text: string): number | null {
  try {
    const parsed: unknown = JSON.parse(text);
    if (Array.isArray(parsed)) return parsed.length;
    if (parsed && typeof parsed === "object") {
      for (const value of Object.values(parsed)) {
        if (Array.isArray(value)) return value.length;
      }
    }
  } catch {
    // not JSON
  }
  return null;
}

export interface RunTurnInput extends BuildOptionsInput {
  prompt: string;
}

const RESUME_FAILED = /no conversation found|session.*(not found|does not exist)/i;

/** Runs one chat turn and yields bridge events. Never throws for Claude failures; yields `error`. */
export async function* runTurn(query: QueryFn, input: RunTurnInput): AsyncGenerator<TurnEvent> {
  let resumeId = input.resumeSessionId;
  for (let attempt = 0; attempt < 2; attempt++) {
    let stderrTail = "";
    const options = buildQueryOptions({
      ...input,
      resumeSessionId: resumeId,
      onStderr: (data) => {
        stderrTail = (stderrTail + data).slice(-2000);
      },
    });
    const startedAt = Date.now();
    const tools = new Map<string, { name: string; startedAt: number }>();
    const activities: ToolActivity[] = [];
    const notes: string[] = [];
    let sawOutput = false;
    let finalText = "";
    let assistantError: string | null = null;
    let sessionAnnounced = false;
    let failure: TurnFailure | null = null;
    let reply: string | null = null;
    let retryFresh = false;

    try {
      for await (const raw of query({ prompt: input.prompt, options })) {
        const msg = raw as unknown as LooseMessage;
        if (!sessionAnnounced && typeof msg.session_id === "string" && msg.session_id) {
          sessionAnnounced = true;
          yield { type: "session", sessionId: msg.session_id };
        }
        const topLevel = msg.parent_tool_use_id == null;

        if (msg.type === "stream_event" && topLevel && msg.event) {
          const event = msg.event;
          if (event.type === "content_block_delta" && event.delta?.type === "text_delta" && event.delta.text) {
            sawOutput = true;
            yield { type: "text_delta", text: event.delta.text };
          } else if (event.type === "content_block_start" && event.content_block?.type === "tool_use") {
            const block = event.content_block;
            const id = block.id ?? `tool-${tools.size + 1}`;
            const name = displayToolName(block.name ?? "unknown");
            if (!tools.has(id)) {
              sawOutput = true;
              tools.set(id, { name, startedAt: Date.now() });
              yield { type: "tool_use_start", id, name };
            }
          }
        } else if (msg.type === "assistant" && topLevel) {
          if (msg.error) assistantError = msg.error;
          const content = Array.isArray(msg.message?.content) ? msg.message.content : [];
          const text = content
            .filter((block) => block.type === "text" && typeof block.text === "string")
            .map((block) => block.text)
            .join("");
          if (text.trim()) {
            finalText = text;
            if (content.some((block) => block.type === "tool_use")) notes.push(text.trim());
          }
          // Streaming normally announced tool starts already; cover a build that
          // delivers only complete messages.
          for (const block of content) {
            if (block.type === "tool_use" && block.id && !tools.has(block.id)) {
              const name = displayToolName(block.name ?? "unknown");
              tools.set(block.id, { name, startedAt: Date.now() });
              yield { type: "tool_use_start", id: block.id, name };
            }
          }
        } else if (msg.type === "user" && topLevel && Array.isArray(msg.message?.content)) {
          for (const block of msg.message.content) {
            if (block.type !== "tool_result" || !block.tool_use_id) continue;
            const known = tools.get(block.tool_use_id);
            if (!known) continue;
            tools.delete(block.tool_use_id);
            const text = toolResultText(block.content);
            const failed = block.is_error === true;
            const duration_ms = Math.max(0, Date.now() - known.startedAt);
            const rows = failed ? null : countRows(text);
            const error = failed ? text.slice(0, 200) || "Tool call failed" : undefined;
            activities.push({
              id: block.tool_use_id,
              name: known.name,
              state: "complete",
              status: failed ? "error" : "ok",
              duration_ms,
              rows,
              stage: null,
              stage_message: null,
              error: error ?? null,
            });
            yield {
              type: "tool_use_end",
              id: block.tool_use_id,
              name: known.name,
              duration_ms,
              rows,
              status: failed ? "error" : "ok",
              ...(error ? { error } : {}),
            };
          }
        } else if (msg.type === "result") {
          if (msg.subtype === "success" && msg.is_error !== true) {
            reply = typeof msg.result === "string" && msg.result.trim() ? msg.result : finalText;
          } else if (msg.subtype === "error_max_turns") {
            failure = {
              kind: "bridge_error",
              message: "Coach needed too many steps for that question. Try asking something narrower.",
            };
          } else {
            const text = typeof msg.result === "string" ? msg.result : "";
            if (attempt === 0 && resumeId && !sawOutput && RESUME_FAILED.test(text)) {
              retryFresh = true;
            } else {
              failure = classifyFailure({ assistantError, text });
            }
          }
        }
      }
    } catch (err) {
      if (input.abortController.signal.aborted) return;
      const text = `${err instanceof Error ? err.message : String(err)}\n${stderrTail}`;
      if (attempt === 0 && resumeId && !sawOutput && RESUME_FAILED.test(text)) {
        retryFresh = true;
      } else {
        failure = classifyFailure({ assistantError, text });
      }
    }

    if (retryFresh) {
      // The stored session no longer exists on this computer; start a fresh one.
      resumeId = null;
      continue;
    }
    if (input.abortController.signal.aborted) return;
    if (failure) {
      yield { type: "error", ...failure };
      return;
    }
    if (reply === null) {
      yield { type: "error", ...classifyFailure({ assistantError, text: stderrTail }) };
      return;
    }
    const workLog: WorkLog = {
      version: 1,
      status: "complete",
      duration_ms: Date.now() - startedAt,
      notes,
      tools: activities,
    };
    yield { type: "done", reply, workLog };
    return;
  }
}
