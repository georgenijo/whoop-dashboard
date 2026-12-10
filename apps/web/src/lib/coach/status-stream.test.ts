import { describe, expect, it } from "vitest";
import { CoachStatusStream, isAnswerText, STATUS_MAX_CHARS } from "./status-stream";

function run(steps: Array<string | "tool" | "finish">) {
  const events: Array<[string, string]> = [];
  const stream = new CoachStatusStream({
    text: (text) => events.push(["text", text]),
    status: (text) => events.push(["status", text]),
  });
  for (const step of steps) {
    if (step === "tool") stream.toolStarted();
    else if (step === "finish") stream.finish();
    else stream.push(step);
  }
  return events;
}

describe("CoachStatusStream", () => {
  it("sends text before a tool as status, never as answer", () => {
    expect(run(["Pulling this week's ", "recovery first.", "\n\n", "tool"])).toEqual([
      ["status", "Pulling this week's"],
      ["status", "Pulling this week's recovery first."],
    ]);
  });

  it("replaces the status with each new segment and streams the answer after the tools", () => {
    const events = run([
      "Reading 7 nights.", "tool",
      "Checking Dec 6.", "tool",
      "Go moderate today.", "\n\nRecovery is green", " at 69%.", "finish",
    ]);
    expect(events).toEqual([
      ["status", "Reading 7 nights."],
      ["status", "Checking Dec 6."],
      ["status", "Go moderate today."],
      ["text", "Go moderate today.\n\nRecovery is green"],
      ["text", " at 69%."],
    ]);
  });

  it("promotes a long segment to the answer and passes the rest straight through", () => {
    const long = "a".repeat(STATUS_MAX_CHARS + 1);
    expect(run([long, " more", "finish"])).toEqual([
      ["text", long],
      ["text", " more"],
    ]);
  });

  it("sends a short answer with no tools when the turn ends", () => {
    expect(run(["Yes, ", "69% is green.", "finish"])).toEqual([
      ["status", "Yes,"],
      ["status", "Yes, 69% is green."],
      ["text", "Yes, 69% is green."],
    ]);
  });

  it("treats Markdown structure as the answer at once", () => {
    expect(run(["- Tempo today", "finish"])).toEqual([["text", "- Tempo today"]]);
    expect(run(["## Plan", "finish"])).toEqual([["text", "## Plan"]]);
  });

  it("a segment after a promoted one is held again once a tool starts", () => {
    const long = "b".repeat(STATUS_MAX_CHARS + 1);
    expect(run([long, "tool", "Checking sleep.", "tool"])).toEqual([
      ["text", long],
      ["status", "Checking sleep."],
    ]);
  });

  it("sends nothing for whitespace", () => {
    expect(run(["\n\n", "tool", "  ", "finish"])).toEqual([]);
  });
});

describe("isAnswerText", () => {
  it("keeps a one-line note with a trailing break as status", () => {
    expect(isAnswerText("Checking your runs.\n\n")).toBe(false);
    expect(isAnswerText("\n\nChecking your runs.")).toBe(false);
  });

  it("calls a second line an answer", () => {
    expect(isAnswerText("Short.\nMore")).toBe(true);
  });
});
