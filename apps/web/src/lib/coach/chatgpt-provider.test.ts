// @vitest-environment node
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { listChatGptModels, sanitizeUpstreamMessage, streamChatGptResponse } from "./chatgpt-client";
import { runCoachProviderTurn, type CoachProviderTurnInput } from "./provider-runner";

const fakes = vi.hoisted(() => ({ credential: vi.fn(), execute: vi.fn(), dailySource: vi.fn() }));
vi.mock("server-only", () => ({}));
vi.mock("@/lib/db", () => ({ getUserSettings: () => null }));
vi.mock("@/lib/db/daily-source", async (importOriginal) => ({
  ...await importOriginal<typeof import("@/lib/db/daily-source")>(),
  getDailySource: fakes.dailySource,
}));
vi.mock("./chatgpt-auth", async (importOriginal) => ({
  ...await importOriginal<typeof import("./chatgpt-auth")>(),
  getChatGptAccessToken: fakes.credential,
}));
vi.mock("./tools", async (importOriginal) => ({
  ...await importOriginal<typeof import("./tools")>(),
  executeToolResult: fakes.execute,
}));

function turn(overrides: Partial<CoachProviderTurnInput> = {}): CoachProviderTurnInput {
  return {
    userId: 14,
    threadId: 7,
    selection: { provider: "chatgpt", model: "gpt-example" },
    turn: { displayText: "How is my recovery?", modelText: "How is my recovery?", images: [] },
    conversation: [],
    anthropicApiKey: "",
    anthropicApiKeyOrigin: "env",
    toolDetails: [],
    usage: { input_tokens_total: 0, output_tokens_total: 0, cache_read_input_tokens_total: 0, cache_creation_input_tokens_total: 0, calls: 0 },
    detailState: { iterations: 0 },
    options: {},
    ...overrides,
  };
}

const modelCall = {
  type: "function_call", name: "query_recovery", namespace: "whoop", call_id: "call_1",
  arguments: '{"start_date":"2026-12-09","end_date":"2026-12-09"}',
};

function complete(output: unknown[]) {
  return { type: "response.completed", response: { output, usage: {
    input_tokens: 123, output_tokens: 14, input_tokens_details: { cached_tokens: 23 },
  } } };
}

function stream(...events: unknown[]) {
  const encoder = new TextEncoder();
  const bytes = encoder.encode(events.map((event) => `data: ${JSON.stringify(event)}\r\n\r\n`).join(""));
  return new Response(new ReadableStream<Uint8Array>({
    start(controller) {
      // Split even the field names, separators, and accented characters.
      for (let index = 0; index < bytes.length; index += 7) controller.enqueue(bytes.slice(index, index + 7));
      controller.close();
    },
  }), { headers: { "Content-Type": "text/event-stream" } });
}

beforeEach(() => {
  fakes.credential.mockReset().mockResolvedValue("test-chatgpt-bearer");
  fakes.execute.mockReset();
  fakes.dailySource.mockReset().mockReturnValue("whoop");
});
afterEach(() => vi.unstubAllGlobals());

