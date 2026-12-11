"use client";
import { useCallback, useEffect, useRef, useState, type Dispatch, type SetStateAction } from "react";
import { useRouter, useSearchParams } from "next/navigation";
export type ThreadSummary = { id: number; title: string | null; updated_at: string; message_count: number; last_preview: string | null };

type SetThreads = Dispatch<SetStateAction<ThreadSummary[]>>;

export function parseThreadParam(value: string | null | undefined): number | null {
  if (value == null) return null;
  const parsed = Number(value);
  return Number.isInteger(parsed) && parsed > 0 ? parsed : null;
}

/** A conversation's address; a blank new chat is bare `/coach`. */
export function threadPath(id: number | null): string {
  return id === null ? "/coach" : `/coach?thread=${id}`;
}
async function fetchThreads(): Promise<ThreadSummary[]> {
  const res = await fetch("/api/threads", { cache: "no-store" });
  return res.ok ? ((await res.json()) as ThreadSummary[]) : [];
}

async function refreshThreadState(setThreads: SetThreads): Promise<ThreadSummary[]> {
  const data = await fetchThreads();
  setThreads(data);
  return data;
}

async function deleteThread(id: number): Promise<boolean> {
  return (await fetch(`/api/threads/${id}`, { method: "DELETE" })).ok;
}

async function renameThread(id: number, title: string): Promise<string | null> {
  try {
    const res = await fetch(`/api/threads/${id}`, {
      method: "PATCH",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ title }),
    });
    if (!res.ok) return null;
    const body = (await res.json()) as { thread?: { title?: string | null } };
    return body.thread?.title ?? title;
  } catch {
    return null;
  }
}

// Thread switches are client-side: the URL changes through the native
// History API, which Next.js folds into its router (so `useSearchParams`, and
// Back/Forward, follow along) without fetching a new RSC payload. The messages
// themselves are loaded by `useChatSend` when `threadId` changes.
function writeThreadUrl(id: number | null, replace: boolean) {
  const path = threadPath(id);
  if (replace) window.history.replaceState(null, "", path);
  else window.history.pushState(null, "", path);
}

async function pollThreads(setThreads: SetThreads, isActive: () => boolean) {
  if (document.visibilityState === "hidden") return;
  try {
    const data = await fetchThreads();
    if (isActive()) setThreads(data);
  } catch {
    // Ignore polling failures; the next tick will try again.
  }
}

// Event-driven thread-list refresh. Replaces a 5s interval poll that hit
// /api/threads forever while /coach was open. The list only changes on events
// we already observe: sends (useChatSend calls refreshThreads on completion,
// which also picks up the auto-title now delivered on-stream), create/delete
// (local), and returning to the tab. So refresh on mount + focus/visibility,
// and let those other paths cover the rest — no standing interval.
function watchThreads(setThreads: SetThreads) {
  let cancelled = false;
  const isActive = () => !cancelled;
  const refreshWhenVisible = () => void pollThreads(setThreads, isActive);

  void pollThreads(setThreads, isActive);
  document.addEventListener("visibilitychange", refreshWhenVisible);
  window.addEventListener("focus", refreshWhenVisible);
  return () => {
    cancelled = true;
    document.removeEventListener("visibilitychange", refreshWhenVisible);
    window.removeEventListener("focus", refreshWhenVisible);
  };
}

