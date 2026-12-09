// @vitest-environment node
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cursorProviderEnabled } from "@/lib/coach/provider";
import { createChatThread } from "@/lib/db";
import { runAndPersistCoachTurn } from "@/lib/coach/persistence";
import { ChatGptAuthError, getChatGptAccessToken } from "@/lib/coach/chatgpt-auth";
import { resolveApiKeyForUser } from "@/lib/coach/api-key";
import sharp from "sharp";
import { AnthropicModelCatalogError } from "@/lib/coach/anthropic-models";

vi.mock("server-only", () => ({}));

const testState = vi.hoisted(() => ({
  afterCallbacks: [] as Array<() => void | Promise<void>>,
  thread: { id: 42, title: "existing" } as { id: number; title: string | null },
  conversation: [] as Array<{
    role: "user" | "assistant";
    contentBlocks: unknown[];
    images: [];
  }>,
  provider: "anthropic" as "anthropic" | "cursor" | "chatgpt",
}));

vi.mock("next/server", () => ({
  after: vi.fn((fn: () => void | Promise<void>) => {
    testState.afterCallbacks.push(fn);
  }),
}));

vi.mock("@/lib/auth", () => ({
  requireAuth: vi.fn(async () => ({
    user: {
      id: 1,
      email: "test@example.com",
      name: null,
      apple_sub: "test-sub",
      timezone: null,
    },
    source: "ios" as const,
  })),
}));

vi.mock("@/lib/db", () => ({
  createChatThread: vi.fn(() => testState.thread),
  getChatThreadById: vi.fn(() => testState.thread),
  getChatThreadConversation: vi.fn(() => testState.conversation),
  setChatThreadTitle: vi.fn(),
  getUserSettings: vi.fn(() => null),
}));

// Stub the BYOK resolver so the route always sees a usable key in tests.
// (Real resolver reads getUserSettings + process.env.ANTHROPIC_API_KEY.)
vi.mock("@/lib/coach/api-key", () => ({
  resolveApiKeyForUser: vi.fn(() => ({ key: "test-key", origin: "env" })),
  MissingApiKeyError: class MissingApiKeyError extends Error {},
  BadApiKeyError: class BadApiKeyError extends Error {
    constructor(public readonly origin: "user" | "env") {
      super(`Anthropic API key rejected (origin=${origin})`);
    }
  },
}));

vi.mock("@/lib/coach/provider", async (importOriginal) => ({
  // The real parsers, so the expected-model check compares as in production.
  ...(await importOriginal<typeof import("@/lib/coach/provider")>()),
  cursorProviderEnabled: vi.fn(() => true),
  modelPrefForSelection: ({ provider, model }: { provider: string; model: string }) => `${provider}:${model}`,
  resolveCoachProvider: vi.fn(() => ({
    provider: testState.provider,
    model: { cursor: "composer-2.5", anthropic: "claude-sonnet-4-6", chatgpt: "gpt-example" }[testState.provider],
  })),
}));

vi.mock("@/lib/coach/chatgpt-auth", async (importOriginal) => ({
  ...await importOriginal<typeof import("@/lib/coach/chatgpt-auth")>(),
  getChatGptAccessToken: vi.fn(),
}));

type RunOpts = {
  onTextDelta?: (text: string) => void;
  onToolUseStart?: (event: { id: string; name: string; input: unknown }) => void;
  onToolUseEnd?: (event: {
    id: string;
    name: string;
    duration_ms: number;
    rows: number | null;
    status: "ok" | "error";
    error?: string;
    response?: unknown;
  }) => void;
  onToolProgress?: (event: { id: string; tool: string; stage: string; message?: string }) => void;
};

const completedWorkLog = {
  version: 1 as const,
  status: "complete" as const,
  duration_ms: 12,
  notes: [],
  tools: [],
};

let runAndPersistImpl: (
  userId: unknown,
  thread: unknown,
  lastUser: unknown,
  conversation: unknown,
  days: unknown,
  source: unknown,
  apiKey: unknown,
  apiKeyOrigin: unknown,
  options: RunOpts,
) => Promise<{ reply: string; workLog: typeof completedWorkLog }> = async () => ({
  reply: "ok",
  workLog: completedWorkLog,
});

