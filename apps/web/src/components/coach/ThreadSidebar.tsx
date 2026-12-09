"use client";

import { useEffect, useRef, useSyncExternalStore } from "react";
import { Trash2 } from "lucide-react";
import MarginRow from "@/components/coach-ds/MarginRow";

type ThreadSummary = {
  id: number;
  title: string | null;
  updated_at: string;
  message_count: number;
  last_preview: string | null;
};

type ThreadSidebarProps = {
  threads: ThreadSummary[];
  activeThreadId: number;
  mobileOpen: boolean;
  onMobileOpenChange: (open: boolean) => void;
  onCreateThread: () => Promise<void>;
  onSelectThread: (threadId: number) => void;
  onDeleteThread: (threadId: number) => Promise<void>;
};

// The day is in the reader's own time zone, which the server doesn't know:
// the first (server and hydration) pass says it in UTC and the next tick fixes it.
const subscribeToBrowser = (notify: () => void) => {
  const timeout = window.setTimeout(notify, 0);
  return () => window.clearTimeout(timeout);
};
const browserSnapshot = () => true;
const serverSnapshot = () => false;

/** "Dec 3": the thread's last day, the figure in the margin. */
export function threadDay(value: string, local: boolean): string {
  const date = new Date(value);
  if (Number.isNaN(date.getTime())) return "—";
  return date.toLocaleDateString("en-US", {
    month: "short",
    day: "numeric",
    ...(local ? {} : { timeZone: "UTC" }),
  });
}

export function threadNote(count: number): string {
  if (count === 0) return "No messages yet";
  return count === 1 ? "1 message" : `${count} messages`;
}

function getFocusableElements(root: HTMLElement): HTMLElement[] {
  return Array.from(
    root.querySelectorAll<HTMLElement>(
      [
        "a[href]",
        "button:not([disabled])",
        "textarea:not([disabled])",
        "input:not([disabled])",
        "select:not([disabled])",
        '[tabindex]:not([tabindex="-1"])',
      ].join(",")
    )
  ).filter((element) => !element.getAttribute("aria-hidden"));
}

function ThreadList({
  threads,
  activeThreadId,
  onSelectThread,
  onDeleteThread,
}: Pick<
  ThreadSidebarProps,
  "threads" | "activeThreadId" | "onSelectThread" | "onDeleteThread"
>) {
  const local = useSyncExternalStore(subscribeToBrowser, browserSnapshot, serverSnapshot);
  return (
    <div className="coach-thread-list">
      {threads.map((thread) => {
        const active = thread.id === activeThreadId;
        const title = thread.title?.trim() || "New chat";
        return (
          <div key={thread.id} className={`coach-thread-row${active ? " active" : ""}`}>
            <MarginRow
              figure={{ date: threadDay(thread.updated_at, local) }}
              label={title}
              note={threadNote(thread.message_count)}
              quiet={!active}
              current={active}
              onClick={() => onSelectThread(thread.id)}
            />
            <button
              type="button"
              className="coach-thread-delete"
              aria-label={`Delete ${title}`}
              onClick={() => void onDeleteThread(thread.id)}
            >
              <Trash2 size={14} strokeWidth={1.8} aria-hidden />
            </button>
          </div>
        );
      })}
    </div>
  );
}

export default function ThreadSidebar({
  threads,
  activeThreadId,
  mobileOpen,
  onMobileOpenChange,
  onCreateThread,
  onSelectThread,
  onDeleteThread,
}: ThreadSidebarProps) {
  const drawerRef = useRef<HTMLDivElement>(null);
  const previousFocusRef = useRef<HTMLElement | null>(null);

  useEffect(() => {
    if (!mobileOpen) return;

    previousFocusRef.current =
      document.activeElement instanceof HTMLElement ? document.activeElement : null;
    const drawer = drawerRef.current;
    if (!drawer) return;

    const focusableElements = getFocusableElements(drawer);
    (focusableElements[0] ?? drawer).focus();

    function handleKeyDown(event: KeyboardEvent) {
      if (event.key === "Escape") {
        event.preventDefault();
        onMobileOpenChange(false);
        return;
      }

      if (event.key !== "Tab" || !drawer) return;

      const elements = getFocusableElements(drawer);
      if (elements.length === 0) {
        event.preventDefault();
        drawer.focus();
        return;
      }

      const first = elements[0];
      const last = elements[elements.length - 1];
      const active = document.activeElement;

      if (!drawer.contains(active)) {
        event.preventDefault();
        first.focus();
        return;
      }

      if (event.shiftKey && active === first) {
        event.preventDefault();
        last.focus();
        return;
      }

      if (!event.shiftKey && active === last) {
        event.preventDefault();
        first.focus();
      }
    }

    document.addEventListener("keydown", handleKeyDown);
    return () => {
      document.removeEventListener("keydown", handleKeyDown);
      previousFocusRef.current?.focus();
      previousFocusRef.current = null;
    };
  }, [mobileOpen, onMobileOpenChange]);

  return (
    <>
      <aside className="coach-threads" aria-label="Threads">
        <div className="coach-threads-head">
          <div className="coach-threads-title">Coach</div>
          <button
            type="button"
            className="coach-new-thread"
            onClick={() => void onCreateThread()}
          >
            New chat
          </button>
        </div>
        <ThreadList
          threads={threads}
          activeThreadId={activeThreadId}
          onSelectThread={onSelectThread}
          onDeleteThread={onDeleteThread}
        />
      </aside>

      {mobileOpen && (
        <>
          <div
            className="coach-drawer-backdrop"
            onClick={() => onMobileOpenChange(false)}
            aria-hidden
          />
          <div
            ref={drawerRef}
            className="coach-drawer"
            role="dialog"
            aria-label="Threads"
            tabIndex={-1}
          >
            <div className="coach-drawer-head">
              <div className="coach-threads-title">Threads</div>
              <button
                type="button"
                className="coach-new-thread"
                onClick={() => void onCreateThread()}
              >
                New chat
              </button>
            </div>
            <ThreadList
              threads={threads}
              activeThreadId={activeThreadId}
              onSelectThread={onSelectThread}
              onDeleteThread={onDeleteThread}
            />
          </div>
        </>
      )}
    </>
  );
}
