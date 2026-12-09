import { cleanup, fireEvent, render, screen } from "@testing-library/react";
import { afterEach, describe, expect, it, vi } from "vitest";
import ThreadSidebar, { threadDay, threadNote } from "./ThreadSidebar";

afterEach(cleanup);

const threads = [
  { id: 1, title: "Recent Running Performance Analysis", updated_at: "2026-12-03T10:00:00Z", message_count: 68, last_preview: null },
  { id: 2, title: null, updated_at: "2026-11-20T10:00:00Z", message_count: 0, last_preview: null },
];

function renderSidebar(overrides: Partial<React.ComponentProps<typeof ThreadSidebar>> = {}) {
  const props = {
    threads,
    activeThreadId: 1,
    mobileOpen: false,
    onMobileOpenChange: vi.fn(),
    onCreateThread: vi.fn().mockResolvedValue(undefined),
    onSelectThread: vi.fn(),
    onDeleteThread: vi.fn().mockResolvedValue(undefined),
    ...overrides,
  };
  return { props, ...render(<ThreadSidebar {...props} />) };
}

describe("ThreadSidebar", () => {
  it("lists threads as rows with the day in the margin and the count as the note, no dots", () => {
    const { container } = renderSidebar();
    const rows = container.querySelectorAll(".coach-thread-row");
    expect(rows).toHaveLength(2);
    expect(rows[0]).toHaveTextContent("Dec 3");
    expect(rows[0]).toHaveTextContent("Recent Running Performance Analysis");
    expect(rows[0]).toHaveTextContent("68 messages");
    expect(rows[1]).toHaveTextContent("New chat");
    expect(rows[1]).toHaveTextContent("No messages yet");
    expect(container.textContent).not.toContain("·");
  });

  it("marks the open thread as current and selects, creates and deletes", () => {
    const { props, container } = renderSidebar();
    const current = container.querySelectorAll("[aria-current='true']");
    expect(current).toHaveLength(1);
    expect(current[0]).toHaveTextContent("Recent Running Performance Analysis");

    fireEvent.click(screen.getByRole("button", { name: /^Dec 3/ }));
    expect(props.onSelectThread).toHaveBeenCalledWith(1);
    fireEvent.click(screen.getByRole("button", { name: "New chat" }));
    expect(props.onCreateThread).toHaveBeenCalled();
    fireEvent.click(screen.getByRole("button", { name: "Delete Recent Running Performance Analysis" }));
    expect(props.onDeleteThread).toHaveBeenCalledWith(1);
  });

  it("opens the threads as a dialog on a narrow screen and closes on Escape", () => {
    const { props } = renderSidebar({ mobileOpen: true });
    expect(screen.getByRole("dialog", { name: "Threads" })).toBeInTheDocument();
    fireEvent.keyDown(document, { key: "Escape" });
    expect(props.onMobileOpenChange).toHaveBeenCalledWith(false);
  });
});

describe("thread day and note", () => {
  it("names the day in UTC until the browser's time zone is known", () => {
    expect(threadDay("2026-12-03T23:30:00Z", false)).toBe("Dec 3");
    expect(threadDay("nope", false)).toBe("—");
  });

  it("counts messages", () => {
    expect(threadNote(0)).toBe("No messages yet");
    expect(threadNote(1)).toBe("1 message");
    expect(threadNote(12)).toBe("12 messages");
  });
});