vi.mock("@/lib/coach/persistence", () => ({
  runAndPersistCoachTurn: vi.fn(
    (
      userId: unknown,
      thread: unknown,
      lastUser: unknown,
      conversation: unknown,
      days: unknown,
      source: unknown,
      apiKey: unknown,
      apiKeyOrigin: unknown,
      options: RunOpts,
    ) =>
      runAndPersistImpl(
        userId,
        thread,
        lastUser,
        conversation,
        days,
        source,
        apiKey,
        apiKeyOrigin,
        options,
      ),
  ),
  createCoachTurnHandle: vi.fn(() => ({
    accumulator: [],
    markCommitted: () => undefined,
    flushAborted: () => undefined,
  })),
  titleChatThread: vi.fn(async () => undefined),
}));

import { getUserSettings, setChatThreadTitle } from "@/lib/db";
import { titleChatThread } from "@/lib/coach/persistence";
import { POST } from "./route";

function makeRequest(body: unknown, query?: string): Request {
  const url = `http://localhost/api/chat${query ? `?${query}` : ""}`;
  return new Request(url, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify(body),
  });
}

async function makePng(): Promise<Uint8Array<ArrayBuffer>> {
  const buffer = await sharp({
    create: {
      width: 12,
      height: 8,
      channels: 4,
      background: { r: 100, g: 40, b: 200, alpha: 0.5 },
    },
  })
    .png()
    .toBuffer();
  // `new Blob([...])` (a BlobPart[]) wants an ArrayBufferView backed by a
  // plain ArrayBuffer. Node's Buffer.buffer is typed ArrayBufferLike (it
  // may be backed by a SharedArrayBuffer), so it isn't structurally
  // assignable to BlobPart even though it's fine at runtime. Copying into a
  // fresh Uint8Array gives a real ArrayBuffer-backed view — but the return
  // type must be pinned to `Uint8Array<ArrayBuffer>` explicitly, since a
  // bare `Uint8Array` annotation defaults the generic back to
  // `ArrayBufferLike` and reintroduces the same mismatch at call sites.
  return new Uint8Array(buffer);
}

function makeMultipartRequest(
  form: FormData,
  query = "stream=false",
  headers?: HeadersInit,
): Request {
  return new Request(`http://localhost/api/chat?${query}`, {
    method: "POST",
    headers,
    body: form,
  });
}

async function readEntireStream(stream: ReadableStream<Uint8Array>): Promise<string> {
  const reader = stream.getReader();
  const decoder = new TextDecoder();
  let out = "";
  for (;;) {
    const { value, done } = await reader.read();
    if (done) break;
    out += decoder.decode(value, { stream: true });
  }
  out += decoder.decode();
  return out;
}

beforeEach(() => {
  process.env.VAULT_KEY = Buffer.alloc(32, 3).toString("base64");
});

afterEach(() => {
  runAndPersistImpl = async () => ({ reply: "ok", workLog: completedWorkLog });
  testState.afterCallbacks.length = 0;
  testState.thread = { id: 42, title: "existing" };
  testState.conversation = [];
  testState.provider = "anthropic";
  vi.clearAllMocks();
});

