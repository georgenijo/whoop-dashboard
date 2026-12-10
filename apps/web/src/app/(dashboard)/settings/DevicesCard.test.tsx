import { afterEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import type { ConnectedDevices } from "@/lib/db/connected-devices";
import { hrvMetricFor } from "@/lib/devices";

import DevicesCard from "./DevicesCard";

function devices(over: Partial<Record<string, Partial<ConnectedDevices["devices"][number]>>> = {}, main: ConnectedDevices["main_device"] = "whoop"): ConnectedDevices {
  const base: ConnectedDevices["devices"] = [
    { id: "whoop", label: "Whoop", connected: true, can_be_main: true, is_main: main === "whoop", last_data_date: "2026-12-08" },
    { id: "garmin", label: "Garmin", connected: false, can_be_main: false, is_main: false, last_data_date: null },
    { id: "apple_health", label: "Apple Health", connected: true, can_be_main: true, is_main: main === "apple_health", last_data_date: "2026-12-07" },
    { id: "oura", label: "Oura", connected: false, can_be_main: true, is_main: false, last_data_date: null },
  ];
  return {
    main_device: main,
    hrv_metric: hrvMetricFor(main),
    devices: base.map((d) => ({ ...d, ...(over[d.id] ?? {}) })),
  };
}

afterEach(() => {
  cleanup();
  vi.unstubAllGlobals();
});

describe("DevicesCard", () => {
  it("lists Whoop, Apple Health and Garmin with status, and never Oura", async () => {
    vi.stubGlobal("fetch", vi.fn(async () => Response.json(devices())));
    render(<DevicesCard garminEnabled />);
    await screen.findByTestId("device-whoop");
    expect(screen.queryByText("Oura")).toBeNull();
    expect(within(screen.getByTestId("device-whoop")).getByText("Connected")).toBeTruthy();
    expect(within(screen.getByTestId("device-whoop")).getByText("Last data Dec 8, 2026")).toBeTruthy();
    expect(within(screen.getByTestId("device-garmin")).getByText("Not connected")).toBeTruthy();
    expect(within(screen.getByTestId("device-garmin")).getByText("Enter API key")).toBeTruthy();
  });

  it("offers only connected main-capable devices as radios and PUTs the choice", async () => {
    const fetchMock = vi.fn(async (_url: string, init?: RequestInit) =>
      init?.method === "PUT" ? Response.json(devices({}, "apple_health")) : Response.json(devices()),
    );
    vi.stubGlobal("fetch", fetchMock);
    render(<DevicesCard garminEnabled={false} />);
    await screen.findByTestId("device-whoop");
    const radios = screen.getAllByRole("radio");
    expect(radios.map((r) => r.textContent)).toEqual(["Whoop", "Apple Health"]);
    expect(radios[0].getAttribute("aria-checked")).toBe("true");

    fireEvent.click(radios[1]);
    await waitFor(() =>
      expect(screen.getAllByRole("radio")[1].getAttribute("aria-checked")).toBe("true"),
    );
    expect(fetchMock).toHaveBeenCalledWith(
      "/api/me/devices",
      expect.objectContaining({ method: "PUT", body: JSON.stringify({ main_device: "apple_health" }) }),
    );
    expect(screen.queryByText("Enter API key")).toBeNull();
  });

  it("shows the API error and keeps the old main device when PUT is rejected", async () => {
    vi.stubGlobal(
      "fetch",
      vi.fn(async (_url: string, init?: RequestInit) =>
        init?.method === "PUT"
          ? Response.json({ error: "not_connected" }, { status: 409 })
          : Response.json(devices()),
      ),
    );
    render(<DevicesCard garminEnabled={false} />);
    await screen.findByTestId("device-whoop");
    fireEvent.click(screen.getAllByRole("radio")[1]);
    const alert = await screen.findByRole("alert");
    expect(alert.textContent).toContain("Connect that device");
    expect(screen.getAllByRole("radio")[0].getAttribute("aria-checked")).toBe("true");
  });

  it("a connected Garmin is a main-device choice and can be made main", async () => {
    const garminMain = devices({ garmin: { connected: true, can_be_main: true, last_data_date: "2026-12-08" } }, "garmin");
    const fetchMock = vi.fn(async (_url: string, init?: RequestInit) =>
      init?.method === "PUT"
        ? Response.json(garminMain)
        : Response.json(devices({ garmin: { connected: true, can_be_main: true } })),
    );
    vi.stubGlobal("fetch", fetchMock);
    render(<DevicesCard garminEnabled />);
    await screen.findByTestId("device-garmin");
    const radios = screen.getAllByRole("radio");
    expect(radios.map((r) => r.textContent)).toEqual(["Whoop", "Apple Health", "Garmin"]);
    expect(within(screen.getByTestId("device-garmin")).getByText("Manage key")).toBeTruthy();
    expect(screen.getByTestId("device-garmin").textContent).not.toContain("Never your main device");

    fireEvent.click(radios[2]);
    await waitFor(() => expect(screen.getAllByRole("radio")[2].getAttribute("aria-checked")).toBe("true"));
    expect(fetchMock).toHaveBeenCalledWith(
      "/api/me/devices",
      expect.objectContaining({ method: "PUT", body: JSON.stringify({ main_device: "garmin" }) }),
    );
  });

  it("an unconnected Garmin is not offered as a main device but can be connected with a key", async () => {
    vi.stubGlobal("fetch", vi.fn(async () => Response.json(devices({ garmin: { can_be_main: true } }))));
    render(<DevicesCard garminEnabled />);
    await screen.findByTestId("device-garmin");
    expect(screen.getAllByRole("radio").map((r) => r.textContent)).toEqual(["Whoop", "Apple Health"]);
    expect(within(screen.getByTestId("device-garmin")).getByText("Enter API key")).toBeTruthy();
  });

  it("shows a retry when the list cannot load", async () => {
    vi.stubGlobal("fetch", vi.fn(async () => new Response("{}", { status: 500 })));
    render(<DevicesCard garminEnabled={false} />);
    expect(await screen.findByText("Couldn't load your devices.")).toBeTruthy();
    expect(screen.getByRole("button", { name: "Retry" })).toBeTruthy();
  });

  it("offers Preview setup to the admin only", async () => {
    vi.stubGlobal("fetch", vi.fn(async () => Response.json(devices())));
    const { unmount } = render(<DevicesCard garminEnabled={false} isAdmin />);
    await screen.findByTestId("device-whoop");
    const link = within(screen.getByTestId("preview-setup")).getByRole("link", { name: "Preview setup" });
    expect(link.getAttribute("href")).toBe("/welcome?preview=1");
    unmount();
    render(<DevicesCard garminEnabled={false} />);
    await screen.findByTestId("device-whoop");
    expect(screen.queryByTestId("preview-setup")).toBeNull();
    expect(screen.queryByText("Preview setup")).toBeNull();
  });
});
