import { beforeEach, describe, expect, it, vi } from "vitest";

vi.mock("server-only", () => ({}));

import type { ToolDetail } from "./tools";
import { CoachWorkLogCollector } from "./work-log";

function detail(
  id: string,
  overrides: Partial<ToolDetail> = {},
): ToolDetail {
  return {
    id,
    name: "query_recovery",
    input: {},
    duration_ms: 10,
    rows: 1,
    status: "ok",
    response: [{ recovery_score: 70 }],
    ...overrides,
  };
}

describe("CoachWorkLogCollector", () => {
  beforeEach(() => {
    vi.clearAllMocks();
  });

  it("creates a completed empty receipt for a direct no-tool turn", () => {
    const collector = new CoachWorkLogCollector();
    const handlers = collector.wrap({});
    handlers.onTextDelta?.("Direct final answer");

    expect(collector.complete(45, [])).toEqual({
      version: 1,
      status: "complete",
      duration_ms: 45,
      notes: [],
      tools: [],
    });
  });

  it("captures visible pre-tool text as a note but excludes final answer text", () => {
    const collector = new CoachWorkLogCollector();
    const handlers = collector.wrap({});
    handlers.onTextDelta?.("I’ll check your latest data.");
    handlers.onToolUseStart?.({
      id: "one",
      name: "query_recovery",
      input: {},
    });
    handlers.onTextDelta?.("Your final answer.");

    const log = collector.complete(100, [detail("one")]);

    expect(log.notes).toEqual(["I’ll check your latest data."]);
    expect(log.notes).not.toContain("Your final answer.");
  });

  it("preserves sequential and parallel tool start order by stable id", () => {
    const collector = new CoachWorkLogCollector();
    const handlers = collector.wrap({});
    handlers.onToolUseStart?.({
      id: "first",
      name: "query_recovery",
      input: {},
    });
    handlers.onToolUseStart?.({
      id: "second",
      name: "query_sleep",
      input: {},
    });
    handlers.onToolUseStart?.({
      id: "third",
      name: "query_strain",
      input: {},
    });
    handlers.onToolProgress?.({
      id: "second",
      tool: "query_sleep",
      stage: "reading_rows",
      message: "Reading sleep rows",
    });
    const log = collector.complete(100, [
      detail("third", { name: "query_strain" }),
      detail("first"),
      detail("second", { name: "query_sleep" }),
    ]);

    expect(log.tools.map((tool) => tool.id)).toEqual([
      "first",
      "second",
      "third",
    ]);
    expect(log.tools[1]).toMatchObject({
      stage: "reading_rows",
      stage_message: "Reading sleep rows",
    });
  });

  it("preserves failed tool status and bounded response data", () => {
    const collector = new CoachWorkLogCollector();
    const oversized = Array.from({ length: 300 }, (_, index) => ({
      index,
      padding: "x".repeat(80),
    }));
    const log = collector.complete(100, [
      detail("failed", {
        status: "error",
        rows: null,
        error: "database unavailable",
        response: oversized,
      }),
    ]);

    expect(log.tools[0]).toMatchObject({
      id: "failed",
      status: "error",
      error: "database unavailable",
      response: {
        _truncated: true,
        total_count: 300,
      },
    });
    expect(
      (log.tools[0].response as { preview: unknown[] }).preview,
    ).toHaveLength(5);
  });

  it("redacts secret-like keys in persisted inputs and results", () => {
    const collector = new CoachWorkLogCollector();
    const log = collector.complete(100, [
      detail("secret", {
        input: {
          api_key: "input-secret",
          nested: { authorization: "Bearer secret", safe: "visible" },
        },
        response: { token: "result-secret", value: 42 },
      }),
    ]);

    expect(log.tools[0].input).toEqual({
      api_key: "[REDACTED]",
      nested: { authorization: "[REDACTED]", safe: "visible" },
    });
    expect(log.tools[0].response).toEqual({
      token: "[REDACTED]",
      value: 42,
    });
  });
});

describe("work log digest", () => {
  it("accepts tool activity with and without a digest", async () => {
    const { isCoachWorkLog } = await import("./work-log-types");
    const tool = {
      id: "a",
      name: "query_strain",
      input: {},
      state: "complete",
      status: "ok",
      duration_ms: 1,
      rows: 1,
    };
    const log = (t: unknown) => ({ version: 1, status: "complete", duration_ms: 1, notes: [], tools: [t] });
    expect(isCoachWorkLog(log(tool))).toBe(true);
    expect(isCoachWorkLog(log({ ...tool, digest: { summary: "x" } }))).toBe(true);
    expect(isCoachWorkLog(log({ ...tool, digest: "nope" }))).toBe(false);
  });
});

describe("collector digest", () => {
  it("persists a digest computed from the full response", () => {
    const collector = new CoachWorkLogCollector();
    const log = collector.complete(5, [
      detail("d1", {
        name: "query_strain",
        input: { start_date: "2026-12-01", end_date: "2026-12-02" },
        response: [{ date: "2026-12-01", strain: 12 }],
      }),
    ]);
    expect(log.tools[0].digest?.summary).toBe("Strain was 12 on Dec 1.");
  });
});

describe("collector order", () => {
  it("records how many notes had been said when each tool started", () => {
    const collector = new CoachWorkLogCollector();
    const handlers = collector.wrap({});
    handlers.onTextDelta?.("First I’ll check recovery.");
    handlers.onToolUseStart?.({ id: "a", name: "query_recovery", input: {} });
    // Two tools in a row with nothing said between them.
    handlers.onToolUseStart?.({ id: "b", name: "query_sleep", input: {} });
    handlers.onTextDelta?.("Now strain.");
    handlers.onToolUseStart?.({ id: "c", name: "query_strain", input: {} });
    handlers.onTextDelta?.("Final answer.");

    const log = collector.complete(10, [
      detail("a"),
      detail("b", { name: "query_sleep" }),
      detail("c", { name: "query_strain" }),
    ]);

    expect(log.notes).toEqual(["First I’ll check recovery.", "Now strain."]);
    expect(log.tools.map((tool) => tool.notes_before)).toEqual([1, 1, 2]);
  });

  it("starts at zero when a tool runs before anything is said", () => {
    const collector = new CoachWorkLogCollector();
    collector.wrap({}).onToolUseStart?.({ id: "a", name: "query_recovery", input: {} });
    expect(collector.complete(1, [detail("a")]).tools[0].notes_before).toBe(0);
  });

  it("accepts logs without notes_before and rejects a bad one", async () => {
    const { isCoachWorkLog } = await import("./work-log-types");
    const tool = {
      id: "a", name: "query_sleep", input: {}, state: "complete",
      status: "ok", duration_ms: 1, rows: 1,
    };
    const log = (t: unknown) => ({
      version: 1, status: "complete", duration_ms: 1, notes: [], tools: [t],
    });
    expect(isCoachWorkLog(log(tool))).toBe(true);
    expect(isCoachWorkLog(log({ ...tool, notes_before: 2 }))).toBe(true);
    expect(isCoachWorkLog(log({ ...tool, notes_before: "2" }))).toBe(false);
    expect(isCoachWorkLog(log({ ...tool, notes_before: -1 }))).toBe(false);
  });
});
