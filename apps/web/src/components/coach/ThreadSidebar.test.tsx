import { cleanup, fireEvent, render, screen } from "@testing-library/react";
import { afterEach, describe, expect, it, vi } from "vitest";
import ThreadSidebar from "./ThreadSidebar";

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
  it("lists threads by title alone, with no dates or message counts", () => {
    const { container } = renderSidebar();
    const rows = container.querySelectorAll(".coach-thread-row");
    expect(rows).toHaveLength(2);
    expect(rows[0]).toHaveTextContent(/^Recent Running Performance Analysis$/);
    expect(rows[1]).toHaveTextContent(/^New chat$/);
    expect(container.textContent).not.toContain("Dec 3");
    expect(container.textContent).not.toContain("messages");
  });

  it("marks the open thread as current and selects, creates and deletes", () => {
    const { props, container } = renderSidebar();
    const current = container.querySelectorAll("[aria-current='true']");
    expect(current).toHaveLength(1);
    expect(current[0]).toHaveTextContent("Recent Running Performance Analysis");

    fireEvent.click(screen.getByRole("button", { name: "Recent Running Performance Analysis" }));
    expect(props.onSelectThread).toHaveBeenCalledWith(1);
    // The header's "New chat" comes first; the untitled thread is also "New chat".
    fireEvent.click(screen.getAllByRole("button", { name: "New chat" })[0]);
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