describe("Coach using a ChatGPT plan", () => {
  it("runs a tenant-scoped Whoop tool and streams a completed answer through the selected provider", async () => {
    const reply = "Café and an easy run today.";
    const reasoning = { type: "reasoning", id: "rs_1", encrypted_content: "opaque", summary: [] };
    const fetch = vi.fn()
      .mockResolvedValueOnce(stream(complete([reasoning, modelCall])))
      .mockResolvedValueOnce(stream(
        { type: "response.output_text.delta", delta: reply },
        complete([{ type: "message", content: [{ type: "output_text", text: reply }] }]),
      ));
    vi.stubGlobal("fetch", fetch);
    fakes.execute.mockResolvedValue({ type: "tool_result", tool_use_id: "call_1", content: '{"score":62}' });
    const onTextDelta = vi.fn();
    const input = turn({ options: { onTextDelta } });
    const result = await runCoachProviderTurn(input);
    expect(fetch).toHaveBeenCalledTimes(2);
    const [url, first] = fetch.mock.calls[0];
    expect(url).toBe("https://api.openai.com/v1/responses");
    expect(first.headers.Authorization).toBe("Bearer test-chatgpt-bearer");
    const firstPayload = JSON.parse(first.body);
    expect(firstPayload).toMatchObject({ model: "gpt-example", store: false, stream: true, tools: [{ type: "namespace", name: "whoop" }] });
    expect(firstPayload).not.toHaveProperty("previous_response_id");
    expect(firstPayload).not.toHaveProperty("max_output_tokens");
    expect(fakes.execute).toHaveBeenCalledWith(7, expect.objectContaining({ name: "query_recovery", id: "call_1" }), [], expect.objectContaining({ userId: 14 }));
    expect(JSON.parse(fetch.mock.calls[1][1].body).input).toEqual([
      ...firstPayload.input, reasoning, modelCall,
      { type: "function_call_output", call_id: "call_1", output: '{"score":62}' },
    ]);
    expect(result).toMatchObject({ reply, iterations: 1, messages: [
      { role: "user", content: input.turn.displayText },
      { role: "assistant", blocks: [{ type: "tool_use", id: "call_1" }] },
      { role: "user", blocks: [{ type: "tool_result", tool_use_id: "call_1" }] },
      { role: "assistant", content: reply },
    ] });
    expect(onTextDelta).toHaveBeenLastCalledWith(reply);
    expect(input.usage).toMatchObject({ input_tokens_total: 200, cache_read_input_tokens_total: 46, calls: 2, context_tokens: 123 });
  });

  it("sends a request in the Responses API's shape: instructions as one string", async () => {
    // Production: every ChatGPT turn failed with a 400 invalid_type on
    // 'instructions' because the Anthropic system-prompt block array was sent.
    fakes.dailySource.mockReturnValue("garmin");
    const fetch = vi.fn().mockResolvedValue(stream(complete([
      { type: "message", content: [{ type: "output_text", text: "Okay." }] },
    ])));
    vi.stubGlobal("fetch", fetch);
    await runCoachProviderTurn(turn());
    const payload = JSON.parse(fetch.mock.calls[0][1].body);

    expect(typeof payload.instructions).toBe("string");
    expect(payload.instructions).toMatch(/^Today's date is \d{4}-\d{2}-\d{2}\.\n\n/);
    expect(payload.instructions).not.toContain("[object Object]");
    // The user's main device reaches the prompt, as on the Anthropic loop.
    expect(fakes.dailySource).toHaveBeenCalledWith(14);
    expect(payload.instructions).toContain("main device is a Garmin watch");

    expect(Object.keys(payload).sort()).toEqual(["input", "instructions", "model", "store", "stream", "tools"]);
    expect(payload.input).toEqual([{ role: "user", content: [{ type: "input_text", text: "How is my recovery?" }] }]);
    const [namespace] = payload.tools;
    expect(namespace).toMatchObject({ type: "namespace", name: "whoop", description: expect.any(String) });
    expect(namespace.tools.length).toBeGreaterThan(0);
    for (const tool of namespace.tools) {
      expect(Object.keys(tool).sort()).toEqual(["description", "name", "parameters", "strict", "type"]);
      expect(tool).toMatchObject({ type: "function", name: expect.stringMatching(/^\w{1,64}$/), strict: false });
      expect(tool.parameters).toMatchObject({ type: "object" });
    }
  });

  it("keeps OpenAI's status, code, param, request id and message from a rejected request", async () => {
    vi.stubGlobal("fetch", vi.fn().mockResolvedValue(Response.json({ error: {
      type: "invalid_request_error",
      code: "invalid_type",
      param: "instructions",
      message: "Invalid type for 'instructions': expected a string, but got an array instead.",
    } }, { status: 400, headers: { "x-oai-request-id": "req_abc123" } })));

    await expect(streamChatGptResponse(14, {}, vi.fn())).rejects.toMatchObject({
      reason: "unavailable",
      status: 400,
      code: "invalid_type",
      requestId: "req_abc123",
      upstream: {
        stage: "http",
        status: 400,
        type: "invalid_request_error",
        code: "invalid_type",
        param: "instructions",
        requestId: "req_abc123",
        message: "Invalid type for 'instructions': expected a string, but got an array instead.",
      },
    });
  });

  it("keeps the request id and message of a failure inside an accepted stream", async () => {
    const error = {
      type: "invalid_request_error",
      code: "subscription_sharing_usage_limit_exceeded",
      message: "The ChatGPT user has reached their Subscription Sharing usage limit.",
    };
    const response = stream({ type: "error", error }, { type: "response.failed", response: { status: "failed", error } });
    response.headers.set("x-oai-request-id", "req_stream1");
    vi.stubGlobal("fetch", vi.fn().mockResolvedValue(response));

    await expect(streamChatGptResponse(14, {}, vi.fn())).rejects.toMatchObject({
      reason: "quota",
      upstream: { stage: "stream", status: 200, requestId: "req_stream1", message: error.message },
    });
  });

  it("records why a stream ended without a completed response", async () => {
    vi.stubGlobal("fetch", vi.fn().mockResolvedValue(stream({ type: "response.output_text.delta", delta: "Partial" })));
    await expect(streamChatGptResponse(14, {}, vi.fn())).rejects.toMatchObject({
      reason: "unavailable",
      upstream: { stage: "stream", status: 200, message: "stream ended before response.completed" },
    });
  });

  it("strips credentials and quoted request content from an upstream message", () => {
    const message = sanitizeUpstreamMessage(
      "Invalid value 'my private note about my knee' for 'input[0].content'. You've used Bearer abc.def.ghi " +
      "and eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxIn0.c2lnbmF0dXJl for person@example.com, key sk-proj-0123456789abcdefghijklmnopqrstuv.",
    );
    expect(message).toBe(
      "Invalid value '…' for 'input[0].content'. You've used Bearer [redacted] " +
      "and [redacted] for [email], key [redacted].",
    );
    expect(sanitizeUpstreamMessage("x".repeat(1000))).toBe("[redacted]");
    expect(sanitizeUpstreamMessage("word ".repeat(200))!.length).toBe(300);
    expect(sanitizeUpstreamMessage(undefined)).toBeUndefined();
  });

  it("uses existing thread context and drops orphaned tool blocks", async () => {
    const fetch = vi.fn().mockResolvedValue(stream(complete([
      { type: "message", content: [{ type: "output_text", text: "Okay." }] },
    ])));
    vi.stubGlobal("fetch", fetch);
    await runCoachProviderTurn(turn({ conversation: [
      { role: "assistant", contentBlocks: [{ type: "text", text: "Earlier reply" }, { type: "tool_use", id: "missing", name: "query_recovery", input: {} }], images: [] },
      { role: "assistant", contentBlocks: [{ type: "tool_use", id: "paired", name: "query_sleep", input: {} }], images: [] },
      { role: "user", contentBlocks: [{ type: "tool_result", tool_use_id: "paired", content: '{"hours":8}' }], images: [] },
    ] }));
    expect(JSON.parse(fetch.mock.calls[0][1].body).input).toEqual([
      { role: "assistant", content: "Earlier reply" },
      { type: "function_call", call_id: "paired", name: "query_sleep", namespace: "whoop", arguments: "{}" },
      { type: "function_call_output", call_id: "paired", output: '{"hours":8}' },
      { role: "user", content: [{ type: "input_text", text: "How is my recovery?" }] },
    ]);
  });

  it("rejects a tool outside the registered namespace before executing any tool", async () => {
    vi.stubGlobal("fetch", vi.fn().mockResolvedValue(stream(complete([modelCall, { ...modelCall, call_id: "call_2", namespace: "foreign" }]))));
    await expect(runCoachProviderTurn(turn())).rejects.toMatchObject({ reason: "unavailable" });
    expect(fakes.execute).not.toHaveBeenCalled();
  });

  it("requires response.completed and surfaces plan limits without a second inference request", async () => {
    const fetch = vi.fn()
      .mockResolvedValueOnce(stream({ type: "response.output_text.delta", delta: "Partial" }))
      .mockResolvedValueOnce(Response.json({ error: { code: "subscription_sharing_usage_limit_exceeded", message: "private upstream detail" } }, { status: 429 }));
    vi.stubGlobal("fetch", fetch);
    await expect(streamChatGptResponse(14, {}, vi.fn())).rejects.toMatchObject({ reason: "unavailable" });
    await expect(streamChatGptResponse(14, {}, vi.fn())).rejects.toMatchObject({ reason: "quota", status: 429 });
    expect(fetch).toHaveBeenCalledTimes(2);
  });

  it("surfaces a plan limit from the nested error in an accepted stream", async () => {
    const error = { code: "subscription_sharing_usage_limit_exceeded", message: "private upstream detail" };
    const fetch = vi.fn().mockResolvedValue(stream(
      { type: "response.in_progress", response: { status: "in_progress" } },
      { type: "error", error },
      { type: "response.failed", response: { status: "failed", error } },
    ));
    vi.stubGlobal("fetch", fetch);

    await expect(streamChatGptResponse(14, {}, vi.fn())).rejects.toMatchObject({
      reason: "quota",
      code: "subscription_sharing_usage_limit_exceeded",
    });
    expect(fetch).toHaveBeenCalledOnce();
  });

  it("only returns visible models after checking account authorization", async () => {
    const fetch = vi.fn().mockResolvedValue(Response.json({ models: [
      { slug: "example", display_name: "Example", visibility: "list" },
      { slug: "hidden", display_name: "Hidden", visibility: "hide" },
    ] }));
    vi.stubGlobal("fetch", fetch);
    expect(await listChatGptModels(14)).toEqual([{ id: "example", display_name: "Example" }]);
    fakes.credential.mockRejectedValueOnce(new Error("Unauthorized test user"));
    await expect(listChatGptModels(15)).rejects.toThrow("Unauthorized test user");
    expect(fetch).toHaveBeenCalledTimes(1);
  });

  it("renews a rejected bearer, uses the replacement, and reads that grant's catalog", async () => {
    let accessToken = "initial-grant";
    fakes.credential.mockImplementation(async (_userId, rejected) => {
      if (rejected === accessToken) accessToken = "replacement-grant";
      return accessToken;
    });
    const fetch = vi.fn()
      .mockResolvedValueOnce(Response.json({ models: [{ slug: "first", display_name: "First", visibility: "list" }] }))
      .mockResolvedValueOnce(Response.json({ detail: "Rejected bearer" }, { status: 401 }))
      .mockResolvedValueOnce(stream(complete([{ type: "message", content: [{ type: "output_text", text: "Okay." }] }])))
      .mockResolvedValueOnce(Response.json({ models: [{ slug: "second", display_name: "Second", visibility: "list" }] }));
    vi.stubGlobal("fetch", fetch);
    expect(await listChatGptModels(14)).toEqual([{ id: "first", display_name: "First" }]);
    await expect(streamChatGptResponse(14, {}, vi.fn())).resolves.toMatchObject({ output: [{ type: "message" }] });
    expect(fakes.credential).toHaveBeenCalledWith(14, "initial-grant");
    expect(fetch.mock.calls[2][1].headers.Authorization).toBe("Bearer replacement-grant");
    expect(await listChatGptModels(14)).toEqual([{ id: "second", display_name: "Second" }]);
    expect(fetch).toHaveBeenCalledTimes(4);
  });

  it("never caches a catalog response that raced a rejected bearer", async () => {
    let finishCatalog!: (response: Response) => void;
    const fetch = vi.fn()
      .mockReturnValueOnce(new Promise((resolve) => { finishCatalog = resolve; }))
      .mockResolvedValueOnce(Response.json({ detail: "Rejected bearer" }, { status: 401 }))
      .mockResolvedValueOnce(Response.json({ models: [] }));
    vi.stubGlobal("fetch", fetch);
    fakes.credential.mockImplementation(async (_userId, rejected) => {
      if (rejected) throw new Error("Temporary refresh failure");
      return "racing-grant";
    });
    const catalog = listChatGptModels(14);
    await vi.waitFor(() => expect(fetch).toHaveBeenCalledOnce());
    await expect(streamChatGptResponse(14, {}, vi.fn())).rejects.toMatchObject({ reason: "unavailable" });
    finishCatalog(Response.json({ models: [{ slug: "old-model", display_name: "Old", visibility: "list" }] }));
    await expect(catalog).resolves.toHaveLength(1);
    expect(await listChatGptModels(14)).toEqual([]);
    expect(fetch).toHaveBeenCalledTimes(3);
  });
});
