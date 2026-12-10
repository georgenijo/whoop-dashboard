import { afterEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";

import WelcomeClient, { GARMIN_KEY_URL } from "./WelcomeClient";

afterEach(() => {
  cleanup();
  vi.unstubAllGlobals();
  sessionStorage.clear();
});

type Call = { url: string; method: string; body: unknown };

/** Routes the three Garmin calls; everything else answers ok. */
function stubFetch(handlers: { connect?: () => Response; main?: () => Response } = {}) {
  const calls: Call[] = [];
  const fetchMock = vi.fn(async (url: string, init?: RequestInit) => {
    calls.push({
      url,
      method: init?.method ?? "GET",
      body: typeof init?.body === "string" ? JSON.parse(init.body) : undefined,
    });
    if (url === "/api/connectors/garmin") return handlers.connect?.() ?? Response.json({ status: "connected" });
    if (url === "/api/me/devices") return handlers.main?.() ?? Response.json({ main_device: "garmin" });
    return Response.json({ ok: true });
  });
  vi.stubGlobal("fetch", fetchMock);
  return { calls, fetchMock };
}

async function openGarminStep(props: { preview?: boolean; garminEnabled?: boolean } = {}) {
  render(
    <WelcomeClient
      initialStage="device"
      initialGoals={[]}
      multiDevice
      garminEnabled={props.garminEnabled ?? true}
      preview={props.preview}
    />,
  );
  fireEvent.click(screen.getByRole("button", { name: /Garmin/ }));
  await screen.findByText("Connect your Garmin");
}

const paste = (value: string) =>
  fireEvent.change(screen.getByLabelText("Garmin API key"), { target: { value } });

describe("WelcomeClient Garmin step", () => {
  it("offers Garmin as a third device only when the connector is on", () => {
    stubFetch();
    render(<WelcomeClient initialStage="device" initialGoals={[]} multiDevice garminEnabled />);
    expect(screen.getAllByRole("listitem")).toHaveLength(3);
    cleanup();
    render(<WelcomeClient initialStage="device" initialGoals={[]} multiDevice />);
    expect(screen.queryByRole("button", { name: /Garmin/ })).toBeNull();
  });

  it("explains how to get a key and links Garmin's own page", async () => {
    stubFetch();
    await openGarminStep();
    expect(screen.getByText(/personal API key/)).toBeTruthy();
    const link = screen.getByRole("link", { name: /Garmin.s API key page/ });
    expect(link.getAttribute("href")).toBe(GARMIN_KEY_URL);
    expect(GARMIN_KEY_URL).toBe("https://connect.garmin.com/app/settings/personalApiToken");
    expect(link.getAttribute("rel")).toContain("noopener");
  });

  it("the key field is masked and Connect waits for a key", async () => {
    stubFetch();
    await openGarminStep();
    expect(screen.getByLabelText("Garmin API key").getAttribute("type")).toBe("password");
    expect((screen.getByRole("button", { name: "Connect Garmin" }) as HTMLButtonElement).disabled).toBe(true);
  });

  it("connects with the pasted key, makes Garmin the main device and finishes onboarding", async () => {
    const { calls } = stubFetch();
    await openGarminStep();
    paste("  my-garmin-key  ");
    fireEvent.click(screen.getByRole("button", { name: "Connect Garmin" }));
    await waitFor(() => expect(calls.some((c) => c.url === "/api/me/onboarded")).toBe(true));
    const connect = calls.find((c) => c.url === "/api/connectors/garmin");
    expect(connect).toMatchObject({ method: "POST", body: { api_key: "my-garmin-key" } });
    const main = calls.find((c) => c.url === "/api/me/devices");
    expect(main).toMatchObject({ method: "PUT", body: { main_device: "garmin" } });
    // Connect first, then main, then the onboarded stamp.
    const order = calls.map((c) => c.url).filter((u) => u !== "/api/me/tz");
    expect(order).toEqual(["/api/connectors/garmin", "/api/me/devices", "/api/me/onboarded"]);
  });

  it("shows a bad key inline and neither sets a main device nor finishes", async () => {
    const { calls } = stubFetch({
      connect: () => Response.json({ error: "key_rejected" }, { status: 400 }),
    });
    await openGarminStep();
    paste("wrong");
    fireEvent.click(screen.getByRole("button", { name: "Connect Garmin" }));
    const alert = await screen.findByRole("alert");
    expect(alert.textContent).toContain("didn’t accept that key");
    expect(calls.some((c) => c.url === "/api/me/devices")).toBe(false);
    expect(calls.some((c) => c.url === "/api/me/onboarded")).toBe(false);
    // Still on the step, and the user can paste again.
    expect((screen.getByLabelText("Garmin API key") as HTMLInputElement).disabled).toBe(false);
  });

  it("says so when Garmin cannot be reached", async () => {
    stubFetch({ connect: () => Response.json({ error: "garmin_unreachable" }, { status: 502 }) });
    await openGarminStep();
    paste("k");
    fireEvent.click(screen.getByRole("button", { name: "Connect Garmin" }));
    expect((await screen.findByRole("alert")).textContent).toContain("Couldn’t reach Garmin");
  });

  it("a connected key that cannot become the main device says so and lets the user continue", async () => {
    const { calls } = stubFetch({ main: () => Response.json({ error: "not_connected" }, { status: 409 }) });
    await openGarminStep();
    paste("k");
    fireEvent.click(screen.getByRole("button", { name: "Connect Garmin" }));
    expect((await screen.findByRole("alert")).textContent).toContain("couldn’t be made your main device");
    fireEvent.click(screen.getByRole("button", { name: "Continue to dashboard" }));
    await waitFor(() => expect(calls.some((c) => c.url === "/api/me/onboarded")).toBe(true));
  });

  it("preview: any text advances and nothing is sent", async () => {
    const { fetchMock } = stubFetch();
    await openGarminStep({ preview: true });
    fireEvent.click(screen.getByRole("button", { name: "Connect Garmin" }));
    await screen.findByText(/Syncing your last 7 days/);
    await Promise.resolve();
    expect(fetchMock).not.toHaveBeenCalled();
  });
});
