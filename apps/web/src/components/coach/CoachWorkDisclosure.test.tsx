import {
  cleanup,
  fireEvent,
  render,
  screen,
  waitFor,
} from "@testing-library/react";
import { afterEach, describe, expect, it } from "vitest";
import type {
  CoachToolActivity,
  CoachWorkLog,
} from "@/lib/coach/work-log-types";
import CoachWorkDisclosure from "./CoachWorkDisclosure";
import MessageBubble from "./MessageBubble";

afterEach(cleanup);

function tool(
  id: string,
  state: "running" | "complete" = "complete",
): CoachToolActivity {
  return {
    id,
    name: "query_recovery",
    input: { start_date: "2026-07-01" },
    state,
    status: state === "complete" ? "ok" : null,
    duration_ms: state === "complete" ? 42 : null,
    rows: state === "complete" ? 3 : null,
    response: [{ recovery_score: 72 }],
  };
}

function log(
  status: CoachWorkLog["status"],
  tools: CoachToolActivity[] = [],
): CoachWorkLog {
  return {
    version: 1,
    status,
    duration_ms: status === "running" ? null : 8400,
    notes: ["I’ll compare your recent recovery."],
    tools,
  };
}

describe("CoachWorkDisclosure", () => {
  it("starts running turns open and historical completed turns collapsed", async () => {
    const running = render(
      <CoachWorkDisclosure workLog={log("running")}/>,
    );
    await waitFor(() =>
      expect(running.container.querySelector("details")?.open).toBe(true),
    );
    running.unmount();

    const completed = render(<CoachWorkDisclosure workLog={log("complete")} />);
    expect(completed.container.querySelector("details")?.open).toBe(false);
  });

  it("collapses once on completion and respects a manual live collapse", async () => {
    const { container, rerender } = render(
      <CoachWorkDisclosure workLog={log("running")}/>,
    );
    const details = container.querySelector("details")!;
    await waitFor(() => expect(details.open).toBe(true));
    details.open = false;
    rerender(
      <CoachWorkDisclosure workLog={log("running")}/>,
    );
    expect(details.open).toBe(false);

    details.open = true;
    rerender(<CoachWorkDisclosure workLog={log("complete")} />);
    expect(details.open).toBe(false);
  });

  it("shows notes, tool input, and bounded result through nested disclosures", () => {
    const { container } = render(
      <CoachWorkDisclosure workLog={log("complete", [tool("one")])} />,
    );
    const disclosures = container.querySelectorAll("details");
    disclosures[0].open = true;
    expect(screen.getByText("I’ll compare your recent recovery.")).toBeInTheDocument();
    fireEvent.click(screen.getByText("Recovery"));
    expect(screen.getByText("query_recovery")).toBeInTheDocument();
    expect(screen.getByText(/start_date/)).toBeInTheDocument();
    expect(screen.getByText("72.0")).toBeInTheDocument();
  });

  it("says what Coach read in one sentence, and one line per tool call when opened", () => {
    const { container } = render(
      <CoachWorkDisclosure
        workLog={log("complete", [
          { ...tool("one"), rows: 30 },
          { ...tool("two"), name: "query_sleep", rows: 7 },
          { ...tool("three"), name: "query_workouts", rows: 2 },
        ])}
      />,
    );
    expect(
      screen.getByText("Read 30 days of recovery, 7 nights of sleep and 2 workouts."),
    ).toBeInTheDocument();
    expect(container.querySelectorAll(".coach-tool-call")).toHaveLength(3);
  });

  it("compresses older completed tools while keeping every running tool visible", () => {
    const tools = [
      ...Array.from({ length: 7 }, (_, index) => tool(`done-${index}`)),
      { ...tool("running", "running"), name: "query_sleep" },
    ];
    const { container } = render(
      <CoachWorkDisclosure workLog={log("running", tools)} />,
    );

    expect(screen.getByText("1 earlier call")).toBeInTheDocument();
    expect(screen.getByText("Running query sleep…")).toBeInTheDocument();
    // While the turn runs, the sentence is what the running step is doing.
    expect(screen.getByText("Reading sleep…", { selector: ".coach-work-summary-label" })).toBeInTheDocument();
    expect(container.querySelector(".coach-tool-call.running")).not.toBeNull();
  });

  it("names the step instead of ticking a clock while a turn has read nothing", () => {
    const { container } = render(
      <CoachWorkDisclosure workLog={{ ...log("running"), notes: [] }} />,
    );

    expect(screen.getByText("Thinking…", { selector: ".coach-work-summary-label" })).toBeInTheDocument();
    expect(container).not.toHaveTextContent(/Working for/);
    // Said once, in the summary: no second "Thinking…" in the body.
    expect(screen.getAllByText("Thinking…")).toHaveLength(1);
    expect(container.querySelector(".coach-work-step.current")).toBeNull();
  });

  it("says the results are being analyzed once tools finish, still without a clock", () => {
    render(<CoachWorkDisclosure workLog={log("running", [tool("one")])} />);
    expect(screen.getByText("Analyzing results…", { selector: ".coach-work-summary-label" })).toBeInTheDocument();
    expect(screen.getAllByText("Analyzing results…")).toHaveLength(1);
  });

  it("keeps a finished turn's time inside the disclosure", () => {
    const { container } = render(<CoachWorkDisclosure workLog={log("complete", [tool("one")])} />);
    expect(container.querySelector("summary")).not.toHaveTextContent("Worked for");
    expect(container.querySelector(".coach-work-timing")).toHaveTextContent("Worked for 8.4s");
  });

  it("says how long a turn that read nothing worked", () => {
    const { container } = render(<CoachWorkDisclosure workLog={log("complete")} />);
    expect(container.querySelector("summary")).toHaveTextContent("Worked for 8.4s");
  });

  it("reports no tools for a direct reply", () => {
    render(<CoachWorkDisclosure workLog={log("complete")} />);
    expect(screen.getByText("No tool calls")).toBeInTheDocument();
  });
});

describe("MessageBubble compatibility", () => {
  it("renders old assistant messages without adding a work disclosure", async () => {
    const { container } = render(
      <MessageBubble msg={{ role: "assistant", content: "Historical answer" }} />,
    );
    await screen.findByText("Historical answer");
    expect(container.querySelector(".coach-work-disclosure")).toBeNull();
  });

  it("keeps the final answer outside the completed work disclosure", async () => {
    const { container } = render(
      <MessageBubble
        msg={{
          role: "assistant",
          content: "Final answer",
          workLog: log("complete", [tool("one")]),
        }}
      />,
    );
    const answer = await screen.findByText("Final answer");
    expect(answer.closest("details")).toBeNull();
    expect(container.querySelector(".coach-work-disclosure")).not.toBeNull();
  });
});
