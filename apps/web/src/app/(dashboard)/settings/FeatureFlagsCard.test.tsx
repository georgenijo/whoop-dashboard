import { afterEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import type { FeatureFlagState } from "@/lib/feature-flags";

const refresh = vi.fn();
vi.mock("next/navigation", () => ({ useRouter: () => ({ refresh }) }));

import FeatureFlagsCard from "./FeatureFlagsCard";

function flag(over: Partial<FeatureFlagState>): FeatureFlagState {
  return {
    key: "TRAINING_LOAD",
    label: "Training load",
    description: "The /load page.",
    group: "page",
    enabled: false,
    source: "env",
    env_default: false,
    override: null,
    ...over,
  };
}

afterEach(() => {
  cleanup();
  vi.unstubAllGlobals();
  refresh.mockReset();
});

describe("FeatureFlagsCard", () => {
  it("turning a flag on posts an 'on' override and shows it as an override", async () => {
    const fetchMock = vi.fn(async () =>
      Response.json({ flag: flag({ enabled: true, source: "override", override: true }) }),
    );
    vi.stubGlobal("fetch", fetchMock);
    render(<FeatureFlagsCard initialFlags={[flag({})]} />);
    expect(screen.getByTestId("flag-source-TRAINING_LOAD").textContent).toBe("Env default");

    fireEvent.click(screen.getByRole("switch", { name: "Toggle Training load" }));
    await waitFor(() => expect(screen.getByTestId("flag-source-TRAINING_LOAD").textContent).toBe("Override"));
    expect(fetchMock).toHaveBeenCalledWith("/api/feature-flags", expect.objectContaining({
      method: "POST",
      body: JSON.stringify({ key: "TRAINING_LOAD", override: "on" }),
    }));
    expect(screen.getByRole("switch", { name: "Toggle Training load" }).getAttribute("aria-checked")).toBe("true");
    expect(refresh).toHaveBeenCalled();
  });

  it("reset posts 'default' and returns to the env value", async () => {
    const fetchMock = vi.fn(async () => Response.json({ flag: flag({ enabled: true, env_default: true }) }));
    vi.stubGlobal("fetch", fetchMock);
    render(
      <FeatureFlagsCard
        initialFlags={[flag({ enabled: false, source: "override", override: false, env_default: true })]}
      />,
    );
    fireEvent.click(screen.getByRole("button", { name: "Reset Training load to its default (on)" }));
    await waitFor(() => expect(screen.queryByRole("button", { name: /^Reset/ })).toBeNull());
    expect(fetchMock).toHaveBeenCalledWith("/api/feature-flags", expect.objectContaining({
      body: JSON.stringify({ key: "TRAINING_LOAD", override: "default" }),
    }));
    expect(screen.getByTestId("flag-source-TRAINING_LOAD").textContent).toBe("Env default");
  });

  it("keeps the old state and shows an error when the write fails", async () => {
    vi.stubGlobal("fetch", vi.fn(async () => new Response("no", { status: 404 })));
    render(<FeatureFlagsCard initialFlags={[flag({})]} />);
    fireEvent.click(screen.getByRole("switch", { name: "Toggle Training load" }));
    await waitFor(() => expect(screen.getByRole("alert")).toBeTruthy());
    expect(screen.getByRole("switch", { name: "Toggle Training load" }).getAttribute("aria-checked")).toBe("false");
    expect(refresh).not.toHaveBeenCalled();
  });

  it("adopts refreshed server props while staying mounted", () => {
    const { rerender } = render(
      <FeatureFlagsCard initialFlags={[flag({}), flag({ key: "WEEKLY_REVIEW", label: "Weekly review" })]} />,
    );
    expect(screen.getByRole("switch", { name: "Toggle Weekly review" }).getAttribute("aria-checked")).toBe("false");
    rerender(
      <FeatureFlagsCard
        initialFlags={[
          flag({}),
          flag({ key: "WEEKLY_REVIEW", label: "Weekly review", enabled: true, source: "override", override: true }),
        ]}
      />,
    );
    expect(screen.getByRole("switch", { name: "Toggle Weekly review" }).getAttribute("aria-checked")).toBe("true");
    expect(screen.getByTestId("flag-source-WEEKLY_REVIEW").textContent).toBe("Override");
  });
});
