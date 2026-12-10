import { beforeEach, describe, expect, it, vi } from "vitest";

vi.mock("server-only", () => ({}));

const mocks = vi.hoisted(() => ({
  addChatMessages: vi.fn(),
  addChatLog: vi.fn(),
  run: vi.fn(),
}));

vi.mock("@/lib/db", () => ({
  addChatLog: mocks.addChatLog,
  addChatMessages: mocks.addChatMessages,
  getUserSettings: vi.fn(() => null),
  setChatThreadContext: vi.fn(),
  setChatThreadTitle: vi.fn(),
}));
vi.mock("./provider-runner", () => ({ runCoachProviderTurn: mocks.run }));
vi.mock("./provider", () => ({
  resolveCoachProvider: vi.fn(() => ({ provider: "cursor", model: "m" })),
  modelPrefForSelection: (s: { provider: string; model: string }) => `${s.provider}:${s.model}`,
  anthropicReasoningConfig: vi.fn(),
}));

const { createCoachTurnHandle, failedTurnMessage, runAndPersistCoachTurn } = await import("./persistence");
const { CursorAgentError } = await import("./cursor-key");

const turn = { displayText: "How did I sleep?", modelText: "How did I sleep?", images: [] };
const run = (options = {}, handle?: ReturnType<typeof createCoachTurnHandle>) =>
  runAndPersistCoachTurn(1, { id: 7 }, turn, [], null, "ios", "k", "env", options, handle);

beforeEach(() => vi.clearAllMocks());

describe("runAndPersistCoachTurn failure", () => {
  it("stores the user prompt and an error assistant row before rethrowing", async () => {
    const err = new CursorAgentError("timeout", "Cursor coach timed out");
    mocks.run.mockRejectedValueOnce(err);

    await expect(run()).rejects.toBe(err);

    expect(mocks.addChatMessages).toHaveBeenCalledTimes(1);
    const [threadId, rows, status] = mocks.addChatMessages.mock.calls[0];
    expect(threadId).toBe(7);
    expect(status).toBe("error");
    expect(rows[0]).toMatchObject({ role: "user", content: "How did I sleep?" });
    expect(rows[1]).toMatchObject({ role: "assistant" });
    expect(rows[1].content).toContain("took too long");
    expect(rows[1].content).toContain("Send your message again");
  });

  it("does not also flush the partial accumulator as aborted afterwards", async () => {
    mocks.run.mockRejectedValueOnce(new Error("boom"));
    const handle = createCoachTurnHandle(7);
    handle.accumulator.push({ role: "user", content: "x" });

    await expect(run({}, handle)).rejects.toThrow("boom");
    handle.flushAborted();

    expect(mocks.addChatMessages).toHaveBeenCalledTimes(1);
    expect(mocks.addChatMessages.mock.calls[0][2]).toBe("error");
  });

  it("leaves a user abort to flushAborted and stores no error row", async () => {
    const controller = new AbortController();
    mocks.run.mockImplementationOnce(async () => {
      controller.abort();
      throw new Error("aborted");
    });
    const handle = createCoachTurnHandle(7);
    handle.accumulator.push({ role: "user", content: "x" });

    await expect(run({ signal: controller.signal }, handle)).rejects.toThrow();
    expect(mocks.addChatMessages).not.toHaveBeenCalled();
    handle.flushAborted();
    expect(mocks.addChatMessages).toHaveBeenCalledWith(7, handle.accumulator, "aborted", null);
  });

  it("records what OpenAI reported for a failed ChatGPT turn in chat_logs details", async () => {
    const { ChatGptRequestError } = await import("./chatgpt-client");
    mocks.run.mockRejectedValueOnce(new ChatGptRequestError("unavailable", {
      stage: "http",
      status: 400,
      type: "invalid_request_error",
      code: "invalid_type",
      param: "instructions",
      requestId: "req_test",
      message: "Invalid type for 'instructions': expected a string, but got an array instead.",
    }));

    await expect(run()).rejects.toBeInstanceOf(ChatGptRequestError);

    const details = JSON.parse(mocks.addChatLog.mock.calls[0][0].details);
    expect(details.error_class).toBe("upstream_error");
    expect(details.upstream).toEqual({
      reason: "unavailable",
      stage: "http",
      status: 400,
      type: "invalid_request_error",
      code: "invalid_type",
      param: "instructions",
      request_id: "req_test",
      message: "Invalid type for 'instructions': expected a string, but got an array instead.",
    });
  });

  it("adds no upstream details for other providers' failures", async () => {
    mocks.run.mockRejectedValueOnce(new Error("boom"));
    await expect(run()).rejects.toThrow("boom");
    expect(JSON.parse(mocks.addChatLog.mock.calls[0][0].details)).not.toHaveProperty("upstream");
  });

  it("still rethrows the original failure when storing the error row fails", async () => {
    const err = new Error("boom");
    mocks.run.mockRejectedValueOnce(err);
    mocks.addChatMessages.mockImplementationOnce(() => {
      throw new Error("db down");
    });
    vi.spyOn(console, "warn").mockImplementation(() => undefined);

    await expect(run()).rejects.toBe(err);
  });
});

