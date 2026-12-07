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
    expect(mocks.addChatMessages).toHaveBeenCalledWith(7, handle.accumulator, "aborted");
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
    expect(generic).toContain("Something went wrong");
    expect(generic).toContain("Send your message again");
  });
});