export function useThreadList({
  initialThreadId,
  initialThreads,
  onNavigate,
}: {
  /** Null opens a blank new chat, as bare `/coach` does. */
  initialThreadId: number | null;
  initialThreads: ThreadSummary[];
  onNavigate: () => void;
}) {
  const router = useRouter();
  const searchParams = useSearchParams();
  const urlThreadId = parseThreadParam(searchParams?.get("thread"));
  const [threads, setThreads] = useState(initialThreads);
  const threadsRef = useRef(threads);
  useEffect(() => {
    threadsRef.current = threads;
  }, [threads]);
  // Null is a blank new chat: nothing is stored until its first question,
  // which the chat route answers in a new thread (see `adoptThread`).
  const [threadId, setThreadId] = useState<number | null>(initialThreadId);
  const activeThread = threads.find((t) => t.id === threadId) ?? null;

  // Follow the URL when it changes (Back/Forward, a link to `/coach?thread=N`
  // while Coach is open, or our own pushState landing). A bare `/coach` is a
  // blank new chat, as the app opens on one.
  // Adjusting state during render (not in an effect) keeps it to one pass.
  const [seenUrlThreadId, setSeenUrlThreadId] = useState(urlThreadId);
  if (seenUrlThreadId !== urlThreadId) {
    setSeenUrlThreadId(urlThreadId);
    setThreadId(urlThreadId);
  }

  // `/coach?thread=<missing or foreign id>` renders a blank chat instead
  // (no redirect); make the address bar say so.
  // Mount only: a later `router.refresh()` re-renders the URL's own thread.
  const mountRef = useRef({ requested: urlThreadId, rendered: initialThreadId });
  useEffect(() => {
    const { requested, rendered } = mountRef.current;
    if (requested !== rendered) writeThreadUrl(rendered, true);
  }, []);

  useEffect(() => watchThreads(setThreads), []);

  const selectThread = useCallback((id: number | null, replace = false) => {
    // Only `threadId` moves here. `seenUrlThreadId` tracks the URL itself:
    // Next applies the History API update in a later render, and comparing
    // against the URL's previous value (not our selection) is what keeps that
    // in-between render from snapping back to the old thread.
    setThreadId(id);
    writeThreadUrl(id, replace);
  }, []);

  const refreshThreads = useCallback(() => refreshThreadState(setThreads), []);

  // New chat is a blank page, as in the app. No thread is made until its
  // first question is sent, so an unused new chat leaves nothing behind.
  const handleCreateThread = useCallback(async () => {
    onNavigate();
    if (threadId !== null) selectThread(null);
  }, [onNavigate, selectThread, threadId]);

  // The first question of a blank chat was answered in a new thread: it
  // becomes this conversation, in place (no history entry: Back still leaves
  // Coach the way it came), and joins the list.
  const adoptThread = useCallback((id: number) => {
    setThreadId(id);
    writeThreadUrl(id, true);
    void refreshThreadState(setThreads);
  }, []);

  const handleSelectThread = useCallback(
    (id: number) => {
      onNavigate();
      if (id !== threadId) selectThread(id);
    },
    [onNavigate, selectThread, threadId]
  );

  const handleDeleteThread = useCallback(async (id: number) => {
    const deleted = await deleteThread(id);
    if (!deleted) return;
    // Drop cached `/coach?thread=N` payloads so going back can't resurrect the
    // deleted thread from the 30s client router cache.
    router.refresh();

    await refreshThreads();
    onNavigate();
    // Deleting the open conversation leaves a blank new chat, as in the app.
    if (id === threadId) selectThread(null, true);
  }, [onNavigate, refreshThreads, router, selectThread, threadId]);

  // The new title shows at once and goes back if the server refuses it. The
  // server keeps a title a person chose: a later automatic title never replaces it.
  const handleRenameThread = useCallback(async (id: number, title: string) => {
    const previous = threadsRef.current.find((t) => t.id === id)?.title ?? null;
    const setTitle = (next: string | null) =>
      setThreads((list) => list.map((t) => (t.id === id ? { ...t, title: next } : t)));
    setTitle(title);
    const saved = await renameThread(id, title);
    if (saved === null) {
      setTitle(previous);
      return false;
    }
    setTitle(saved);
    // Cached `/coach` payloads seed the list with the old title.
    router.refresh();
    return true;
  }, [router]);

  return {
    threads,
    threadId,
    activeThread,
    refreshThreads,
    handleCreateThread,
    handleSelectThread,
    handleDeleteThread,
    handleRenameThread,
    adoptThread,
  };
}
