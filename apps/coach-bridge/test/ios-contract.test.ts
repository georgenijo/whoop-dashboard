import assert from "node:assert/strict";
import { after, before, describe, it } from "node:test";
import { authHeaders, chat, startHarness, toolTurn, type Harness } from "./helpers.ts";
import { requiredSwiftKeys, swiftSourceAvailable, swiftStructFields } from "./swift-contract.ts";

// Asserts the JSON the bridge emits carries every key the iOS Decodable structs
// (apps/ios/Sources/ChatModels.swift) require. Skipped if the Swift sources are
// not present (e.g. the bridge is copied out of the monorepo).
const skip = swiftSourceAvailable() ? false : "apps/ios sources not found";

function assertHasKeys(structName: string, value: Record<string, unknown>): void {
  for (const key of requiredSwiftKeys(structName)) {
    assert.ok(key in value, `${structName}: bridge JSON is missing required key "${key}" (has: ${Object.keys(value).join(", ")})`);
  }
}

// iOS decodes timestamps with APIDateDecoding: ISO-8601 (with or without
// fractional seconds) or "yyyy-MM-dd HH:mm:ss".
function assertIosDate(value: unknown): void {
  assert.equal(typeof value, "string");
  assert.match(String(value), /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d+)?Z$|^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}$/);
}

describe("iOS decoder contract", { skip }, () => {
  let h: Harness;
  before(async () => {
    h = await startHarness();
    h.setScript(toolTurn("sess-ios"));
  });
  after(async () => {
    await h.close();
  });

  it("parses the Swift structs (sanity check of the contract reader)", () => {
    const keys = swiftStructFields("ChatThread").map((f) => f.key);
    assert.deepEqual(keys, ["id", "title", "updated_at", "message_count", "last_preview"]);
    assert.deepEqual(requiredSwiftKeys("SSEDone"), ["reply", "presentation_blocks"]);
    assert.ok(requiredSwiftKeys("SSEToolUseEnd").includes("duration_ms"));
  });

  it("SSE payloads satisfy SSETextDelta / SSEToolUseStart / SSEToolUseEnd / SSEDone", async () => {
    const { events } = await chat(h, "contract check");
    const byName = (name: string) => events.filter((e) => e.event === name);
    assert.ok(byName("text_delta").length > 0);
    for (const e of byName("text_delta")) assertHasKeys("SSETextDelta", e.data);
    for (const e of byName("tool_use_start")) assertHasKeys("SSEToolUseStart", e.data);
    for (const e of byName("tool_use_end")) assertHasKeys("SSEToolUseEnd", e.data);
    const done = byName("done");
    assert.equal(done.length, 1);
    assertHasKeys("SSEDone", done[0].data);
    assertHasKeys("CoachWorkLog", done[0].data.work_log as Record<string, unknown>);
    const log = done[0].data.work_log as { tools: Array<Record<string, unknown>>; status: string; version: number };
    assert.equal(log.version, 1);
    assert.ok(["running", "complete", "error", "aborted"].includes(log.status));
    assert.ok(log.tools.length > 0);
    for (const tool of log.tools) {
      assertHasKeys("CoachToolActivity", tool);
      assert.equal(typeof tool.id, "string");
      assert.ok(["running", "complete"].includes(String(tool.state)));
    }
  });

  it("SSE error payloads satisfy SSEError", async () => {
    h.setScript([{ type: "result", subtype: "error_during_execution", is_error: true, result: "boom" }]);
    const { events } = await chat(h, "contract error");
    const error = events.find((e) => e.event === "error")!;
    assertHasKeys("SSEError", error.data);
    h.setScript(toolTurn("sess-ios"));
  });

  it("GET /api/threads satisfies ChatThread (and iOS dates)", async () => {
    await chat(h, "list me");
    const list = (await (await fetch(`${h.base}/api/threads`, { headers: authHeaders() })).json()) as Array<Record<string, unknown>>;
    assert.ok(list.length > 0);
    for (const thread of list) {
      assertHasKeys("ChatThread", thread);
      assertIosDate(thread.updated_at);
      assert.equal(typeof thread.id, "number");
      assert.equal(typeof thread.message_count, "number");
    }
  });

  it("GET /api/threads/:id satisfies ChatThreadDetail, ChatMessage and ThreadInfo", async () => {
    const { response } = await chat(h, "detail me");
    const id = Number(response.headers.get("x-thread-id"));
    const detail = (await (await fetch(`${h.base}/api/threads/${id}`, { headers: authHeaders() })).json()) as {
      thread: Record<string, unknown>;
      messages: Array<Record<string, unknown>>;
    };
    assertHasKeys("ChatThreadDetail", detail as unknown as Record<string, unknown>);
    assert.ok("id" in detail.thread && "title" in detail.thread);
    assert.equal(detail.messages.length, 2);
    for (const message of detail.messages) {
      assertHasKeys("ChatMessage", message);
      assertIosDate(message.created_at);
      assert.ok(["user", "assistant"].includes(String(message.role)));
      assert.ok(Array.isArray(message.attachments));
      assert.ok(Array.isArray(message.presentation_blocks));
    }
    const assistant = detail.messages[1];
    assertHasKeys("CoachWorkLog", assistant.work_log as Record<string, unknown>);
  });
});
