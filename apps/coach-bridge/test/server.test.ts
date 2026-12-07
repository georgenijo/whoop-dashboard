import assert from "node:assert/strict";
import { after, before, describe, it } from "node:test";
import {
  PAIRING_KEY,
  TOKEN,
  authHeaders,
  chat,
  startHarness,
  successTurn,
  toolTurn,
  type Harness,
} from "./helpers.ts";

let h: Harness;
before(async () => {
  h = await startHarness();
});
after(async () => {
  await h.close();
});

describe("auth: 403 vs 401", () => {
  it("serves /health without any auth and reveals nothing else", async () => {
    const res = await fetch(`${h.base}/health`);
    assert.equal(res.status, 200);
    assert.deepEqual(await res.json(), { ok: true });
  });

  for (const [method, path] of [
    ["GET", "/status"],
    ["GET", "/api/threads"],
    ["GET", "/api/threads/1"],
    ["DELETE", "/api/threads/1"],
    ["POST", "/api/chat"],
    ["GET", "/nope"],
  ] as const) {
    it(`${method} ${path} without the bridge key is 403, never 401`, async () => {
      const res = await fetch(`${h.base}${path}`, { method, headers: { Authorization: `Bearer ${TOKEN}` } });
      assert.equal(res.status, 403);
      const res2 = await fetch(`${h.base}${path}`, {
        method,
        headers: { Authorization: `Bearer ${TOKEN}`, "X-Bridge-Key": "wrong-key" },
      });
      assert.equal(res2.status, 403);
    });
  }

  it("a wrong key never reaches the lab server", async () => {
    const before = h.validatorCalls.length;
    await fetch(`${h.base}/api/threads`, { headers: { "X-Bridge-Key": "wrong", Authorization: `Bearer ${TOKEN}` } });
    assert.equal(h.validatorCalls.length, before);
  });

  it("/api without a bearer token is 401", async () => {
    const res = await fetch(`${h.base}/api/threads`, { headers: { "X-Bridge-Key": PAIRING_KEY } });
    assert.equal(res.status, 401);
  });

  it("401 only when the lab server rejects the token", async () => {
    h.setVerdict("unauthorized");
    const res = await fetch(`${h.base}/api/threads`, { headers: authHeaders() });
    assert.equal(res.status, 401);
    h.setVerdict("ok");
    const ok = await fetch(`${h.base}/api/threads`, { headers: authHeaders() });
    assert.equal(ok.status, 200);
  });

  it("an unreachable lab server is 502, not 401", async () => {
    h.setVerdict("unreachable");
    const res = await fetch(`${h.base}/api/threads`, { headers: authHeaders() });
    assert.equal(res.status, 502);
    h.setVerdict("ok");
  });

  it("forwards the caller's token to the validator", async () => {
    h.validatorCalls.length = 0;
    await fetch(`${h.base}/api/threads`, { headers: authHeaders() });
    assert.deepEqual(h.validatorCalls, [TOKEN]);
  });
});

describe("/status", () => {
  it("reports claude login state from the injected status function", async () => {
    const res = await fetch(`${h.base}/status`, { headers: { "X-Bridge-Key": PAIRING_KEY } });
    assert.equal(res.status, 200);
    assert.deepEqual(await res.json(), {
      ok: true,
      bridgeVersion: "0.1.0",
      claude: { loggedIn: true, authMethod: "claude.ai", subscriptionType: "max" },
    });
  });

  it("reports logged out", async () => {
    h.setStatus({ loggedIn: false, authMethod: null, subscriptionType: null });
    const res = await fetch(`${h.base}/status`, { headers: { "X-Bridge-Key": PAIRING_KEY } });
    const body = (await res.json()) as { claude: Record<string, unknown> };
    assert.deepEqual(body.claude, { loggedIn: false, authMethod: null, subscriptionType: null });
    h.setStatus({ loggedIn: true, authMethod: "claude.ai", subscriptionType: "max" });
  });
});

