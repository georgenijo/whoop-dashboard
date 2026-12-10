import { afterEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import GarminConnectCard from "./GarminConnectCard";

afterEach(() => {
  cleanup();
  vi.unstubAllGlobals();
});

type Handler = (url: string, init?: RequestInit) => Response | Promise<Response>;

function stubFetch(handler: Handler) {
  const fn = vi.fn(async (url: string, init?: RequestInit) => handler(url, init));
  vi.stubGlobal("fetch", fn);
  return fn;
}

const status = (s: string, mfa = false) => Response.json({ provider: "garmin_connect", status: s, mfa_pending: mfa });

describe("GarminConnectCard", () => {
  it("explains the sign-in and that the password is not stored", async () => {
    stubFetch(() => status("disconnected"));
    render(<GarminConnectCard />);
    await screen.findByText("Not connected");
    expect(screen.getByRole("heading", { name: "Garmin Connect (workouts to your watch)" })).toBeTruthy();
    expect(screen.getByText(/never stored/)).toBeTruthy();
    expect(screen.getByLabelText("Garmin Connect email")).toBeTruthy();
  });

  it("signs in, clears the password from the field, and shows connected", async () => {
    let connected = false;
    const fetchMock = stubFetch((url, init) => {
      if (init?.method === "POST") {
        connected = true;
        return Response.json({ provider: "garmin_connect", status: "connected", mfa_pending: false });
      }
      return status(connected ? "connected" : "disconnected");
    });
    render(<GarminConnectCard />);
    await screen.findByText("Not connected");
    fireEvent.change(screen.getByLabelText("Garmin Connect email"), { target: { value: "runner@example.test" } });
    fireEvent.change(screen.getByLabelText("Garmin Connect password"), { target: { value: "hunter2-hunter2" } });
    fireEvent.click(screen.getByRole("button", { name: "Connect" }));
    await screen.findByText("Connected");
    const post = fetchMock.mock.calls.find(([, init]) => init?.method === "POST")!;
    expect(post[0]).toBe("/api/connectors/garmin-connect");
    expect(JSON.parse(String(post[1]?.body))).toEqual({ email: "runner@example.test", password: "hunter2-hunter2" });
    // The form is gone once connected, and nothing on screen holds the password.
    expect(document.body.textContent).not.toContain("hunter2-hunter2");
    expect(screen.queryByLabelText("Garmin Connect password")).toBeNull();
  });

  it("asks for the one-time code when Garmin wants one, then submits it", async () => {
    let step: "start" | "mfa" | "done" = "start";
    const fetchMock = stubFetch((url, init) => {
      if (url.endsWith("/mfa")) {
        step = "done";
        return Response.json({ provider: "garmin_connect", status: "connected", mfa_pending: false });
      }
      if (init?.method === "POST") {
        step = "mfa";
        return Response.json({ provider: "garmin_connect", status: "needs_mfa", mfa_pending: true });
      }
      return status(step === "done" ? "connected" : "disconnected", step === "mfa");
    });
    render(<GarminConnectCard />);
    await screen.findByText("Not connected");
    fireEvent.change(screen.getByLabelText("Garmin Connect email"), { target: { value: "runner@example.test" } });
    fireEvent.change(screen.getByLabelText("Garmin Connect password"), { target: { value: "pw-pw-pw-pw" } });
    fireEvent.click(screen.getByRole("button", { name: "Connect" }));
    const code = await screen.findByLabelText("Garmin one-time code");
    fireEvent.change(code, { target: { value: "246810" } });
    fireEvent.click(screen.getByRole("button", { name: "Verify" }));
    await screen.findByText("Connected");
    const mfaCall = fetchMock.mock.calls.find(([url]) => String(url).endsWith("/mfa"))!;
    expect(JSON.parse(String(mfaCall[1]?.body))).toEqual({ code: "246810" });
    expect(JSON.stringify(mfaCall[1]?.body)).not.toContain("pw-pw-pw-pw");
  });

  it("shows a plain message when Garmin rejects the sign-in", async () => {
    stubFetch((url, init) =>
      init?.method === "POST"
        ? Response.json({ error: "invalid_credentials", message: "x" }, { status: 400 })
        : status("disconnected"),
    );
    render(<GarminConnectCard />);
    await screen.findByText("Not connected");
    fireEvent.change(screen.getByLabelText("Garmin Connect email"), { target: { value: "a@example.test" } });
    fireEvent.change(screen.getByLabelText("Garmin Connect password"), { target: { value: "wrong" } });
    fireEvent.click(screen.getByRole("button", { name: "Connect" }));
    await screen.findByText("Garmin didn't accept that email and password.");
    expect((screen.getByLabelText("Garmin Connect password") as HTMLInputElement).value).toBe("");
  });

  it("offers Reconnect Garmin Connect when the saved sign-in is dead", async () => {
    stubFetch(() => status("needs_reconnect"));
    render(<GarminConnectCard />);
    await screen.findByText("Reconnect needed");
    expect(screen.getByRole("button", { name: "Reconnect Garmin Connect" })).toBeTruthy();
    expect(screen.getByRole("button", { name: "Disconnect" })).toBeTruthy();
  });

  it("disconnects after a confirmation", async () => {
    let gone = false;
    const fetchMock = stubFetch((url, init) => {
      if (init?.method === "DELETE") {
        gone = true;
        return Response.json({ ok: true, removed: 1 });
      }
      return status(gone ? "disconnected" : "connected");
    });
    vi.stubGlobal("confirm", () => true);
    window.confirm = () => true;
    render(<GarminConnectCard />);
    await screen.findByText("Connected");
    fireEvent.click(screen.getByRole("button", { name: "Disconnect" }));
    await waitFor(() => expect(fetchMock.mock.calls.some(([, init]) => init?.method === "DELETE")).toBe(true));
    await screen.findByText("Not connected");
  });
});