describe("POST /api/chat — SSE wiring", () => {
  it("uses only the account's ChatGPT authorization and pins the selected provider to the turn", async () => {
    testState.provider = "chatgpt";
    testState.thread.title = null;
    vi.mocked(getChatGptAccessToken).mockResolvedValueOnce("authorized-bearer");
    const res = await POST(makeRequest({ messages: [{ role: "user", content: "Hello" }], expected_model: { model_pref: "chatgpt:gpt-example" } }, "stream=false"));
    expect(res.status).toBe(200);
    expect(getChatGptAccessToken).toHaveBeenCalledWith(1);
    expect(resolveApiKeyForUser).not.toHaveBeenCalled();
    expect(runAndPersistCoachTurn).toHaveBeenCalledWith(
      1, testState.thread, expect.anything(), [], null, "ios", "", "env",
      expect.objectContaining({ selection: { provider: "chatgpt", model: "gpt-example" } }),
    );
    expect(testState.afterCallbacks).toEqual([]);
  });

  it("requires reconnecting an expired ChatGPT grant before creating a thread", async () => {
    testState.provider = "chatgpt";
    vi.mocked(getChatGptAccessToken).mockRejectedValueOnce(new ChatGptAuthError("reauthorization_required"));
    const res = await POST(makeRequest({ messages: [{ role: "user", content: "Hello" }], expected_model: { model_pref: "chatgpt:gpt-example" } }));
    expect(res.status).toBe(422);
    expect(await res.json()).toMatchObject({ reason: "provider_reauthorization_required" });
    expect(createChatThread).not.toHaveBeenCalled();
    expect(runAndPersistCoachTurn).not.toHaveBeenCalled();
    expect(resolveApiKeyForUser).not.toHaveBeenCalled();
  });

  it("rejects a stale ChatGPT text turn after another client selected Anthropic", async () => {
    const response = await POST(makeRequest({ messages: [{ role: "user", content: "Hello" }], expected_model: { model_pref: "chatgpt:gpt-example" } }));
    expect(response.status).toBe(409);
    expect(await response.json()).toMatchObject({ reason: "model_changed", model_pref: "anthropic:claude-sonnet-4-6" });
    expect(resolveApiKeyForUser).not.toHaveBeenCalled();
    expect(createChatThread).not.toHaveBeenCalled();
    expect(runAndPersistCoachTurn).not.toHaveBeenCalled();
  });

  it("rejects a stale Anthropic photo turn after another client selected ChatGPT", async () => {
    testState.provider = "chatgpt";
    const form = new FormData();
    form.set("expected_model", JSON.stringify({ model_pref: "anthropic:claude-sonnet-4-6" }));
    form.append("images", new Blob([await makePng()], { type: "image/png" }), "fixture.png");
    const response = await POST(makeMultipartRequest(form));
    expect(response.status).toBe(409);
    expect(await response.json()).toMatchObject({ reason: "model_changed", model_pref: "chatgpt:gpt-example" });
    expect(getChatGptAccessToken).not.toHaveBeenCalled();
    expect(createChatThread).not.toHaveBeenCalled();
    expect(runAndPersistCoachTurn).not.toHaveBeenCalled();
  });

  it("does not run ChatGPT for a legacy client that cannot confirm the model", async () => {
    testState.provider = "chatgpt";
    const response = await POST(makeRequest({ messages: [{ role: "user", content: "Hello" }] }));
    expect(response.status).toBe(409);
    expect(getChatGptAccessToken).not.toHaveBeenCalled();
    expect(createChatThread).not.toHaveBeenCalled();
    expect(runAndPersistCoachTurn).not.toHaveBeenCalled();
  });

  it("does not create a thread or start a turn after disconnect during token preflight", async () => {
    testState.provider = "chatgpt";
    const aborter = new AbortController();
    let finish!: (token: string) => void;
    vi.mocked(getChatGptAccessToken).mockReturnValueOnce(new Promise((resolve) => { finish = resolve; }));
    const request = new Request(makeRequest({ messages: [{ role: "user", content: "Hello" }], expected_model: { model_pref: "chatgpt:gpt-example" } }), { signal: aborter.signal });
    const response = POST(request);
    await vi.waitFor(() => expect(getChatGptAccessToken).toHaveBeenCalledOnce());
    aborter.abort();
    finish("authorized-bearer");
    expect((await response).status).toBe(499);
    expect(createChatThread).not.toHaveBeenCalled();
    expect(runAndPersistCoachTurn).not.toHaveBeenCalled();
  });

  it("gates missing Cursor credentials before creating a thread or calling a paid fallback", async () => {
    testState.provider = "cursor";
    vi.mocked(cursorProviderEnabled).mockReturnValueOnce(false);
    const res = await POST(new Request("http://localhost/api/chat", { method: "POST", body: JSON.stringify({ messages: [{ role: "user", content: "Hello" }] }) }));
    expect(res.status).toBe(503);
    // Clients name the provider from this field instead of guessing.
    expect(await res.json()).toMatchObject({ reason: "missing_key", provider: "cursor" });
    expect(createChatThread).not.toHaveBeenCalled();
    expect(runAndPersistCoachTurn).not.toHaveBeenCalled();
  });
  it("relays stable tool ids, progress, and bounded results to the SSE stream", async () => {
    runAndPersistImpl = async (_uid, _t, _u, _c, _d, _s, _k, _ko, options) => {
      options.onToolUseStart?.({
        id: "sync-1",
        name: "trigger_whoop_sync",
        input: { force: false },
      });
      options.onToolProgress?.({
        id: "sync-1",
        tool: "trigger_whoop_sync",
        stage: "fetching_sleep",
      });
      options.onToolProgress?.({
        id: "sync-1",
        tool: "trigger_whoop_sync",
        stage: "upserting",
        message: "writing rows",
      });
      options.onToolUseEnd?.({
        id: "sync-1",
        name: "trigger_whoop_sync",
        duration_ms: 97,
        rows: 30,
        status: "ok",
        response: { success: true },
      });
      return { reply: "final reply", workLog: completedWorkLog };
    };

    const res = await POST(
      makeRequest({ messages: [{ role: "user", content: "hi" }], thread_id: 42 }),
    );

    expect(res.status).toBe(200);
    expect(res.headers.get("content-type")).toMatch(/text\/event-stream/);
    expect(res.headers.get("x-accel-buffering")).toBe("no");
    const text = await readEntireStream(res.body as ReadableStream<Uint8Array>);

    expect(text).toContain(
      'event: tool_use_start\ndata: {"id":"sync-1","name":"trigger_whoop_sync","input":{"force":false}}\n\n',
    );
    expect(text).toContain(
      'event: tool_progress\ndata: {"id":"sync-1","tool":"trigger_whoop_sync","stage":"fetching_sleep"}\n\n',
    );
    expect(text).toContain(
      'event: tool_progress\ndata: {"id":"sync-1","tool":"trigger_whoop_sync","stage":"upserting","message":"writing rows"}\n\n',
    );
    expect(text).toContain(
      'event: tool_use_end\ndata: {"id":"sync-1","name":"trigger_whoop_sync","duration_ms":97,"rows":30,"status":"ok","response":{"success":true}}\n\n',
    );
    expect(text).toContain(
      `event: done\ndata: ${JSON.stringify({ reply: "final reply", work_log: completedWorkLog })}\n\n`,
    );
  });

  it("carries the turn's context-window figure on done (issue #608)", async () => {
    testState.thread = { id: 42, title: "Existing" };
    runAndPersistImpl = async () => ({
      reply: "final reply",
      workLog: completedWorkLog,
      context: { tokens: 42_000, approximate: false },
    }) as Awaited<ReturnType<typeof runAndPersistImpl>>;

    const res = await POST(
      makeRequest({ messages: [{ role: "user", content: "hi" }], thread_id: 42 }),
    );
    const text = await readEntireStream(res.body as ReadableStream<Uint8Array>);
    expect(text).toContain(
      `event: done\ndata: ${JSON.stringify({
        reply: "final reply",
        work_log: completedWorkLog,
        context: { tokens: 42_000, approximate: false },
      })}\n\n`,
    );
  });

  it("makes done terminal and refines an immediate deterministic title after the response", async () => {
    testState.thread = { id: 42, title: null };
    runAndPersistImpl = async () => ({
      reply: "final reply",
      workLog: completedWorkLog,
    });

    const res = await POST(
      makeRequest({
        messages: [{ role: "user", content: "  Compare   my recovery\nthis month  " }],
        thread_id: 42,
      }),
    );
    const text = await readEntireStream(res.body as ReadableStream<Uint8Array>);

    expect(setChatThreadTitle).toHaveBeenCalledWith(
      42,
      "Compare my recovery this month",
    );
    expect(text).toBe(
      `: ready\n\nevent: done\ndata: ${JSON.stringify({ reply: "final reply", work_log: completedWorkLog })}\n\n`,
    );
    expect(titleChatThread).not.toHaveBeenCalled();
    expect(testState.afterCallbacks).toHaveLength(1);

    await testState.afterCallbacks[0]();
    expect(titleChatThread).toHaveBeenCalledWith(
      1,
      42,
      "  Compare   my recovery\nthis month  ",
      "test-key",
    );
  });

  it("still persists a deterministic title when no Anthropic key is available", async () => {
    testState.thread = { id: 42, title: null };
    testState.provider = "cursor";
    const { resolveApiKeyForUser, MissingApiKeyError } = await import(
      "@/lib/coach/api-key"
    );
    vi.mocked(resolveApiKeyForUser).mockImplementationOnce(() => {
      throw new MissingApiKeyError();
    });

    const res = await POST(
      makeRequest({
        messages: [{ role: "user", content: "How did I sleep?" }],
        thread_id: 42,
      }),
    );
    await readEntireStream(res.body as ReadableStream<Uint8Array>);

    expect(res.status).toBe(200);
    expect(setChatThreadTitle).toHaveBeenCalledWith(42, "How did I sleep?");
    expect(testState.afterCallbacks).toHaveLength(0);
  });

  it("titles a new thread before the SSE error event when the turn fails", async () => {
    testState.thread = { id: 42, title: null };
    let titledBeforeFailure = false;
    runAndPersistImpl = async () => {
      titledBeforeFailure = vi.mocked(setChatThreadTitle).mock.calls.length > 0;
      throw new Error("boom");
    };

    const res = await POST(
      makeRequest({ messages: [{ role: "user", content: "How did I sleep?" }], thread_id: 42 }),
    );
    const text = await readEntireStream(res.body as ReadableStream<Uint8Array>);

    expect(titledBeforeFailure).toBe(false);
    expect(setChatThreadTitle).toHaveBeenCalledWith(42, "How did I sleep?");
    expect(text).toContain("event: error");
    expect(text).toContain('"provider":"anthropic"');
    // Failed turns never get the LLM-refined title.
    expect(titleChatThread).not.toHaveBeenCalled();
    for (const callback of testState.afterCallbacks) await callback();
    expect(titleChatThread).not.toHaveBeenCalled();
  });

  it("carries the classified status on an SSE error so a catalog outage reads as transient", async () => {
    runAndPersistImpl = async () => {
      throw new AnthropicModelCatalogError("unavailable");
    };

    const res = await POST(
      makeRequest({ messages: [{ role: "user", content: "How did I sleep?" }], thread_id: 42 }),
    );
    const text = await readEntireStream(res.body as ReadableStream<Uint8Array>);

    expect(text).toContain("event: error");
    expect(text).toContain('"reason":"model_unavailable"');
    expect(text).toContain('"status":503');
  });

  it("titles a new thread when the non-stream turn fails", async () => {
    testState.thread = { id: 42, title: null };
    runAndPersistImpl = async () => {
      throw new Error("boom");
    };

    const res = await POST(
      makeRequest({ messages: [{ role: "user", content: "How did I sleep?" }], thread_id: 42 }, "stream=false"),
    );

    expect(res.status).toBe(500);
    expect(await res.json()).toMatchObject({ kind: "server_error", provider: "anthropic" });
    expect(setChatThreadTitle).toHaveBeenCalledWith(42, "How did I sleep?");
  });

  it("keeps a successful turn terminal when deterministic title persistence fails", async () => {
    testState.thread = { id: 42, title: null };
    vi.mocked(setChatThreadTitle).mockImplementationOnce(() => {
      throw new Error("database unavailable");
    });
    runAndPersistImpl = async () => ({
      reply: "final reply",
      workLog: completedWorkLog,
    });

    const res = await POST(
      makeRequest({
        messages: [{ role: "user", content: "How did I recover?" }],
        thread_id: 42,
      }),
    );
    const text = await readEntireStream(res.body as ReadableStream<Uint8Array>);

    expect(res.status).toBe(200);
    expect(text).toContain(
      `event: done\ndata: ${JSON.stringify({ reply: "final reply", work_log: completedWorkLog })}\n\n`,
    );
    expect(text).not.toContain("event: error");
  });

  it("immediately acknowledges a fast turn without an idle heartbeat", async () => {
    // The initial comment flushes headers immediately; a turn completing under
    // the idle window must not receive the separate watchdog heartbeat.
    runAndPersistImpl = async () => {
      await new Promise((r) => setTimeout(r, 50));
      return { reply: "ok", workLog: completedWorkLog };
    };

    const res = await POST(
      makeRequest({ messages: [{ role: "user", content: "hi" }], thread_id: 42 }),
    );
    const text = await readEntireStream(res.body as ReadableStream<Uint8Array>);

    expect(text.startsWith(": ready\n\n")).toBe(true);
    expect(text).not.toContain(": hb");
  });

  it("emits a heartbeat after the wire goes idle (silence watchdog)", async () => {
    // Provider-agnostic keep-alive: when the turn produces no bytes for the idle
    // window (e.g. Cursor Composer warming its subprocess, or model thinking),
    // the route emits a bare ": hb" comment so Cloudflare / the iOS request
    // timeout can't drop the connection before `done`.
    vi.useFakeTimers();
    try {
      let release!: () => void;
      const gate = new Promise<void>((r) => {
        release = r;
      });
      runAndPersistImpl = async () => {
        await gate;
        return { reply: "ok", workLog: completedWorkLog };
      };

      const res = await POST(
        makeRequest({ messages: [{ role: "user", content: "hi" }], thread_id: 42 }),
      );
      const reader = (res.body as ReadableStream<Uint8Array>).getReader();

      const ready = await reader.read();
      expect(new TextDecoder().decode(ready.value)).toContain(": ready");

      // No real event follows; advance past the idle threshold → watchdog fires.
      await vi.advanceTimersByTimeAsync(9000);

      const { value } = await reader.read();
      expect(new TextDecoder().decode(value)).toContain(": hb");

      release();
      await reader.cancel();
    } finally {
      vi.useRealTimers();
    }
  });

  it("returns JSON on the ?stream=false path with no SSE bytes (iOS regression guard)", async () => {
    runAndPersistImpl = async () => ({
      reply: "json reply",
      workLog: completedWorkLog,
    });

    const res = await POST(
      makeRequest(
        { messages: [{ role: "user", content: "hi" }], thread_id: 42 },
        "stream=false",
      ),
    );

    expect(res.status).toBe(200);
    expect(res.headers.get("content-type")).toMatch(/application\/json/);
    const body = (await res.json()) as {
      thread_id: number;
      reply: string;
      work_log: typeof completedWorkLog;
    };
    expect(body.reply).toBe("json reply");
    expect(body.thread_id).toBe(42);
    expect(body.work_log).toEqual(completedWorkLog);
  });
});

