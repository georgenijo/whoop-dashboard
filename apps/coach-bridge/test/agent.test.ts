import assert from "node:assert/strict";
import { describe, it } from "node:test";
import type { Options, SDKMessage } from "@anthropic-ai/claude-agent-sdk";
import {
  DISALLOWED_BUILTIN_TOOLS,
  MAX_TURNS,
  buildQueryOptions,
  classifyFailure,
  countRows,
  isCoachTool,
  runTurn,
  type QueryFn,
  type TurnEvent,
} from "../src/agent.ts";
import { buildClaudeEnv } from "../src/env.ts";
import { buildSystemPrompt } from "../src/prompt.ts";
import { successTurn, toolTurn } from "./helpers.ts";

const config = {
  claudeBin: "/opt/bin/claude",
  claudeConfigDir: "/home/u/.coach-bridge/claude",
  workDir: "/home/u/.coach-bridge/work",
  labServerUrl: "https://lab.example:3790",
  model: undefined as string | undefined,
};

describe("environment scrubbing", () => {
  const parent: NodeJS.ProcessEnv = {
    PATH: "/usr/bin",
    HOME: "/home/u",
    LANG: "en_US.UTF-8",
    ANTHROPIC_API_KEY: "sk-ant-1",
    ANTHROPIC_AUTH_TOKEN: "tok",
    ANTHROPIC_BASE_URL: "https://proxy.example",
    ANTHROPIC_MODEL: "x",
    ANTHROPIC_CUSTOM_HEADERS: "x: y",
    CLAUDE_CODE_USE_BEDROCK: "1",
    CLAUDE_CODE_USE_VERTEX: "1",
    CLAUDE_CODE_OAUTH_TOKEN: "oauth",
    OPENAI_API_KEY: "sk-openai",
    SOME_VENDOR_API_KEY: "k",
    SOME_BASE_URL: "https://x",
    CLAUDE_CONFIG_DIR: "/home/u/.claude",
    CLAUDE_MODEL: "kept-by-bridge-not-child",
  };
  const env = buildClaudeEnv(parent, config.claudeConfigDir);

  it("removes every ANTHROPIC_*, provider switch, API key and base URL variable", () => {
    for (const name of Object.keys(env)) {
      assert.ok(!/^ANTHROPIC/i.test(name), `${name} leaked`);
    }
    for (const name of [
      "CLAUDE_CODE_USE_BEDROCK",
      "CLAUDE_CODE_USE_VERTEX",
      "CLAUDE_CODE_OAUTH_TOKEN",
      "OPENAI_API_KEY",
      "SOME_VENDOR_API_KEY",
      "SOME_BASE_URL",
    ]) {
      assert.ok(!(name in env), `${name} leaked`);
    }
  });

  it("points CLAUDE_CONFIG_DIR at the bridge's own login and keeps harmless variables", () => {
    assert.equal(env.CLAUDE_CONFIG_DIR, config.claudeConfigDir);
    assert.equal(env.PATH, "/usr/bin");
    assert.equal(env.HOME, "/home/u");
    assert.equal(env.LANG, "en_US.UTF-8");
  });

  it("does not mutate the parent environment", () => {
    assert.equal(parent.ANTHROPIC_API_KEY, "sk-ant-1");
    assert.equal(parent.CLAUDE_CONFIG_DIR, "/home/u/.claude");
  });

  it("is what buildQueryOptions hands to the SDK", () => {
    const options = buildQueryOptions({
      config,
      token: "t",
      resumeSessionId: null,
      abortController: new AbortController(),
      parentEnv: parent,
    });
    assert.ok(options.env);
    assert.ok(!Object.keys(options.env).some((name) => /^ANTHROPIC/i.test(name)));
    assert.equal(options.env.CLAUDE_CONFIG_DIR, config.claudeConfigDir);
    assert.ok(!("CLAUDE_CODE_USE_BEDROCK" in options.env));
    assert.ok(!("CLAUDE_CODE_USE_VERTEX" in options.env));
  });
});

