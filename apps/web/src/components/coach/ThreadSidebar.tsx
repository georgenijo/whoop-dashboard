"use client";

import {
  useEffect,
  useId,
  useMemo,
  useRef,
  useState,
  type KeyboardEvent as ReactKeyboardEvent,
} from "react";
import { Ellipsis, Search, SquarePen, X } from "lucide-react";
import {
  filterThreads,
  plainPreview,
  renamedTitle,
  threadSections,
  threadTitle,
} from "@/lib/coach/thread-list";

type ThreadSummary = {
  id: number;
  title: string | null;
  updated_at: string;
  message_count: number;
  last_preview: string | null;
};

/** The conversation whose reply is still being written, and its question. */
export type ReplyingThread = { threadId: number; question: string | null };

type ThreadSidebarProps = {
  threads: ThreadSummary[];
  /** Null while a blank new chat is open. */
  activeThreadId: number | null;
  mobileOpen: boolean;
  onMobileOpenChange: (open: boolean) => void;
  onCreateThread: () => Promise<void>;
  onSelectThread: (threadId: number) => void;
  onDeleteThread: (threadId: number) => Promise<void>;
  /** Resolves false when the title could not be saved. */
  onRenameThread: (threadId: number, title: string) => Promise<boolean>;
  /** The account's time zone, so the day headings read the same on the server and in the browser. */
  timeZone?: string;
  replying?: ReplyingThread | null;
};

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
      ].join(","),
    ),
  ).filter((element) => !element.getAttribute("aria-hidden"));
}

type RowProps = {
  thread: ThreadSummary;
  active: boolean;
  note: string | null;
  onSelect: () => void;
  onDelete: () => void;
  onRename: (title: string) => Promise<boolean>;
};

/**
 * One conversation: its title and, under it, the last thing said (or the
 * question while a reply is being written). Renamed or deleted from its "More"
 * menu or a right-click, under the same two words as the app.
 */
function ThreadRow({
  thread,
  active,
  note,
  onSelect,
  onDelete,
  onRename,
}: RowProps) {
  const title = threadTitle(thread);
  const [menuOpen, setMenuOpen] = useState(false);
  const [editing, setEditing] = useState(false);
  const [draft, setDraft] = useState(title);
  const [renameError, setRenameError] = useState(false);
  const moreRef = useRef<HTMLButtonElement>(null);
  const menuRef = useRef<HTMLDivElement>(null);
  const inputRef = useRef<HTMLInputElement>(null);
  // True from Rename until the field is saved or cancelled, so the blur that
  // follows Enter or Escape (the field leaving the page) saves nothing twice.
  const editingRef = useRef(false);
  const menuId = useId();

  useEffect(() => {
    if (!menuOpen) return;
    menuRef.current?.querySelector<HTMLElement>("[role='menuitem']")?.focus();
    function onPointerDown(event: PointerEvent) {
      const target = event.target as Node;
      if (
        menuRef.current?.contains(target) ||
        moreRef.current?.contains(target)
      )
        return;
      setMenuOpen(false);
    }
    document.addEventListener("pointerdown", onPointerDown);
    return () => document.removeEventListener("pointerdown", onPointerDown);
  }, [menuOpen]);

  useEffect(() => {
    if (!editing) return;
    // The field opens with the old title selected, as Files and Finder do.
    inputRef.current?.focus();
    inputRef.current?.select();
  }, [editing]);

  function closeMenu(returnFocus: boolean) {
    setMenuOpen(false);
    if (returnFocus) moreRef.current?.focus();
  }

  function onMenuKeyDown(event: ReactKeyboardEvent<HTMLDivElement>) {
    const items = Array.from(
      menuRef.current?.querySelectorAll<HTMLElement>("[role='menuitem']") ?? [],
    );
    const index = items.indexOf(document.activeElement as HTMLElement);
    if (event.key === "Escape" || event.key === "Tab") {
      if (event.key === "Escape") event.preventDefault();
      closeMenu(event.key === "Escape");
    } else if (event.key === "ArrowDown" || event.key === "ArrowUp") {
      event.preventDefault();
      const step = event.key === "ArrowDown" ? 1 : -1;
      items[(index + step + items.length) % items.length]?.focus();
    }
  }

  function beginRename() {
    setMenuOpen(false);
    setRenameError(false);
    setDraft(title);
    editingRef.current = true;
    setEditing(true);
  }

  function cancelRename() {
    editingRef.current = false;
    setEditing(false);
    moreRef.current?.focus();
  }

  async function commitRename() {
    if (!editingRef.current) return;
    editingRef.current = false;
    setEditing(false);
    const next = renamedTitle(draft, title);
    if (next === null) return;
    setRenameError(!(await onRename(next)));
  }

  return (
    <li
      className={`coach-thread-row${active ? " active" : ""}${menuOpen ? " menu-open" : ""}`}
      onContextMenu={(event) => {
        if (editing) return;
        event.preventDefault();
        setMenuOpen(true);
      }}
    >
      {editing ? (
        // The field takes the title's line and the preview stays under it, so
        // nothing in the list moves while a conversation is renamed.
        <div className="coach-thread-link is-editing">
          <input
            ref={inputRef}
            className="coach-thread-rename"
            value={draft}
            maxLength={200}
            aria-label="Conversation title"
            onChange={(event) => setDraft(event.target.value)}
            onKeyDown={(event) => {
              if (event.key === "Enter") {
                event.preventDefault();
                void commitRename();
              } else if (event.key === "Escape") {
                event.preventDefault();
                cancelRename();
              }
            }}
            onBlur={() => void commitRename()}
          />
          {note ? <span className="coach-thread-preview">{note}</span> : null}
        </div>
      ) : (
        <button
          type="button"
          className="coach-thread-link"
          aria-current={active ? "true" : undefined}
          onClick={onSelect}
        >
          <span className="coach-thread-title">{title}</span>
          {note ? <span className="coach-thread-preview">{note}</span> : null}
        </button>
      )}
      {editing ? null : (
        <button
          ref={moreRef}
          type="button"
          className="coach-thread-more"
          aria-label={`More for ${title}`}
          aria-haspopup="menu"
          aria-expanded={menuOpen}
          aria-controls={menuOpen ? menuId : undefined}
          onClick={() => setMenuOpen((open) => !open)}
        >
          <Ellipsis size={16} strokeWidth={1.8} aria-hidden />
        </button>
      )}
      {menuOpen ? (
        <div
          ref={menuRef}
          id={menuId}
          className="coach-thread-menu"
          role="menu"
          aria-label={title}
          onKeyDown={onMenuKeyDown}
        >
          <button type="button" role="menuitem" onClick={beginRename}>
            Rename
          </button>
          <button
            type="button"
            role="menuitem"
            onClick={() => {
              setMenuOpen(false);
              onDelete();
            }}
          >
            Delete
          </button>
        </div>
      ) : null}
      {renameError ? (
        <p className="coach-thread-error" role="alert">
          Couldn’t rename this conversation. Check your connection and try
          again.
        </p>
      ) : null}
    </li>
  );
}

