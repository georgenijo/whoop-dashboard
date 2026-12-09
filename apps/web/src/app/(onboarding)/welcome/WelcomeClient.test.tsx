import { afterEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";

import WelcomeClient from "./WelcomeClient";

afterEach(() => {
  cleanup();
  vi.unstubAllGlobals();
  sessionStorage.clear();
});

function stubFetch() {
  const fetchMock = vi.fn(async () => Response.json({ ok: true }));
  vi.stubGlobal("fetch", fetchMock);
  return fetchMock;
}

describe("WelcomeClient device step", () => {
  it("flag off: Continue goes straight to the Whoop connect step", async () => {
    stubFetch();
    render(<WelcomeClient initialStage="welcome" initialGoals={[]} />);
    fireEvent.click(screen.getByRole("button", { name: "Continue" }));
    expect(await screen.findByText("Connect your Whoop")).toBeTruthy();
    expect(screen.queryByText("What do you wear?")).toBeNull();
  });

  it("flag on: asks what you wear; Whoop continues into the Whoop connect step", async () => {
    stubFetch();
    render(<WelcomeClient initialStage="welcome" initialGoals={[]} multiDevice />);
    fireEvent.click(screen.getByRole("button", { name: "Continue" }));
    await screen.findAllByText("What do you wear?");
    fireEvent.click(screen.getByRole("button", { name: /Whoop/ }));
    expect(await screen.findByText("Connect your Whoop")).toBeTruthy();
  });

  it("flag on: Apple Health explains it connects from the iPhone and finishes onboarding", async () => {
    const fetchMock = stubFetch();
    render(<WelcomeClient initialStage="welcome" initialGoals={[]} multiDevice />);
    fireEvent.click(screen.getByRole("button", { name: "Continue" }));
    await screen.findAllByText("What do you wear?");
    fireEvent.click(screen.getByRole("button", { name: /Apple Watch/ }));
    expect(await screen.findByText(/Connect Apple Health on your iPhone/)).toBeTruthy();
    expect(screen.getByText(/can only be read from the iPhone/)).toBeTruthy();
    // jsdom cannot navigate; the onboarded stamp is the observable effect.
    fireEvent.click(screen.getByRole("button", { name: "Continue to dashboard" }));
    await waitFor(() =>
      expect(fetchMock).toHaveBeenCalledWith("/api/me/onboarded", { method: "POST" }),
    );
  });

  it("flag on: 'I'll do this later' is offered on the device step", async () => {
    stubFetch();
    render(<WelcomeClient initialStage="welcome" initialGoals={[]} multiDevice />);
    fireEvent.click(screen.getByRole("button", { name: "Continue" }));
    await screen.findAllByText("What do you wear?");
    expect(screen.getByRole("button", { name: /I.ll do this later/ })).toBeTruthy();
  });

  it("flag on: finishing the Whoop sync sets Whoop as the main device", async () => {
    const fetchMock = stubFetch();
    render(<WelcomeClient initialStage="sync" initialGoals={[]} multiDevice />);
    await waitFor(() =>
      expect(fetchMock).toHaveBeenCalledWith(
        "/api/me/devices",
        expect.objectContaining({ method: "PUT", body: JSON.stringify({ main_device: "whoop" }) }),
      ),
    );
  });

  it("flag off: finishing the Whoop sync does not touch /api/me/devices", async () => {
    const fetchMock = stubFetch();
    render(<WelcomeClient initialStage="sync" initialGoals={[]} />);
    await waitFor(() =>
      expect(fetchMock).toHaveBeenCalledWith("/api/me/onboarded", { method: "POST" }),
    );
    expect(fetchMock.mock.calls.some((c) => (c as unknown[])[0] === "/api/me/devices")).toBe(false);
  });
});