describe("POST /api/chat — multipart images", () => {
  it("keeps JSON text-only requests compatible while passing a provider-neutral turn", async () => {
    let received: unknown;
    runAndPersistImpl = async (_uid, _thread, turn) => {
      received = turn;
      return { reply: "ok", workLog: completedWorkLog };
    };
    const res = await POST(
      makeRequest(
        { messages: [{ role: "user", content: "plain text" }], thread_id: 42 },
        "stream=false",
      ),
    );

    expect(res.status).toBe(200);
    expect(received).toEqual({
      displayText: "plain text",
      modelText: "plain text",
      images: [],
    });
  });

  it("accepts multipart text-only, image-only, and captioned image turns", async () => {
    const turns: Array<{
      displayText: string;
      modelText: string;
      images: Array<{ mimeType: string }>;
    }> = [];
    runAndPersistImpl = async (_uid, _thread, turn) => {
      turns.push(turn as (typeof turns)[number]);
      return { reply: "ok", workLog: completedWorkLog };
    };

    const textOnly = new FormData();
    textOnly.set("message", "multipart text");
    textOnly.set("thread_id", "42");
    expect((await POST(makeMultipartRequest(textOnly))).status).toBe(200);

    const bytes = await makePng();
    const imageOnly = new FormData();
    imageOnly.set("thread_id", "42");
    imageOnly.append("images", new Blob([bytes], { type: "image/png" }), "secret.png");
    expect((await POST(makeMultipartRequest(imageOnly))).status).toBe(200);

    const captioned = new FormData();
    captioned.set("thread_id", "42");
    captioned.set("message", "What is shown?");
    captioned.append("images", new Blob([bytes], { type: "image/png" }), "secret.png");
    expect((await POST(makeMultipartRequest(captioned))).status).toBe(200);

    expect(turns[0]).toMatchObject({ displayText: "multipart text", images: [] });
    expect(turns[1].displayText).toBe("");
    expect(turns[1].modelText).toContain("Analyze the attached image");
    expect(turns[1].images[0].mimeType).toBe("image/jpeg");
    expect(turns[2]).toMatchObject({
      displayText: "What is shown?",
      modelText: "What is shown?",
    });
  });

  it("returns structured count, format, and request-size errors before streaming", async () => {
    const bytes = await makePng();
    const four = new FormData();
    four.set("thread_id", "42");
    for (let index = 0; index < 4; index += 1) {
      four.append("images", new Blob([bytes], { type: "image/png" }), `${index}.png`);
    }
    const tooMany = await POST(makeMultipartRequest(four));
    expect(tooMany.status).toBe(413);
    expect(await tooMany.json()).toMatchObject({ code: "too_many_images" });

    const svg = new FormData();
    svg.set("thread_id", "42");
    svg.append("images", new Blob(["<svg/>"], { type: "image/svg+xml" }), "image.svg");
    const unsupported = await POST(makeMultipartRequest(svg));
    expect(unsupported.status).toBe(415);
    expect(await unsupported.json()).toMatchObject({ code: "unsupported_image" });

    const oversized = new FormData();
    oversized.set("message", "never parsed");
    const requestTooLarge = await POST(
      makeMultipartRequest(oversized, "stream=false", {
        "content-length": String(31 * 1024 * 1024),
      }),
    );
    expect(requestTooLarge.status).toBe(413);
    expect(await requestTooLarge.json()).toMatchObject({
      code: "request_too_large",
    });
  });

  it("fails image storage closed without breaking multipart text-only chat", async () => {
    delete process.env.VAULT_KEY;
    const bytes = await makePng();
    const image = new FormData();
    image.set("thread_id", "42");
    image.append("images", new Blob([bytes], { type: "image/png" }), "image.png");
    const unavailable = await POST(makeMultipartRequest(image));
    expect(unavailable.status).toBe(503);
    expect(await unavailable.json()).toMatchObject({
      code: "attachment_storage_unavailable",
    });

    const text = new FormData();
    text.set("thread_id", "42");
    text.set("message", "text still works");
    expect((await POST(makeMultipartRequest(text))).status).toBe(200);
  });
});