describe("chat + threads", () => {
  it("streams SSE events, sets x-thread-id, and creates a thread", async () => {
    h.setScript(toolTurn("sess-A"));
    const { response, events } = await chat(h, "How was my recovery today?");
    assert.equal(response.status, 200);
    assert.match(response.headers.get("content-type") ?? "", /^text\/event-stream/);
    const threadId = Number(response.headers.get("x-thread-id"));
    assert.ok(Number.isInteger(threadId) && threadId > 0);

    assert.deepEqual(
      events.map((e) => e.event),
      ["text_delta", "tool_use_start", "tool_use_end", "text_delta", "done"],
    );
    const start = events.find((e) => e.event === "tool_use_start")!;
    assert.deepEqual(start.data, { id: "toolu_1", name: "query_recovery" });
    const end = events.find((e) => e.event === "tool_use_end")!;
    assert.equal(end.data.id, "toolu_1");
    assert.equal(end.data.name, "query_recovery");
    assert.equal(end.data.status, "ok");
    assert.equal(end.data.rows, 2);
    assert.equal(typeof end.data.duration_ms, "number");
    const done = events.find((e) => e.event === "done")!;
    assert.equal(done.data.reply, "Recovery 71%.");
    assert.deepEqual(done.data.presentation_blocks, []);
  });

  it("continues a thread with the stored session id and lists / reads it", async () => {
    h.calls.length = 0;
    h.setScript(successTurn("sess-B", "First answer."));
    const first = await chat(h, "Hello coach, how am I doing this week?");
    const threadId = Number(first.response.headers.get("x-thread-id"));
    assert.equal(h.calls[0].options?.resume, undefined);

    h.setScript((options) => successTurn(options?.resume ?? "missing", "Second answer."));
    const second = await chat(h, "And last week?", threadId);
    assert.equal(Number(second.response.headers.get("x-thread-id")), threadId);
    assert.equal(h.calls[1].options?.resume, "sess-B");
    assert.equal(h.calls[1].prompt, "And last week?");

    const list = (await (await fetch(`${h.base}/api/threads`, { headers: authHeaders() })).json()) as Array<Record<string, unknown>>;
    const row = list.find((t) => t.id === threadId)!;
    assert.equal(row.title, "Hello coach, how am I doing this week?");
    assert.equal(row.message_count, 4);
    assert.equal(row.last_preview, "Second answer.");
    assert.equal(typeof row.updated_at, "string");

    const detailRes = await fetch(`${h.base}/api/threads/${threadId}`, { headers: authHeaders() });
    assert.equal(detailRes.status, 200);
    const detail = (await detailRes.json()) as {
      thread: Record<string, unknown>;
      messages: Array<Record<string, unknown>>;
      context: unknown;
    };
    assert.equal(detail.thread.id, threadId);
    assert.deepEqual(
      detail.messages.map((m) => [m.id, m.role, m.content]),
      [
        [1, "user", "Hello coach, how am I doing this week?"],
        [2, "assistant", "First answer."],
        [3, "user", "And last week?"],
        [4, "assistant", "Second answer."],
      ],
    );
    assert.equal(detail.context, null);
  });

  it("orders the thread list by most recent update", async () => {
    h.setScript(successTurn("sess-C", "ok"));
    const a = await chat(h, "older thread");
    await new Promise((r) => setTimeout(r, 5));
    const b = await chat(h, "newer thread");
    const list = (await (await fetch(`${h.base}/api/threads`, { headers: authHeaders() })).json()) as Array<{ id: number }>;
    const ids = list.map((t) => t.id);
    assert.ok(ids.indexOf(Number(b.response.headers.get("x-thread-id"))) < ids.indexOf(Number(a.response.headers.get("x-thread-id"))));
  });

  it("deletes a thread (204) then 404s", async () => {
    h.setScript(successTurn("sess-D", "bye"));
    const { response } = await chat(h, "to be deleted");
    const id = Number(response.headers.get("x-thread-id"));
    const del = await fetch(`${h.base}/api/threads/${id}`, { method: "DELETE", headers: authHeaders() });
    assert.equal(del.status, 204);
    assert.equal((await fetch(`${h.base}/api/threads/${id}`, { headers: authHeaders() })).status, 404);
    assert.equal((await fetch(`${h.base}/api/threads/${id}`, { method: "DELETE", headers: authHeaders() })).status, 404);
  });

  it("POST /api/threads creates an empty thread", async () => {
    const res = await fetch(`${h.base}/api/threads`, { method: "POST", headers: authHeaders() });
    const body = (await res.json()) as { id: number };
    assert.equal(res.status, 200);
    assert.ok(body.id > 0);
  });

  it("validates chat requests like the production route", async () => {
    const post = (body: string, headers: Record<string, string> = {}) =>
      fetch(`${h.base}/api/chat?stream=true`, {
        method: "POST",
        headers: authHeaders({ "Content-Type": "application/json", ...headers }),
        body,
      });
    assert.equal((await post("not json")).status, 400);
    assert.equal((await post(JSON.stringify({ messages: [] }))).status, 400);
    assert.equal((await post(JSON.stringify({ messages: [{ role: "assistant", content: "x" }] }))).status, 400);
    assert.equal((await post(JSON.stringify({ messages: [{ role: "user", content: "   " }] }))).status, 400);
    assert.equal((await post(JSON.stringify({ messages: [{ role: "user", content: "x" }], thread_id: "abc" }))).status, 400);
    assert.equal((await post(JSON.stringify({ messages: [{ role: "user", content: "x" }], thread_id: 9999 }))).status, 404);
  });

  it("answers multipart (image) requests with an unsupported SSE error", async () => {
    const form = new FormData();
    form.set("message", "what is this");
    form.set("days", "9999");
    form.set("file", new Blob([new Uint8Array([1, 2, 3])], { type: "image/jpeg" }), "image-1.jpg");
    const before = h.calls.length;
    const res = await fetch(`${h.base}/api/chat?stream=true`, { method: "POST", headers: authHeaders(), body: form });
    assert.equal(res.status, 200);
    const text = await res.text();
    assert.match(text, /^event: error\ndata: /);
    const data = JSON.parse(text.split("data: ")[1].trim()) as Record<string, string>;
    assert.equal(data.kind, "unsupported");
    assert.ok(data.message.length > 10);
    assert.equal(h.calls.length, before, "multipart must not start a Claude turn");
  });

  it("maps Claude failures to SSE error events", async () => {
    const cases: Array<[unknown[], string]> = [
      [
        [{ type: "assistant", parent_tool_use_id: null, error: "authentication_failed", message: { content: [{ type: "text", text: "Not logged in · Please run /login" }] } }, { type: "result", subtype: "success", is_error: true, result: "Not logged in · Please run /login" }],
        "claude_not_signed_in",
      ],
      [[{ type: "result", subtype: "error_during_execution", is_error: true, result: "Claude AI usage limit reached|1760000000" }], "rate_limited"],
      [[{ type: "result", subtype: "error_during_execution", is_error: true, result: "something odd" }], "bridge_error"],
    ];
    for (const [script, kind] of cases) {
      h.setScript(script);
      const { events } = await chat(h, "hi");
      const error = events.find((e) => e.event === "error");
      assert.ok(error, `expected an error event for ${kind}`);
      assert.equal(error.data.kind, kind);
      assert.equal(typeof error.data.message, "string");
      assert.ok(!events.some((e) => e.event === "done"));
    }
    h.setScript((): unknown[] => {
      throw new Error("spawn claude ENOENT");
    });
    const { events } = await chat(h, "hi");
    assert.equal(events.find((e) => e.event === "error")?.data.kind, "bridge_error");
  });

  it("the not-signed-in message names the login command", async () => {
    h.setScript([{ type: "result", subtype: "success", is_error: true, result: "Not logged in · Please run /login" }]);
    const { events } = await chat(h, "hi");
    const message = String(events.find((e) => e.event === "error")?.data.message);
    assert.match(message, /claude auth login/);
    assert.match(message, /CLAUDE_CONFIG_DIR=~\/\.coach-bridge\/claude/);
  });

  it("never echoes the token or key in any response", async () => {
    h.setScript(toolTurn("sess-E"));
    const { events } = await chat(h, "secret question?");
    const blob = JSON.stringify(events);
    assert.ok(!blob.includes(TOKEN) && !blob.includes(PAIRING_KEY) && !blob.includes("sk-should-not-leak"));
  });
});