describe("failedTurnMessage", () => {
  it("separates timeouts from generic failures", () => {
    const timeout = failedTurnMessage({ status: 504, kind: "upstream_error", reason: "timeout", message: "x" });
    const generic = failedTurnMessage({ status: 500, kind: "server_error", message: "x" });
    expect(timeout).toContain("took too long");
    expect(generic).toContain("The model couldn't finish this reply.");
    expect(generic).toContain("Send your message again");
  });

  it("names the provider instead of a server error, and never repeats a raw upstream message", () => {
    const raw = '400 {"type":"error","error":{"message":"Schemas contains too many optional parameters"}}';
    expect(failedTurnMessage({ status: 500, kind: "server_error", message: raw }, "anthropic"))
      .toBe("This reply didn't finish. Claude couldn't finish this reply. Send your message again to retry.");
    expect(failedTurnMessage({ status: 502, kind: "upstream_error", message: "x" }, "chatgpt"))
      .toContain("ChatGPT couldn't finish this reply.");
    expect(failedTurnMessage({ status: 504, kind: "upstream_error", reason: "timeout", message: "x" }, "cursor"))
      .toContain("Cursor took too long to answer.");
    expect(failedTurnMessage({ status: 529, kind: "overloaded", reason: "overloaded", message: "x" }, "anthropic"))
      .toContain("Claude was busy");
    expect(failedTurnMessage({ status: 502, kind: "network_error", reason: "network", message: "x" }, "chatgpt"))
      .toContain("Coach couldn't reach ChatGPT.");
  });

  it("keeps the plan usage limit's own sentence", () => {
    const message = "You've reached a ChatGPT plan usage limit. Check Usage in ChatGPT Settings.";
    expect(failedTurnMessage({ status: 429, kind: "quota_exceeded", reason: "chatgpt_usage_limit", message }, "chatgpt"))
      .toBe(`This reply didn't finish. ${message} Send your message again to retry.`);
  });
});

describe("the model that wrote a turn", () => {
  it("is stamped on a failed turn, a finished turn, and a stopped turn", async () => {
    mocks.run.mockRejectedValueOnce(new Error("boom"));
    await expect(run()).rejects.toThrow("boom");
    expect(mocks.addChatMessages.mock.calls[0][3]).toBe("cursor:m");

    mocks.run.mockResolvedValueOnce({
      reply: "Slept well.",
      iterations: 1,
      messages: [
        { role: "user", content: "How did I sleep?" },
        { role: "assistant", content: "Slept well." },
      ],
    });
    await run();
    expect(mocks.addChatMessages.mock.calls[1][2]).toBe("complete");
    expect(mocks.addChatMessages.mock.calls[1][3]).toBe("cursor:m");

    const handle = createCoachTurnHandle(7, "chatgpt:gpt-6.2-sol");
    handle.accumulator.push({ role: "assistant", content: "partial" });
    handle.flushAborted();
    expect(mocks.addChatMessages).toHaveBeenLastCalledWith(7, handle.accumulator, "aborted", "chatgpt:gpt-6.2-sol");
  });
});
