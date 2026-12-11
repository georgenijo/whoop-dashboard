import { act, cleanup, fireEvent, render, screen, within } from "@testing-library/react";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import ThreadSidebar from "./ThreadSidebar";

afterEach(() => {
  cleanup();
  vi.useRealTimers();
});

beforeEach(() => {
  vi.useFakeTimers({ toFake: ["Date"] });
  vi.setSystemTime(new Date("2026-12-10T17:00:00Z"));
});

const threads = [
  {
    id: 1,
    title: "Recent Running Performance Analysis",
    updated_at: "2026-12-10 15:00:00",
    message_count: 68,
    last_preview: "## Pace\n**Easy runs** are getting faster.",
  },
  { id: 2, title: null, updated_at: "2026-11-20 10:00:00", message_count: 0, last_preview: null },
  {
    id: 3,
    title: "Sleep and recovery",
    updated_at: "2026-12-09 10:00:00",
    message_count: 4,
    last_preview: "Keep the next few days easy.",
  },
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
    onRenameThread: vi.fn().mockResolvedValue(true),
    timeZone: "America/New_York",
    ...overrides,
  };
  return { props, ...render(<ThreadSidebar {...props} />) };
}

describe("ThreadSidebar", () => {
  it("lists conversations under day headings, each a title over a one-line preview", () => {
    const { container } = renderSidebar();
    const headings = Array.from(container.querySelectorAll(".coach-thread-heading")).map((h) => h.textContent);
    expect(headings).toEqual(["Today", "Yesterday", "Previous 30 days"]);
    const rows = container.querySelectorAll(".coach-thread-row");
    expect(rows[0].querySelector(".coach-thread-title")).toHaveTextContent("Recent Running Performance Analysis");
    expect(rows[0].querySelector(".coach-thread-preview")).toHaveTextContent(/^Pace Easy runs are getting faster\.$/);
    expect(rows[2].querySelector(".coach-thread-title")).toHaveTextContent("Untitled thread");
    expect(rows[2].querySelector(".coach-thread-preview")).toBeNull();
    expect(container.textContent).not.toContain("messages");
  });

  it("marks the open thread as current and selects and creates", () => {
    const { props, container } = renderSidebar();
    const current = container.querySelectorAll("[aria-current='true']");
    expect(current).toHaveLength(1);
    expect(current[0]).toHaveTextContent("Recent Running Performance Analysis");

    fireEvent.click(screen.getByRole("button", { name: /^Sleep and recovery/ }));
    expect(props.onSelectThread).toHaveBeenCalledWith(3);
    fireEvent.click(screen.getByRole("button", { name: "New chat" }));
    expect(props.onCreateThread).toHaveBeenCalled();
  });

  it("searches titles and previews, says when nothing matches, and clears", () => {
    const { container } = renderSidebar();
    const search = screen.getByRole("searchbox", { name: "Search conversations" });
    fireEvent.change(search, { target: { value: "next few DAYS" } });
    expect(container.querySelectorAll(".coach-thread-row")).toHaveLength(1);
    expect(container.querySelector(".coach-thread-title")).toHaveTextContent("Sleep and recovery");
    // New chat steps aside while searching.
    expect(screen.queryByRole("button", { name: "New chat" })).toBeNull();

    fireEvent.change(search, { target: { value: "marathon" } });
    expect(screen.getByRole("status")).toHaveTextContent("No conversation title or preview contains “marathon”.");

    fireEvent.click(screen.getByRole("button", { name: "Clear search" }));
    expect(container.querySelectorAll(".coach-thread-row")).toHaveLength(3);
  });

  it("renames from the row's menu with the old title selected", async () => {
    const { props } = renderSidebar();
    fireEvent.click(screen.getByRole("button", { name: "More for Sleep and recovery" }));
    const menu = screen.getByRole("menu", { name: "Sleep and recovery" });
    expect(within(menu).getAllByRole("menuitem").map((item) => item.textContent)).toEqual(["Rename", "Delete"]);
    fireEvent.click(within(menu).getByRole("menuitem", { name: "Rename" }));

    const field = screen.getByRole("textbox", { name: "Conversation title" }) as HTMLInputElement;
    expect(field.value).toBe("Sleep and recovery");
    expect(field.selectionStart).toBe(0);
    expect(field.selectionEnd).toBe("Sleep and recovery".length);
    fireEvent.change(field, { target: { value: "  Sleep   debt " } });
    await act(async () => {
      fireEvent.keyDown(field, { key: "Enter" });
    });
    expect(props.onRenameThread).toHaveBeenCalledWith(3, "Sleep debt");
    expect(screen.queryByRole("textbox", { name: "Conversation title" })).toBeNull();
  });

  it("saves nothing when a rename is cancelled or unchanged, and says so when it fails", async () => {
    const onRenameThread = vi.fn().mockResolvedValue(false);
    renderSidebar({ onRenameThread });
    const open = () => {
      fireEvent.click(screen.getByRole("button", { name: "More for Sleep and recovery" }));
      fireEvent.click(screen.getByRole("menuitem", { name: "Rename" }));
      return screen.getByRole("textbox", { name: "Conversation title" });
    };

    const cancelled = open();
    fireEvent.change(cancelled, { target: { value: "Anything" } });
    fireEvent.keyDown(cancelled, { key: "Escape" });
    // The field leaving the page may blur it; a cancelled rename still saves nothing.
    fireEvent.blur(cancelled);
    const unchanged = open();
    await act(async () => {
      fireEvent.blur(unchanged);
    });
    expect(onRenameThread).not.toHaveBeenCalled();

    const field = open();
    fireEvent.change(field, { target: { value: "Sleep debt" } });
    await act(async () => {
      fireEvent.blur(field);
    });
    expect(onRenameThread).toHaveBeenCalledWith(3, "Sleep debt");
    expect(screen.getByRole("alert")).toHaveTextContent("Couldn’t rename this conversation.");
  });

  it("deletes from the row's menu or a right-click", () => {
    const { props, container } = renderSidebar();
    fireEvent.contextMenu(container.querySelectorAll(".coach-thread-row")[0]);
    fireEvent.click(screen.getByRole("menuitem", { name: "Delete" }));
    expect(props.onDeleteThread).toHaveBeenCalledWith(1);
    expect(screen.queryByRole("menu")).toBeNull();
  });

  it("says a reply is being written in its row", () => {
    const { container } = renderSidebar({ replying: { threadId: 1, question: "How fast was my long run?" } });
    expect(container.querySelector(".coach-thread-preview")).toHaveTextContent("Replying: How fast was my long run?");
  });

  it("opens the conversations as a dialog on a narrow screen and closes on Escape", () => {
    const { props } = renderSidebar({ mobileOpen: true });
    expect(screen.getByRole("dialog", { name: "Conversations" })).toBeInTheDocument();
    fireEvent.keyDown(document, { key: "Escape" });
    expect(props.onMobileOpenChange).toHaveBeenCalledWith(false);
  });

  it("clears a search with Escape before Escape closes the drawer", () => {
    const { props } = renderSidebar({ mobileOpen: true });
    const dialog = screen.getByRole("dialog", { name: "Conversations" });
    const search = within(dialog).getByRole("searchbox");
    fireEvent.change(search, { target: { value: "sleep" } });
    fireEvent.keyDown(search, { key: "Escape" });
    expect((search as HTMLInputElement).value).toBe("");
    expect(props.onMobileOpenChange).not.toHaveBeenCalled();
  });
});
