import { act, cleanup, fireEvent, render, renderHook, screen } from "@testing-library/react";
import { afterEach, describe, expect, it, vi } from "vitest";
import MessageList from "./MessageList";
import { useChatSend, type ComposerMessage } from "./useChatSend";

vi.mock("next/navigation", () => ({ useRouter: () => ({ refresh: vi.fn() }) }));

afterEach(cleanup);

const user = (clientId: string, content: string): ComposerMessage => ({
  clientId,
  role: "user",
  content,
});

describe("MessageList keys", () => {
  it("keeps each bubble's DOM node when earlier turns are dropped or inserted", () => {
    const failed: ComposerMessage = {
      clientId: "local:2",
      role: "assistant",
      content: "",
      error: { errorClass: "overloaded", detail: null },
    };
    const { rerender } = render(
      <MessageList
        messages={[user("m:1", "first"), user("local:1", "failed q"), failed, user("m:5", "kept")]}
      />,
    );
    const kept = screen.getByText("kept").closest(".coach-message-row");

    // An index key would hand "kept"'s slot to a different message here.
    rerender(<MessageList messages={[user("m:1", "first"), user("m:5", "kept")]} />);
    expect(screen.getByText("kept").closest(".coach-message-row")).toBe(kept);

    rerender(
      <MessageList messages={[user("m:0", "older"), user("m:1", "first"), user("m:5", "kept")]} />,
    );
    expect(screen.getByText("kept").closest(".coach-message-row")).toBe(kept);
  });

  it("keeps settled bubbles in place while the last one streams", () => {
    const settled = user("m:1", "settled");
    const streaming = (content: string): ComposerMessage => ({
      clientId: "local:9",
      role: "assistant",
      content,
      streaming: true,
    });
    const { rerender } = render(<MessageList messages={[settled, streaming("a")]} />);
    const node = screen.getByText("settled");
    const before = node.textContent;

    rerender(<MessageList messages={[settled, streaming("ab")]} />);

    // Same element, untouched.
    expect(screen.getByText("settled")).toBe(node);
    expect(node.textContent).toBe(before);
  });
});

describe("optimistic ids", () => {
  it("gives persisted rows db ids and optimistic messages unique local ids", async () => {
    const encoder = new TextEncoder();
    vi.stubGlobal(
      "fetch",
      vi.fn(async () =>
        new Response(
          new ReadableStream({
            start(controller) {
              controller.enqueue(
                encoder.encode('event: text_delta\ndata: {"text":"hi"}\n\nevent: done\ndata: {"reply":"hi"}\n\n'),
              );
              controller.close();
            },
          }),
        ),
      ),
    );
    const { result } = renderHook(() =>
      useChatSend({
        initialMessages: [
          { id: 7, role: "user", content: "old", created_at: "2026-11-27T00:00:00Z", attachments: [] },
        ],
        threadId: 1,
        setThreadId: vi.fn(),
        refreshThreads: vi.fn(async () => []),
      }),
    );
    expect(result.current.messages[0].clientId).toBe("m:7");

    await act(async () => {
      await result.current.send("new");
    });
    const ids = result.current.messages.map((message) => message.clientId);
    expect(ids[0]).toBe("m:7");
    expect(ids[1]).toMatch(/^local:\d+$/);
    expect(ids[2]).toMatch(/^local:\d+$/);
    expect(new Set(ids).size).toBe(3);
    vi.unstubAllGlobals();
  });
});

describe("MessageList stored failures", () => {
  const failure = (clientId: string, content: string): ComposerMessage => ({
    clientId,
    role: "assistant",
    content,
    status: "error",
  });
  const answer = (clientId: string, content: string): ComposerMessage => ({
    clientId,
    role: "assistant",
    content,
    status: "complete",
  });

  it("says why only while the failure is the last reply; earlier ones are one quiet line", () => {
    const { container, rerender } = render(
      <MessageList
        messages={[
          user("m:1", "first"),
          failure("m:2", "The provider timed out."),
          user("m:3", "again"),
          failure("m:4", "Your key was rejected."),
        ]}
      />,
    );
    const quiet = container.querySelectorAll(".coach-failed-quiet");
    expect(quiet).toHaveLength(1);
    expect(quiet[0]).toHaveTextContent("Reply didn’t finish");
    expect(quiet[0]).toHaveAttribute("aria-label", "Reply didn’t finish. The provider timed out.");
    expect(screen.getByText("Your key was rejected.")).toBeInTheDocument();
    expect(screen.queryByText("The provider timed out.")).toBeNull();

    // The conversation went on to an answer: the last failure is history too.
    rerender(
      <MessageList
        messages={[
          user("m:3", "again"),
          failure("m:4", "Your key was rejected."),
          user("m:5", "once more"),
          answer("m:6", "Here it is."),
        ]}
      />,
    );
    expect(container.querySelectorAll(".coach-failed-quiet")).toHaveLength(1);
    expect(screen.queryByText("Your key was rejected.")).toBeNull();
  });

  it("sets a question in a bubble on the trailing edge", () => {
    const { container } = render(<MessageList messages={[user("m:1", "How did I sleep?")]} />);
    const bubble = container.querySelector(".coach-question-line .coach-question");
    expect(bubble).toHaveTextContent("How did I sleep?");
  });
});

describe("MessageList queued messages", () => {
  const queued = [
    { id: "q1", text: "And my HRV?", images: [] },
    {
      id: "q2",
      text: "  ",
      images: [{ id: "i1", file: new File(["x"], "x.jpg", { type: "image/jpeg" }), previewUrl: "blob:x" }],
    },
  ];

  it("shows each after the transcript, quieter, and takes one back with Remove", () => {
    const onRemoveQueued = vi.fn();
    const { container } = render(
      <MessageList messages={[user("m:1", "How did I sleep?")]} queued={queued} onRemoveQueued={onRemoveQueued} />,
    );
    const rows = container.querySelectorAll(".coach-message-row");
    expect(rows).toHaveLength(3);
    expect(rows[1]).toHaveClass("is-queued");
    expect(rows[1].querySelector(".coach-question")).toHaveTextContent("And my HRV?");
    expect(rows[1]).toHaveTextContent("Queued until Coach answers. Remove");
    // An image-only message shows its image and no empty bubble.
    expect(rows[2].querySelector(".coach-question")).toBeNull();
    expect(screen.getByRole("img", { name: "Queued image 1" })).toHaveAttribute("src", "blob:x");

    fireEvent.click(screen.getByRole("button", { name: "Remove queued message: And my HRV?" }));
    expect(onRemoveQueued).toHaveBeenCalledWith("q1");
  });

  it("says when the queue is paused", () => {
    render(<MessageList messages={[user("m:1", "How did I sleep?")]} queued={queued.slice(0, 1)} queuePaused />);
    expect(screen.getByText(/Queued, paused\./)).toBeInTheDocument();
  });
});
