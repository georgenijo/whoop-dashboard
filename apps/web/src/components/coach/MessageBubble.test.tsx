import { act, cleanup, fireEvent, render, screen } from "@testing-library/react";
import { hydrateRoot } from "react-dom/client";
import { renderToString } from "react-dom/server";
import { afterEach, describe, expect, it, vi } from "vitest";
import MessageBubble from "./MessageBubble";

// This file runs under vitest's configured `jsdom` environment, so `window`
// exists and `dompurify` initialises normally — it covers the browser half of
// the transcript. The windowless server render (issue #475 section B) is in
// `MessageBubble.ssr.test.tsx`, which must stay a separate file because the
// vitest environment is per-file.
afterEach(cleanup);

const XSS = [
  "<script>alert(1)</script>",
  '<img src=x onerror="alert(1)">',
  "[x](javascript:alert(1))",
  '<svg><animate onbegin="alert(1)" attributeName="x" /></svg>',
].join("\n\n");

function browserHtml(content: string): string {
  // A plain client render (not hydration) reads the browser snapshot straight
  // away, which is the same state a streamed assistant message renders in.
  const { container } = render(
    <MessageBubble
      msg={{ role: "assistant", content, streaming: true }}
    />,
  );
  return container.innerHTML;
}

describe("MessageBubble browser render", () => {
  it("renders assistant markdown as HTML once a DOM is available", () => {
    const html = browserHtml(
      "**Recovery is ready.**\n\n- HRV up\n\n[link](https://example.com)",
    );

    expect(html).toContain("<strong>Recovery is ready.</strong>");
    expect(html).toContain("<li>HRV up</li>");
    expect(html).toContain('href="https://example.com"');
    expect(html).not.toContain("coach-markdown-fallback");
  });

  it("renders a safe Mermaid xychart as a landform with its average", async () => {
    const content = `**HRV trend**\n\n\`\`\`mermaid
xychart-beta
  title "Morning HRV"
  x-axis ["Aug 15","Aug 16","Aug 17"]
  y-axis "ms" 25 --> 55
  line [38,40,50]
\`\`\``;
    const { container } = render(
      <MessageBubble msg={{ role: "assistant", content, status: "complete" }} />,
    );

    expect(await screen.findByRole("region", { name: "Morning HRV" })).toBeVisible();
    // The dotted key names the average; no table switch, no legend, no icons.
    expect(screen.getByText("Average, 43")).toBeVisible();
    expect(screen.queryByRole("button", { name: "Table" })).not.toBeInTheDocument();
    expect(container).not.toHaveTextContent("xychart-beta");
  });

  it("falls back to a table for a chart with fewer than three readings", async () => {
    const content = `\`\`\`mermaid
xychart-beta
  title "Morning HRV"
  x-axis ["Aug 15","Aug 16"]
  y-axis "ms" 25 --> 55
  line [38,50]
\`\`\``;
    render(<MessageBubble msg={{ role: "assistant", content, status: "complete" }} />);

    expect(await screen.findByRole("table", { name: "Morning HRV" })).toBeVisible();
    expect(screen.getByRole("cell", { name: "50" })).toBeVisible();
  });

  it("keeps unsupported Mermaid as sanitized code", () => {
    const html = browserHtml("```mermaid\nflowchart LR\nA --> B\n```");

    expect(html).toContain("language-mermaid");
    expect(html).toContain("flowchart LR");
    expect(html).not.toContain("coach-inline-chart");
  });

  it("marks an in-flight answer as streaming without altering its text", () => {
    const { container } = render(
      <MessageBubble
        msg={{ role: "assistant", content: "Recovery is rising", streaming: true }}
      />,
    );

    expect(container.querySelector(".prose-coach.is-streaming")).toHaveAttribute(
      "aria-busy",
      "true",
    );
    expect(screen.getByRole("status")).toHaveTextContent("Coach is writing");
    expect(container).toHaveTextContent("Recovery is rising");
  });

  it("renders completed presentation blocks only on assistant messages", () => {
    const presentationBlocks = [
      {
        version: 1 as const,
        type: "metric_strip" as const,
        fallback: "Recovery is 78 percent.",
        metrics: [
          {
            label: "Recovery",
            value: 78,
            display_value: "78%",
            unit: "%",
            direction: "up" as const,
            tone: "positive" as const,
          },
        ],
      },
    ];
    const assistant = render(
      <MessageBubble
        msg={{
          role: "assistant",
          content: "Recovery is strong.",
          status: "complete",
          presentationBlocks,
        }}
      />,
    );

    expect(screen.getByText("78%")).toBeVisible();
    assistant.unmount();

    render(
      <MessageBubble
        msg={{
          role: "user",
          content: "Show my recovery.",
          status: "complete",
          presentationBlocks,
        }}
      />,
    );
    expect(screen.queryByText("78%")).toBeNull();
  });

  it("copies the answer and its supporting detail from one message action row", async () => {
    const writeText = vi.fn().mockResolvedValue(undefined);
    Object.assign(navigator, { clipboard: { writeText } });
    render(<MessageBubble msg={{
      role: "assistant",
      content: "You are holding steady.",
      status: "complete",
      presentationBlocks: [
        { version: 1, type: "metric_strip", fallback: "Recovery is 66%.", metrics: [{ label: "Recovery", value: 66, display_value: "66%", unit: "%", direction: "neutral", tone: "neutral" }] },
        { version: 1, type: "comparison", title: "Two-week comparison", fallback: "The two-week average is 67%.", items: [{ label: "Recovery", current: 66, baseline: 67, delta: -1, unit: "%", direction: "down" }] },
      ],
    }} />);
    expect(screen.getAllByRole("group", { name: "Message actions" })).toHaveLength(1);
    expect(screen.getAllByRole("button", { name: "Copy" })).toHaveLength(1);
    expect(screen.getAllByRole("button", { name: "Share" })).toHaveLength(1);
    await act(async () => fireEvent.click(screen.getByRole("button", { name: "Copy" })));
    expect(writeText).toHaveBeenCalledWith("You are holding steady.\n\nRecovery is 66%.\n\nThe two-week average is 67%.");
  });

  it("keeps plain answers card-free and withholds actions while streaming", () => {
    const { container, rerender } = render(<MessageBubble msg={{ role: "assistant", content: "You are holding steady.", streaming: true }} />);
    expect(screen.queryByRole("group", { name: "Message actions" })).not.toBeInTheDocument();
    rerender(<MessageBubble msg={{ role: "assistant", content: "You are holding steady.", status: "complete" }} />);
    expect(screen.getByRole("group", { name: "Message actions" })).toBeVisible();
    expect(container.querySelector(".coach-rich-blocks")).toBeNull();
  });

  it("keeps the stopped marker with the partial answer above its actions", () => {
    const { container } = render(<MessageBubble msg={{ role: "assistant", content: "Your recovery is", status: "aborted" }} />);
    expect(screen.getByText("(stopped)")).toBeVisible();
    expect(container.querySelector(".coach-message-stopped")?.nextElementSibling).toHaveClass("coach-message-actions");
  });

  it("renders a stored failed turn as a notice, not a Coach answer", () => {
    const { container } = render(
      <MessageBubble
        msg={{
          role: "assistant",
          content: "This reply didn't finish. The Coach took too long to answer. Send your message again to retry.",
          status: "error",
        }}
      />,
    );
    expect(container.querySelector(".coach-message-error")).toHaveTextContent("didn't finish");
    expect(container.querySelector(".prose-coach")).toBeNull();
    expect(screen.queryByRole("group", { name: "Message actions" })).not.toBeInTheDocument();
  });

  it("strips the standard XSS vectors from streamed assistant content", () => {
    const html = browserHtml(XSS);

    expect(html).not.toContain("<script");
    expect(html).not.toContain("onerror");
    expect(html).not.toContain("onbegin");
    expect(html).not.toContain("javascript:");
    expect(html).not.toContain("<animate");
    expect(html).not.toContain("alert(1)");
  });

  it("never renders user content as HTML", () => {
    const { container } = render(
      <MessageBubble
        msg={{
          role: "user",
          content: '<img src=x onerror="alert(1)">',
          status: "complete",
        }}
      />,
    );

    // The markup survives as escaped text, so the literal "onerror=" characters
    // are present and inert. Assert on the parsed tree instead.
    expect(container.querySelector("img")).toBeNull();
    expect(container.textContent).toContain("onerror");
  });

  it("hydrates the server markup without a mismatch, then swaps in markdown", async () => {
    // The whole approach rests on this: the server emits escaped text, the
    // hydration pass must emit exactly that, and only the tick afterwards may
    // swap in sanitized HTML. If the two passes diverged React would throw the
    // tree away and re-render it client-side — the same lost-SSR symptom the
    // crash caused.
    const content = "**Recovery is ready.**";
    const container = document.createElement("div");
    container.innerHTML = renderToString(
      <MessageBubble msg={{ role: "assistant", content, status: "complete" }} />,
    );
    document.body.appendChild(container);

    const recoverableErrors: unknown[] = [];
    const root = await act(async () =>
      hydrateRoot(
        container,
        <MessageBubble msg={{ role: "assistant", content, status: "complete" }} />,
        { onRecoverableError: (error) => recoverableErrors.push(error) },
      ),
    );

    await act(async () => {
      await new Promise((resolve) => setTimeout(resolve, 0));
    });

    expect(recoverableErrors).toEqual([]);
    expect(container.innerHTML).toContain("<strong>Recovery is ready.</strong>");

    await act(async () => root.unmount());
    container.remove();
  });

  it("server-renders assistant markdown without requiring a browser DOM", () => {
    // Kept for the hydration contract: the server pass and the hydration pass
    // must produce the same escaped-text markup, or React discards the tree.
    const html = renderToString(
      <MessageBubble
        msg={{
          role: "assistant",
          content: "**Recovery is ready.**",
          status: "complete",
        }}
      />,
    );

    expect(html).toContain("Recovery is ready.");
    expect(html).toContain("coach-markdown-fallback");
  });
});

