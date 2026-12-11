import { act, cleanup, fireEvent, render, screen } from "@testing-library/react";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { LoadFailurePage, LoadFailureView, MINIMUM_ATTEMPT_MS } from "./LoadFailure";

beforeEach(() => {
  vi.useFakeTimers();
});

afterEach(() => {
  cleanup();
  vi.useRealTimers();
});

describe("LoadFailureView", () => {
  it("says what is missing and what to do, as an alert, then offers Try Again", () => {
    render(<LoadFailureView failure="offline" subject="your plans" onRetry={vi.fn()} />);
    const alert = screen.getByRole("alert");
    expect(alert.textContent).toBe("Couldn’t load your plans.Check your connection and try again.");
    expect(screen.getByRole("button", { name: "Try Again" })).toBeTruthy();
  });

  it("offers nothing to press when the thing is gone, and says the page's sentence", () => {
    render(
      <LoadFailureView
        failure="notFound"
        subject="this conversation"
        missing="This conversation may have been deleted."
        onRetry={vi.fn()}
      />,
    );
    expect(screen.getByRole("alert").textContent).toContain("This conversation may have been deleted.");
    expect(screen.queryByRole("button")).toBeNull();
  });

  it("runs one attempt at a time, for at least its minimum, then announces the failure again", async () => {
    const onRetry = vi.fn(async () => {});
    render(<LoadFailureView failure="server" subject="your plans" onRetry={onRetry} />);
    const firstAlert = screen.getByRole("alert");

    fireEvent.click(screen.getByRole("button", { name: "Try Again" }));
    const running = screen.getByRole("button", { name: "Trying Again…" });
    expect(running.getAttribute("aria-busy")).toBe("true");
    expect(running.getAttribute("aria-disabled")).toBe("true");

    // A second press while it runs does nothing.
    fireEvent.click(running);
    expect(onRetry).toHaveBeenCalledTimes(1);

    // It failed at once, but still reads as running until the minimum passes.
    await act(async () => {
      await vi.advanceTimersByTimeAsync(MINIMUM_ATTEMPT_MS - 50);
    });
    expect(screen.getByRole("button", { name: "Trying Again…" })).toBeTruthy();

    await act(async () => {
      await vi.advanceTimersByTimeAsync(50);
    });
    expect(screen.getByRole("button", { name: "Try Again" }).getAttribute("aria-busy")).toBeNull();
    // A new alert node: screen readers hear the sentence again.
    const secondAlert = screen.getByRole("alert");
    expect(secondAlert).not.toBe(firstAlert);
    expect(secondAlert.textContent).toContain("Couldn’t load your plans.");
  });

  it("waits for a slow attempt to finish before it can be pressed again", async () => {
    let finish!: () => void;
    const onRetry = vi.fn(() => new Promise<void>((resolve) => (finish = resolve)));
    render(<LoadFailureView failure="timeout" subject="your activity" onRetry={onRetry} />);

    fireEvent.click(screen.getByRole("button", { name: "Try Again" }));
    await act(async () => {
      await vi.advanceTimersByTimeAsync(MINIMUM_ATTEMPT_MS * 3);
    });
    expect(screen.getByRole("button", { name: "Trying Again…" })).toBeTruthy();

    await act(async () => {
      finish();
      await vi.advanceTimersByTimeAsync(0);
    });
    expect(screen.getByRole("button", { name: "Try Again" })).toBeTruthy();
  });

  it("treats an attempt that throws as one that failed", async () => {
    render(
      <LoadFailureView
        failure="server"
        subject="your plans"
        onRetry={() => Promise.reject(new Error("still down"))}
      />,
    );
    fireEvent.click(screen.getByRole("button", { name: "Try Again" }));
    await act(async () => {
      await vi.advanceTimersByTimeAsync(MINIMUM_ATTEMPT_MS);
    });
    expect(screen.getByRole("button", { name: "Try Again" })).toBeTruthy();
  });

  it("says nothing more once it is gone (the retry worked)", async () => {
    const error = vi.spyOn(console, "error").mockImplementation(() => {});
    const { unmount } = render(<LoadFailureView failure="server" subject="x" onRetry={async () => {}} />);
    fireEvent.click(screen.getByRole("button", { name: "Try Again" }));
    unmount();
    await act(async () => {
      await vi.advanceTimersByTimeAsync(MINIMUM_ATTEMPT_MS);
    });
    expect(error).not.toHaveBeenCalled();
    error.mockRestore();
  });
});

describe("LoadFailurePage", () => {
  it("draws the page's title over the failure when the page draws its own", () => {
    render(<LoadFailurePage title="Plans" failure="server" subject="your plans" onRetry={vi.fn()} />);
    expect(screen.getByRole("heading", { level: 1, name: "Plans" })).toBeTruthy();
    expect(screen.getByRole("alert").textContent).toContain("Couldn’t load your plans.");
  });

  it("leaves the title to the shell when it has none", () => {
    render(<LoadFailurePage title={null} failure="server" subject="your settings" onRetry={vi.fn()} />);
    expect(screen.queryByRole("heading")).toBeNull();
  });
});