/**
 * The search field, "New chat", then the conversations under quiet day
 * headings (Today, Yesterday, Previous 7 days…), each a title over a one-line
 * preview: the iOS app's thread list.
 */
function ThreadList({
  threads,
  activeThreadId,
  onCreateThread,
  onSelectThread,
  onDeleteThread,
  onRenameThread,
  timeZone,
  replying,
}: Omit<ThreadSidebarProps, "mobileOpen" | "onMobileOpenChange">) {
  const [query, setQuery] = useState("");
  const searchRef = useRef<HTMLInputElement>(null);
  const searching = query.trim() !== "";
  const visible = useMemo(
    () => filterThreads(threads, query),
    [threads, query],
  );
  // `now` is read once per render: the headings move at midnight on the next one.
  const sections = useMemo(
    () => threadSections(visible, new Date(), timeZone),
    [visible, timeZone],
  );

  function noteFor(thread: ThreadSummary): string | null {
    if (replying?.threadId === thread.id) {
      return replying.question ? `Replying: ${replying.question}` : "Replying…";
    }
    return plainPreview(thread.last_preview);
  }

  return (
    <div className="coach-thread-pane">
      <div className="coach-thread-search">
        <Search size={16} strokeWidth={1.8} aria-hidden />
        <input
          ref={searchRef}
          type="search"
          value={query}
          placeholder="Search"
          aria-label="Search conversations"
          onChange={(event) => setQuery(event.target.value)}
          onKeyDown={(event) => {
            if (event.key === "Escape" && query) {
              event.preventDefault();
              event.stopPropagation();
              setQuery("");
            }
          }}
        />
        {query ? (
          <button
            type="button"
            className="coach-thread-search-clear"
            aria-label="Clear search"
            onClick={() => {
              setQuery("");
              searchRef.current?.focus();
            }}
          >
            <X size={14} strokeWidth={2} aria-hidden />
          </button>
        ) : null}
      </div>
      <div className="coach-thread-list">
        {searching ? null : (
          <button
            type="button"
            className="coach-new-thread"
            onClick={() => void onCreateThread()}
          >
            <SquarePen size={18} strokeWidth={1.8} aria-hidden />
            New chat
          </button>
        )}
        <div className="coach-thread-sections">
          {searching && visible.length === 0 ? (
            <p className="coach-thread-none" role="status">
              No conversation title or preview contains “{query.trim()}”.
            </p>
          ) : null}
          {sections.map((section) => (
            <section
              key={section.bucket}
              className="coach-thread-section"
              aria-label={section.title}
            >
              <h2 className="coach-thread-heading">{section.title}</h2>
              <ul>
                {section.threads.map((thread) => (
                  <ThreadRow
                    key={thread.id}
                    thread={thread}
                    active={thread.id === activeThreadId}
                    note={noteFor(thread)}
                    onSelect={() => onSelectThread(thread.id)}
                    onDelete={() => void onDeleteThread(thread.id)}
                    onRename={(title) => onRenameThread(thread.id, title)}
                  />
                ))}
              </ul>
            </section>
          ))}
        </div>
      </div>
    </div>
  );
}

export default function ThreadSidebar({
  mobileOpen,
  onMobileOpenChange,
  ...listProps
}: ThreadSidebarProps) {
  const drawerRef = useRef<HTMLDivElement>(null);
  const previousFocusRef = useRef<HTMLElement | null>(null);

  useEffect(() => {
    if (!mobileOpen) return;

    previousFocusRef.current =
      document.activeElement instanceof HTMLElement
        ? document.activeElement
        : null;
    const drawer = drawerRef.current;
    if (!drawer) return;

    // The sheet itself takes focus, not its search field: on a phone a
    // focused field would put the keyboard over the conversations.
    drawer.focus();

    function handleKeyDown(event: KeyboardEvent) {
      if (event.defaultPrevented) return;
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
      <aside className="coach-threads" aria-label="Conversations">
        <ThreadList {...listProps} />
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
            aria-label="Conversations"
            tabIndex={-1}
          >
            {/* Built when opened, so a search is cleared once the drawer is put away. */}
            <ThreadList {...listProps} />
          </div>
        </>
      )}
    </>
  );
}