describe("MessageBubble failed and stopped replies", () => {
  it.each([
    ["missing_key", "No API key is configured for this model."],
    ["invalid_key", "The API key for this model was rejected."],
    ["model_unavailable", "That model isn't available right now."],
    ["overloaded", "The model provider is busy."],
    ["timeout", "Coach took too long to answer."],
    ["cancelled", "The reply was cancelled before it finished."],
  ] as const)("renders actionable copy for %s", (errorClass, title) => {
    render(
      <MessageBubble
        msg={{
          role: "assistant",
          content: "",
          error: { errorClass, detail: null },
        }}
      />,
    );

    const alert = screen.getByRole("alert");
    expect(alert).toHaveTextContent(title);
    expect(alert).not.toHaveTextContent("Coach call failed");
  });

  it("prefers the server's detail and offers Retry only when wired", () => {
    const onRetry = vi.fn();
    const { rerender } = render(
      <MessageBubble
        msg={{
          role: "assistant",
          content: "",
          error: { errorClass: "invalid_key", detail: "Your Cursor API key was rejected. Update it in Settings." },
        }}
      />,
    );
    expect(screen.getByRole("alert")).toHaveTextContent("Update it in Settings.");
    expect(screen.queryByRole("button", { name: "Retry" })).toBeNull();

    rerender(
      <MessageBubble
        msg={{
          role: "assistant",
          content: "",
          error: { errorClass: "overloaded", detail: null },
        }}
        onRetry={onRetry}
      />,
    );
    fireEvent.click(screen.getByRole("button", { name: "Retry" }));
    expect(onRetry).toHaveBeenCalledOnce();
  });

  it("keeps stopped text visible and marks it stopped", () => {
    render(
      <MessageBubble
        msg={{ role: "assistant", content: "Partial answer", status: "aborted" }}
      />,
    );
    expect(screen.getByText("Partial answer")).toBeInTheDocument();
    expect(screen.getByText("(stopped)")).toBeInTheDocument();
  });
});

describe("MessageBubble stopped during a tool call", () => {
  it("keeps the bubble when the visible text moved into work notes", () => {
    render(
      <MessageBubble
        msg={{
          role: "assistant",
          content: "",
          status: "aborted",
          workLog: {
            version: 1,
            status: "aborted",
            duration_ms: 1200,
            notes: ["Let me check your sleep."],
            tools: [],
          },
        }}
      />,
    );
    expect(screen.getByText("(stopped)")).toBeInTheDocument();
  });
});
