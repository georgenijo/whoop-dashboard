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

describe("WelcomeClient preview mode", () => {
  function writes(fetchMock: ReturnType<typeof stubFetch>) {
    return fetchMock.mock.calls.map((c) => (c as unknown[])[0]);
  }

  it("opens on the device step with a visible note and makes no request", async () => {
    const fetchMock = stubFetch();
    render(<WelcomeClient initialStage="device" initialGoals={[]} multiDevice preview />);
    expect(screen.getByText("What do you wear?", { selector: "h1" })).toBeTruthy();
    expect(screen.getByTestId("preview-note").textContent).toContain("nothing is saved");
    // Let any mount effect run.
    await Promise.resolve();
    expect(fetchMock).not.toHaveBeenCalled();
  });

  it("walks Whoop -> connect -> sync without a request or a sign-in link", async () => {
    const fetchMock = stubFetch();
    render(<WelcomeClient initialStage="device" initialGoals={[]} multiDevice preview />);
    fireEvent.click(screen.getByRole("button", { name: /Whoop/ }));
    await screen.findByText("Connect your Whoop");
    // No link to /api/auth/login: the button only advances.
    expect(document.querySelector('a[href="/api/auth/login"]')).toBeNull();
    fireEvent.click(screen.getByRole("button", { name: "Connect Whoop" }));
    await screen.findByText(/Syncing your last 7 days/);
    await Promise.resolve();
    expect(writes(fetchMock)).toEqual([]);
    expect(sessionStorage.getItem("welcome:sync-fired")).toBeNull();
  });

  it("'I'll do this later' and Apple Health write nothing", async () => {
    const fetchMock = stubFetch();
    render(<WelcomeClient initialStage="device" initialGoals={[]} multiDevice preview />);
    fireEvent.click(screen.getByRole("button", { name: /Apple Watch/ }));
    await screen.findByText(/Connect Apple Health on your iPhone/);
    fireEvent.click(screen.getByRole("button", { name: "Continue to dashboard" }));
    await Promise.resolve();
    expect(writes(fetchMock)).toEqual([]);
  });

  it("the welcome step's Continue does not save goals in preview", async () => {
    const fetchMock = stubFetch();
    render(<WelcomeClient initialStage="welcome" initialGoals={[]} multiDevice preview />);
    fireEvent.click(screen.getByRole("button", { name: "Continue" }));
    await screen.findAllByText("What do you wear?");
    expect(writes(fetchMock)).toEqual([]);
  });

  it("the sync stage in preview does not onboard, sync or set a main device", async () => {
    const fetchMock = stubFetch();
    render(<WelcomeClient initialStage="sync" initialGoals={[]} multiDevice preview />);
    await Promise.resolve();
    expect(writes(fetchMock)).toEqual([]);
  });

  it("without preview there is no note", () => {
    stubFetch();
    render(<WelcomeClient initialStage="device" initialGoals={[]} multiDevice />);
    expect(screen.queryByTestId("preview-note")).toBeNull();
  });
});
