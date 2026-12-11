import { act, renderHook, waitFor } from "@testing-library/react";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { useThreadList, type ThreadSummary } from "./useThreadList";

const router = vi.hoisted(() => ({
  push: vi.fn(),
  replace: vi.fn(),
  refresh: vi.fn(),
}));
// Like Next, `useSearchParams()` follows History API updates (jsdom applies
// pushState/replaceState to `location` synchronously).
vi.mock("next/navigation", () => ({
  useRouter: () => router,
  useSearchParams: () => new URLSearchParams(window.location.search),
}));

// Moves the address bar without going through the spies (Back/Forward, or a
// full load of a deep link).
function setUrl(path: string) {
  History.prototype.replaceState.call(window.history, null, "", path);
}

const initialThreads: ThreadSummary[] = [
  {
    id: 1,
    title: "Recovery",
    updated_at: "2026-05-01T12:00:00.000Z",
    message_count: 1,
    last_preview: "How is recovery?",
  },
  {
    id: 3,
    title: "Sleep",
    updated_at: "2026-04-30T12:00:00.000Z",
    message_count: 2,
    last_preview: "Sleep?",
  },
];

function renderThreads(initialThreadId: number | null = null) {
  const onNavigate = vi.fn();
  const view = renderHook(() =>
    useThreadList({ initialThreadId, initialThreads, onNavigate }),
  );
  return { ...view, onNavigate };
}

describe("useThreadList", () => {
  let pushState: ReturnType<typeof vi.spyOn>;
  let replaceState: ReturnType<typeof vi.spyOn>;

  beforeEach(() => {
    setUrl("/coach");
    router.push.mockReset();
    router.replace.mockReset();
    router.refresh.mockReset();
    pushState = vi.spyOn(window.history, "pushState");
    replaceState = vi.spyOn(window.history, "replaceState");
    vi.stubGlobal(
      "fetch",
      vi.fn(async (_input: RequestInfo | URL, init?: RequestInit) => {
        if (init?.method === "POST") return Response.json({ id: 2 });
        if (init?.method === "DELETE") return new Response(null, { status: 204 });
        return Response.json(initialThreads);
      }),
    );
  });

  afterEach(() => {
    pushState.mockRestore();
    replaceState.mockRestore();
  });

  it("opens bare /coach on a blank new chat and leaves its address alone", () => {
    const { result } = renderThreads();

    expect(result.current.threadId).toBeNull();
    expect(result.current.activeThread).toBeNull();
    expect(replaceState).not.toHaveBeenCalled();
  });

  it("selects a thread client-side: URL via the History API, no server navigation", () => {
    const { result, onNavigate } = renderThreads();

    act(() => result.current.handleSelectThread(3));

    expect(result.current.threadId).toBe(3);
    expect(result.current.activeThread?.title).toBe("Sleep");
    expect(pushState).toHaveBeenCalledWith(null, "", "/coach?thread=3");
    expect(router.push).not.toHaveBeenCalled();
    expect(router.replace).not.toHaveBeenCalled();
    expect(router.refresh).not.toHaveBeenCalled();
    expect(onNavigate).toHaveBeenCalledOnce();
  });

  it("doesn't snap back while Next has yet to apply the pushed URL", () => {
    const { result, rerender } = renderThreads();
    // Simulate the in-between render: our selection applied, URL not yet.
    pushState.mockImplementationOnce(() => undefined);

    act(() => result.current.handleSelectThread(3));
    rerender();

    expect(result.current.threadId).toBe(3);
  });

  it("follows Back/Forward through the URL's thread param", () => {
    const { result, rerender } = renderThreads();
    act(() => result.current.handleSelectThread(3));
    rerender();
    expect(result.current.threadId).toBe(3);

    // Back to the bare /coach entry: the blank new chat.
    setUrl("/coach");
    rerender();
    expect(result.current.threadId).toBeNull();

    // Forward again.
    setUrl("/coach?thread=3");
    rerender();
    expect(result.current.threadId).toBe(3);
    expect(router.push).not.toHaveBeenCalled();
  });

  it("keeps a deep link's thread and leaves a valid address alone", () => {
    setUrl("/coach?thread=3");
    const { result } = renderThreads(3);

    expect(result.current.threadId).toBe(3);
    expect(replaceState).not.toHaveBeenCalled();
  });

  it("opens a blank chat when a deep link's thread is gone, and says so in the address bar", () => {
    setUrl("/coach?thread=99");
    const { result } = renderThreads(null);

    expect(result.current.threadId).toBeNull();
    expect(replaceState).toHaveBeenCalledWith(null, "", "/coach");
  });

  it("opens New chat as a blank page without creating a thread", async () => {
    setUrl("/coach?thread=3");
    const { result, onNavigate } = renderThreads(3);

    await act(async () => {
      await result.current.handleCreateThread();
    });

    expect(fetch).not.toHaveBeenCalledWith("/api/threads", { method: "POST" });
    expect(onNavigate).toHaveBeenCalledOnce();
    expect(result.current.threadId).toBeNull();
    expect(pushState).toHaveBeenCalledWith(null, "", "/coach");
  });

  it("adopts the thread a blank chat's first question made, in place", async () => {
    const { result } = renderThreads();

    act(() => result.current.adoptThread(7));

    expect(result.current.threadId).toBe(7);
    expect(replaceState).toHaveBeenCalledWith(null, "", "/coach?thread=7");
    expect(pushState).not.toHaveBeenCalled();
    // The new conversation joins the list.
    await waitFor(() => expect(fetch).toHaveBeenCalledWith("/api/threads", { cache: "no-store" }));
  });

  it("leaves a blank chat when the open conversation is deleted", async () => {
    setUrl("/coach?thread=1");
    const { result } = renderThreads(1);

    await act(async () => {
      await result.current.handleDeleteThread(1);
    });

    expect(fetch).toHaveBeenCalledWith("/api/threads/1", { method: "DELETE" });
    expect(router.refresh).toHaveBeenCalledOnce();
    await waitFor(() => expect(result.current.threadId).toBeNull());
    expect(replaceState).toHaveBeenCalledWith(null, "", "/coach");
    expect(pushState).not.toHaveBeenCalled();
  });

  it("stays on the open conversation when another one is deleted", async () => {
    setUrl("/coach?thread=1");
    const { result } = renderThreads(1);

    await act(async () => {
      await result.current.handleDeleteThread(3);
    });

    expect(result.current.threadId).toBe(1);
    expect(replaceState).not.toHaveBeenCalled();
  });

  it("leaves the router cache alone when the delete request fails", async () => {
    vi.stubGlobal(
      "fetch",
      vi.fn(async (_input: RequestInfo | URL, init?: RequestInit) =>
        init?.method === "DELETE"
          ? new Response(null, { status: 500 })
          : Response.json(initialThreads),
      ),
    );
    const { result } = renderThreads();

    await act(async () => {
      await result.current.handleDeleteThread(1);
    });

    expect(router.refresh).not.toHaveBeenCalled();
  });
});