describe("query() options", () => {
  const abortController = new AbortController();
  const options = buildQueryOptions({
    config,
    token: "lab-token",
    resumeSessionId: "sess-9",
    abortController,
    parentEnv: { PATH: "/usr/bin" },
    now: new Date(2026, 11, 7, 9, 30),
  });

  it("uses the configured claude binary, empty work dir and no settings sources", () => {
    assert.equal(options.pathToClaudeCodeExecutable, "/opt/bin/claude");
    assert.equal(options.cwd, config.workDir);
    assert.deepEqual(options.settingSources, []);
    assert.equal(options.strictMcpConfig, true);
  });

  it("registers only the lab coach MCP server with the user's bearer token", () => {
    assert.deepEqual(options.mcpServers, {
      coach: {
        type: "http",
        url: "https://lab.example:3790/api/mcp",
        headers: { Authorization: "Bearer lab-token" },
      },
    });
  });

  it("disables every built-in tool and denies the known ones by name", () => {
    assert.deepEqual(options.tools, []);
    for (const tool of ["Bash", "Read", "Write", "Edit", "Glob", "Grep", "WebFetch", "WebSearch", "Task", "Agent", "TodoWrite"]) {
      assert.ok(options.disallowedTools?.includes(tool), `${tool} must be disallowed`);
    }
    assert.deepEqual(options.disallowedTools, DISALLOWED_BUILTIN_TOOLS);
    assert.deepEqual(options.allowedTools, ["mcp__coach__*"]);
    assert.equal(options.permissionMode, "default");
    assert.notEqual(options.permissionMode, "bypassPermissions");
    assert.ok(!options.allowDangerouslySkipPermissions);
    assert.deepEqual(options.skills, []);
    assert.deepEqual(options.plugins, []);
  });

  it("canUseTool allows coach MCP tools and denies everything else", async () => {
    const canUseTool = options.canUseTool!;
    assert.ok(canUseTool);
    const ctx = { signal: new AbortController().signal } as Parameters<NonNullable<Options["canUseTool"]>>[2];
    for (const name of ["mcp__coach__query_recovery", "mcp__coach__query_daily_snapshot"]) {
      assert.equal((await canUseTool(name, {}, ctx))?.behavior, "allow", name);
    }
    for (const name of ["Bash", "Read", "Write", "WebFetch", "Task", "mcp__other__thing", "mcp__coach__", "mcp__coachevil__x", "query_recovery"]) {
      assert.equal((await canUseTool(name, {}, ctx))?.behavior, "deny", name);
    }
    assert.ok(isCoachTool("mcp__coach__query_sleep"));
    assert.ok(!isCoachTool("mcp__coachx__query_sleep"));
  });

  it("streams partial messages, caps turns, resumes the session and uses the abort controller", () => {
    assert.equal(options.includePartialMessages, true);
    assert.equal(options.maxTurns, MAX_TURNS);
    assert.ok(MAX_TURNS >= 4 && MAX_TURNS <= 30);
    assert.equal(options.resume, "sess-9");
    assert.equal(options.abortController, abortController);
    assert.equal(options.persistSession, true);
  });

  it("puts today's date in the system prompt and omits resume / model when unset", () => {
    assert.equal(typeof options.systemPrompt, "string");
    assert.match(String(options.systemPrompt), /Today's date is 2026-12-07/);
    assert.ok(!("model" in options));
    const fresh = buildQueryOptions({ config, token: "t", resumeSessionId: null, abortController, parentEnv: {} });
    assert.ok(!("resume" in fresh));
  });

  it("passes CLAUDE_MODEL through when configured", () => {
    const withModel = buildQueryOptions({
      config: { ...config, model: "claude-sonnet-5-5" },
      token: "t",
      resumeSessionId: null,
      abortController,
      parentEnv: {},
    });
    assert.equal(withModel.model, "claude-sonnet-5-5");
  });
});

describe("system prompt", () => {
  it("keeps the coach persona and read-only tool guidance, drops server-only features", () => {
    const prompt = buildSystemPrompt(new Date(2026, 0, 2));
    assert.match(prompt, /^Today's date is 2026-01-02/);
    assert.match(prompt, /personal health and performance analyst/);
    for (const tool of ["query_recovery", "query_sleep", "query_strain", "query_workouts", "query_naps", "query_steps", "query_journal", "query_daily_snapshot", "query_workout_plans"]) {
      assert.ok(prompt.includes(tool), tool);
    }
    assert.ok(!prompt.includes("coach-blocks"));
    assert.ok(!/save_workout_plan\(|call trigger_whoop_sync/.test(prompt));
  });
});

describe("failure classification", () => {
  it("maps login, usage-limit and other failures", () => {
    assert.equal(classifyFailure({ assistantError: "authentication_failed" }).kind, "claude_not_signed_in");
    assert.equal(classifyFailure({ text: "Not logged in · Please run /login" }).kind, "claude_not_signed_in");
    assert.equal(classifyFailure({ assistantError: "rate_limit" }).kind, "rate_limited");
    assert.equal(classifyFailure({ text: "Claude AI usage limit reached" }).kind, "rate_limited");
    assert.equal(classifyFailure({ assistantError: "overloaded" }).kind, "overloaded");
    assert.equal(classifyFailure({ text: "kaboom" }).kind, "bridge_error");
    assert.equal(classifyFailure({}).kind, "bridge_error");
  });

  it("never copies raw error text into the user-facing message", () => {
    const failure = classifyFailure({ text: "secret-token-abc exploded" });
    assert.ok(!failure.message.includes("secret-token-abc"));
  });
});

async function collect(query: QueryFn, extra: { resumeSessionId?: string | null; abort?: AbortController } = {}): Promise<TurnEvent[]> {
  const events: TurnEvent[] = [];
  for await (const event of runTurn(query, {
    config,
    token: "t",
    prompt: "hi",
    resumeSessionId: extra.resumeSessionId ?? null,
    abortController: extra.abort ?? new AbortController(),
    parentEnv: {},
  })) {
    events.push(event);
  }
  return events;
}

const fromMessages = (messages: unknown[]): QueryFn => () =>
  (async function* () {
    for (const message of messages) yield message as SDKMessage;
  })();

describe("runTurn", () => {
  it("maps a tool turn to session / text / tool events and a work log", async () => {
    const events = await collect(fromMessages(toolTurn("s1")));
    assert.deepEqual(events.map((e) => e.type), ["session", "text_delta", "tool_use_start", "tool_use_end", "text_delta", "done"]);
    const done = events.at(-1);
    assert.ok(done && done.type === "done");
    assert.equal(done.reply, "Recovery 71%.");
    assert.equal(done.workLog.tools.length, 1);
    assert.equal(done.workLog.tools[0].name, "query_recovery");
    assert.equal(done.workLog.tools[0].rows, 2);
    assert.deepEqual(done.workLog.notes, ["Looking."]);
  });

  it("reports tool errors with status error", async () => {
    const messages = toolTurn("s1");
    (messages[4] as { message: { content: Array<Record<string, unknown>> } }).message.content[0].is_error = true;
    const events = await collect(fromMessages(messages));
    const end = events.find((e) => e.type === "tool_use_end");
    assert.ok(end && end.type === "tool_use_end");
    assert.equal(end.status, "error");
    assert.equal(end.rows, null);
    assert.ok(end.error);
  });

  it("ignores subagent traffic (parent_tool_use_id set)", async () => {
    const events = await collect(
      fromMessages([
        { type: "stream_event", parent_tool_use_id: "x", event: { type: "content_block_delta", delta: { type: "text_delta", text: "nope" } } },
        ...successTurn("s2", "fine"),
      ]),
    );
    assert.ok(!events.some((e) => e.type === "text_delta" && e.text === "nope"));
  });

  it("falls back to a fresh session when the stored session is gone", async () => {
    const seen: Array<string | undefined> = [];
    const query: QueryFn = ({ options }) => {
      seen.push(options?.resume);
      if (options?.resume) {
        return (async function* (): AsyncGenerator<SDKMessage> {
          throw new Error("No conversation found with session ID: old");
        })();
      }
      return fromMessages(successTurn("fresh", "recovered"))({ prompt: "" });
    };
    const events = await collect(query, { resumeSessionId: "old" });
    assert.deepEqual(seen, ["old", undefined]);
    assert.equal(events.at(-1)?.type, "done");
  });

  it("emits nothing after an abort", async () => {
    const abort = new AbortController();
    const query: QueryFn = () =>
      (async function* (): AsyncGenerator<SDKMessage> {
        abort.abort();
        throw new Error("aborted");
      })();
    assert.deepEqual(await collect(query, { abort }), []);
  });

  it("errors when the stream ends without a result", async () => {
    const events = await collect(fromMessages([{ type: "system", subtype: "init", session_id: "s" }]));
    assert.equal(events.at(-1)?.type, "error");
  });

  it("counts rows from arrays and wrapped arrays", () => {
    assert.equal(countRows("[1,2,3]"), 3);
    assert.equal(countRows('{"rows":[1,2]}'), 2);
    assert.equal(countRows("not json"), null);
    assert.equal(countRows('{"a":1}'), null);
  });
});
