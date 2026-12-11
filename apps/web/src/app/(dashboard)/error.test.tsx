import { act, cleanup, fireEvent, render, screen } from "@testing-library/react";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

const nav = vi.hoisted(() => ({ pathname: "/plans" }));
const clog = vi.hoisted(() => ({ error: vi.fn() }));

vi.mock("next/navigation", () => ({ usePathname: () => nav.pathname }));
vi.mock("@/lib/clog", () => ({ clog }));

import DashboardError from "./error";
import ErrorBoundary from "@/components/ErrorBoundary";

function failure(message = "boom", digest?: string) {
  return Object.assign(new Error(message), digest ? { digest } : {});
}

beforeEach(() => {
  nav.pathname = "/plans";
  clog.error.mockReset();
  vi.useFakeTimers();
});

afterEach(() => {
  cleanup();
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

describe("the dashboard's error page", () => {
  it("names the page that failed, as the app does, and never shows the error's text", () => {
    render(<DashboardError error={failure("SQLITE_BUSY: database is locked")} unstable_retry={vi.fn()} />);
    expect(screen.getByRole("heading", { level: 1, name: "Plans" })).toBeTruthy();
    const alert = screen.getByRole("alert");
    expect(alert.textContent).toContain("Couldn’t load your plans.");
    expect(alert.textContent).toContain("Coach isn’t answering.");
    expect(document.body.textContent).not.toContain("SQLITE_BUSY");
  });

  it("asks to check the connection when the browser is offline", () => {
    vi.stubGlobal("navigator", { ...navigator, onLine: false });
    nav.pathname = "/";
    render(<DashboardError error={failure()} unstable_retry={vi.fn()} />);
    expect(screen.getByRole("heading", { level: 1, name: "Today" })).toBeTruthy();
    expect(screen.getByRole("alert").textContent).toBe(
      "Couldn’t load today’s readings.Check your connection and try again.",
    );
  });

  it("leaves the title to the shell on a page whose title it draws", () => {
    nav.pathname = "/settings";
    render(<DashboardError error={failure()} unstable_retry={vi.fn()} />);
    expect(screen.queryByRole("heading", { level: 1 })).toBeNull();
    expect(screen.getByRole("alert").textContent).toContain("Couldn’t load your settings.");
  });

  it("tries the page again with Next's retry", async () => {
    const unstable_retry = vi.fn();
    render(<DashboardError error={failure()} unstable_retry={unstable_retry} />);
    fireEvent.click(screen.getByRole("button", { name: "Try Again" }));
    expect(unstable_retry).toHaveBeenCalledTimes(1);
    expect(screen.getByRole("button", { name: "Trying Again…" })).toBeTruthy();
    await act(async () => {
      await vi.advanceTimersByTimeAsync(600);
    });
  });

  it("sends the error to the client log, with its digest", () => {
    render(<DashboardError error={failure("An error occurred", "12345")} unstable_retry={vi.fn()} />);
    expect(clog.error).toHaveBeenCalledWith("An error occurred", expect.objectContaining({ digest: "12345" }));
  });
});

describe("the layout's last-resort boundary", () => {
  function Throws(): never {
    throw new Error("render failed");
  }

  it("shows the same failure page, and logs what broke", () => {
    const error = vi.spyOn(console, "error").mockImplementation(() => {});
    nav.pathname = "/activity";
    render(
      <ErrorBoundary>
        <Throws />
      </ErrorBoundary>,
    );
    expect(screen.getByRole("heading", { level: 1, name: "Activity" })).toBeTruthy();
    expect(screen.getByRole("alert").textContent).toContain("Couldn’t load your activity.");
    expect(document.body.textContent).not.toContain("render failed");
    expect(clog.error).toHaveBeenCalledWith("render failed", expect.any(Object));
    error.mockRestore();
  });
});