describe("POST /api/chat — expected_model", () => {
  const saved = {
    model_pref: "cursor:composer-2.5",
    coach_effort: "high",
    cursor_model_params: { "composer-2.5": [{ id: "thinking", value: "true" }] },
  };
  const textRequest = (expected?: unknown) =>
    makeRequest(
      {
        messages: [{ role: "user", content: "How was my week?" }],
        ...(expected === undefined ? {} : { expected_model: expected }),
      },
      "stream=false",
    );

  beforeEach(() => {
    vi.mocked(getUserSettings).mockReturnValue(saved as never);
    testState.provider = "cursor";
  });

  it("runs the turn when the saved model is the one the client showed", async () => {
    const res = await POST(
      textRequest({
        model_pref: "cursor:composer-2.5",
        coach_effort: "low",
        cursor_params: [{ id: "thinking", value: "true" }],
      }),
    );
    expect(res.status).toBe(200);
    expect(runAndPersistCoachTurn).toHaveBeenCalledTimes(1);
  });

  it("refuses with 409 model_changed, and runs and saves nothing, when the saved model differs", async () => {
    const res = await POST(
      textRequest({ model_pref: "anthropic:claude-sonnet-5-5", coach_effort: "high" }),
    );
    expect(res.status).toBe(409);
    expect(await res.json()).toMatchObject({ code: "model_changed" });
    expect(createChatThread).not.toHaveBeenCalled();
    expect(runAndPersistCoachTurn).not.toHaveBeenCalled();
  });

  it("refuses when only the chosen model's parameters differ", async () => {
    const res = await POST(
      textRequest({ model_pref: "cursor:composer-2.5", cursor_params: [{ id: "thinking", value: "false" }] }),
    );
    expect(res.status).toBe(409);
    expect(runAndPersistCoachTurn).not.toHaveBeenCalled();
  });

  it("keeps requests without the field unchanged (older iOS builds, the web app)", async () => {
    const res = await POST(textRequest());
    expect(res.status).toBe(200);
    expect(runAndPersistCoachTurn).toHaveBeenCalledTimes(1);
  });

  it("rejects a malformed field", async () => {
    const res = await POST(textRequest({ coach_effort: "high" }));
    expect(res.status).toBe(400);
    expect(runAndPersistCoachTurn).not.toHaveBeenCalled();
  });

  it("checks multipart requests too", async () => {
    const form = new FormData();
    form.set("message", "What about this?");
    form.set("expected_model", JSON.stringify({ model_pref: "anthropic:claude-sonnet-5-5", coach_effort: "high" }));
    const res = await POST(makeMultipartRequest(form));
    expect(res.status).toBe(409);
    expect(await res.json()).toMatchObject({ code: "model_changed" });
    expect(runAndPersistCoachTurn).not.toHaveBeenCalled();
  });
});
