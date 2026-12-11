import { cleanup, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { afterEach, describe, expect, it, vi } from "vitest";
import SettingsPage from "./page";

vi.mock("next/navigation", () => ({ useRouter: () => ({ refresh: vi.fn() }) }));

const fetchMock = vi.fn();
afterEach(() => { cleanup(); vi.unstubAllGlobals(); vi.resetAllMocks(); });

function setup(insightError: string | null, titleError: string | null) {
  vi.stubGlobal("fetch", fetchMock);
  fetchMock.mockImplementation(async (url: string, options?: RequestInit) => {
    if (url === "/api/insights/status") return { ok: true, json: async () => ({ errorClass: insightError, titleErrorClass: titleError }) };
    if (url === "/api/me/anthropic-key") return { ok: true, json: async () => ({
      ...(options?.method === "POST" ? { ok: true } : {}),
      present: options?.method === "POST", masked: null, source: "none", fallback_available: false,
    }) };
    return { ok: false };
  });
  render(<SettingsPage />);
}

// A 404 on /api/settings also raises the picker's load-failure alert, so more
// than one role="alert" element can be on the page. Select the
// background-generation notice among them by message text, and require that it
// really is a live-region alert (not merely text somewhere on the page).
async function findBackgroundAlert(message: RegExp): Promise<HTMLElement> {
  return waitFor(() => {
    const match = screen.getAllByRole("alert").find((el) => message.test(el.textContent ?? ""));
    if (!match) throw new Error(`no role="alert" element matching ${message}`);
    return match;
  });
}

describe("Settings background generation failures", () => {
  it("shows a single bad-key notice from title failures, even alongside an insight error", async () => {
    setup("provider_error", "bad_key");
    const notice = await findBackgroundAlert(/Anthropic rejected the current key/);
    expect(notice).toHaveAttribute("role", "alert");
    expect(notice).toHaveTextContent("Anthropic rejected the current key");
    expect(screen.getAllByText(/restore insights and conversation titles/)).toHaveLength(1);
    expect(fetchMock.mock.calls.filter(([url]) => url === "/api/insights/status")).toHaveLength(1);
  });
  it("clears the notice after a replacement key is verified", async () => {
    setup(null, "bad_key");
    await findBackgroundAlert(/Anthropic rejected the current key/);
    fireEvent.click(screen.getByRole("button", { name: /^Anthropic/ }));
    fireEvent.change(screen.getByLabelText("Personal Anthropic API key"), { target: { value: "sk-ant-replacement-fixture-key" } });
    fireEvent.click(within(screen.getByLabelText("Personal Anthropic API key").parentElement!).getByRole("button", { name: "Use this key" }));
    await waitFor(() => expect(screen.queryByText(/Anthropic rejected the current key/)).not.toBeInTheDocument());
  });
});

// Instructions opens in place, as the app's row opens its page.
function openInstructions() {
  fireEvent.click(screen.getByRole("button", { name: /^Instructions/ }));
}

describe("Settings load Retry and the instructions draft", () => {
  function setupWithSettings(settingsResponses: Array<() => { ok: boolean; json?: () => Promise<unknown> }>) {
    vi.stubGlobal("fetch", fetchMock);
    let settingsCalls = 0;
    fetchMock.mockImplementation(async (url: string, options?: RequestInit) => {
      if (url === "/api/settings" && options?.method !== "POST") {
        const next = settingsResponses[Math.min(settingsCalls, settingsResponses.length - 1)];
        settingsCalls += 1;
        return next();
      }
      return { ok: false };
    });
    render(<SettingsPage />);
  }
  const failed = () => ({ ok: false });
  const loaded = (system_prompt: string, model_pref: string) => () => ({
    ok: true,
    json: async () => ({ system_prompt, model_pref }),
  });

  it("keeps an edited instructions draft and its unsaved state when Retry succeeds", async () => {
    setupWithSettings([failed, loaded("server instructions", "anthropic:claude-opus-4-6")]);

    const retry = await within(await screen.findByTestId("model-load-error")).findByRole("button", { name: "Retry" });
    openInstructions();
    const textarea = screen.getByLabelText("Coach instructions") as HTMLTextAreaElement;
    expect(screen.getByLabelText("Coach model")).toBeDisabled();

    fireEvent.change(textarea, { target: { value: "my edited draft" } });
    expect(screen.getByText("Unsaved changes")).toBeInTheDocument();

    fireEvent.click(retry);

    // Recovery: the picker enables with the server's selection...
    await waitFor(() => expect(screen.getByLabelText("Coach model")).toBeEnabled());
    expect((screen.getByLabelText("Coach model") as HTMLSelectElement).value).toBe("anthropic:claude-opus-4-6");
    expect(screen.queryByTestId("model-load-error")).not.toBeInTheDocument();
    // ...but the draft was not overwritten and is still unsaved.
    expect(textarea.value).toBe("my edited draft");
    expect(screen.getByText("Unsaved changes")).toBeInTheDocument();
    expect(screen.getByRole("button", { name: "Save changes" })).toBeEnabled();
  });

  it("still populates instructions on the initial load and on Retry when nothing was edited", async () => {
    setupWithSettings([loaded("server instructions", "anthropic:claude-opus-4-6")]);
    await waitFor(() => expect(screen.getByLabelText("Coach model")).toBeEnabled());
    expect((screen.getByLabelText("Coach instructions") as HTMLTextAreaElement).value).toBe("server instructions");
    expect(screen.getByText("Saved")).toBeInTheDocument();
  });

  it("keeps just-saved instructions when an older Retry response resolves after the save", async () => {
    vi.stubGlobal("fetch", fetchMock);
    let resolveRetry: (value: { ok: boolean; json: () => Promise<unknown> }) => void = () => {};
    let settingsGets = 0;
    const posts: unknown[] = [];
    fetchMock.mockImplementation(async (url: string, options?: RequestInit) => {
      if (url !== "/api/settings") return { ok: false };
      if (options?.method === "POST") {
        const body = JSON.parse(String(options.body)) as { system_prompt: string };
        posts.push(body);
        return { ok: true, json: async () => ({ system_prompt: body.system_prompt }) };
      }
      settingsGets += 1;
      if (settingsGets === 1) return { ok: false };
      return new Promise((resolve) => { resolveRetry = resolve; });
    });
    render(<SettingsPage />);

    // 1. The initial load fails; 2. Retry is clicked and left in flight.
    fireEvent.click(await within(await screen.findByTestId("model-load-error")).findByRole("button", { name: "Retry" }));
    await waitFor(() => expect(settingsGets).toBe(2));
    openInstructions();

    // 3. Edit and Save while the Retry request is still pending; the save succeeds.
    const textarea = screen.getByLabelText("Coach instructions") as HTMLTextAreaElement;
    fireEvent.change(textarea, { target: { value: "just-saved instructions" } });
    fireEvent.click(screen.getByRole("button", { name: "Save changes" }));
    await waitFor(() => expect(screen.getByText("Saved")).toBeInTheDocument());
    expect(posts).toEqual([{ system_prompt: "just-saved instructions" }]);

    // 4. The Retry response, built from pre-save server state, arrives late.
    resolveRetry({
      ok: true,
      json: async () => ({ system_prompt: "older server instructions", model_pref: "anthropic:claude-opus-4-6" }),
    });

    // The model picker still recovers from that response...
    await waitFor(() => expect(screen.getByLabelText("Coach model")).toBeEnabled());
    expect((screen.getByLabelText("Coach model") as HTMLSelectElement).value).toBe("anthropic:claude-opus-4-6");
    expect(screen.queryByTestId("model-load-error")).not.toBeInTheDocument();
    // ...but the saved text stays displayed and the baseline still matches it.
    expect(textarea.value).toBe("just-saved instructions");
    expect(screen.getByText("Saved")).toBeInTheDocument();
    expect(screen.getByRole("button", { name: "Save changes" })).toBeDisabled();
  });

  it("adopts the server instructions on Retry when the draft was left untouched", async () => {
    setupWithSettings([failed, loaded("server instructions", "anthropic:claude-opus-4-6")]);
    fireEvent.click(await within(await screen.findByTestId("model-load-error")).findByRole("button", { name: "Retry" }));
    await waitFor(() => expect(screen.getByLabelText("Coach model")).toBeEnabled());
    expect((screen.getByLabelText("Coach instructions") as HTMLTextAreaElement).value).toBe("server instructions");
    expect(screen.getByText("Saved")).toBeInTheDocument();
  });
});

describe("Settings, grouped as in the app", () => {
  type Route = (init?: RequestInit) => unknown;
  function serve(overrides: Record<string, Route | null> = {}) {
    const routes: Record<string, Route | null> = {
      "/api/settings": (init) => init?.method === "POST"
        ? JSON.parse(String(init.body))
        : {
            account_email: "alex.rivera@icloud.com",
            system_prompt: "Keep answers short.",
            model_pref: "cursor:composer",
            distance_unit: "km",
          },
      "/api/me/anthropic-key": () => ({ present: false, masked: null, source: "none", fallback_available: false }),
      "/api/me/cursor-key": () => ({ present: true, masked: "key_…abcd", fallback_available: false }),
      "/api/me/anthropic-models": () => ({ status: "invalid_key", models: [] }),
      "/api/me/cursor-models": () => ({
        status: "ready",
        models: [{ id: "composer", display_name: "Composer", description: null }],
        recent_failure: { reason: "quota" },
      }),
      "/api/connectors/whoop": () => ({ last_sync_at: null }),
      ...overrides,
    };
    vi.stubGlobal("fetch", fetchMock);
    fetchMock.mockImplementation(async (url: string, init?: RequestInit) => {
      const route = routes[url];
      if (!route) return { ok: false, status: 500, json: async () => null };
      const body = route(init);
      return { ok: true, json: async () => body };
    });
    render(<SettingsPage />);
  }

  afterEach(() => {
    window.location.hash = "";
  });

  it("puts its groups in the app's order and names the account", async () => {
    serve();
    expect(await screen.findByText("a•••@icloud.com")).toBeInTheDocument();
    expect(screen.getByText("Signed in with Apple")).toBeInTheDocument();
    expect(screen.getAllByRole("heading", { level: 2 }).map((heading) => heading.textContent))
      .toEqual(["Data", "Preferences", "Coach", "Provider keys", "Account"]);
    expect(screen.queryByText("Line of best fit")).toBeNull();
    expect(screen.getByRole("button", { name: /^Instructions/ })).toHaveAccessibleDescription("“Keep answers short.”");
  });

  it("says each provider's state on its row, and marks the chosen model when its provider can't answer", async () => {
    serve();
    const anthropic = await screen.findByRole("button", { name: "Anthropic, Key rejected" });
    expect(anthropic).toHaveAttribute("aria-expanded", "false");
    expect(anthropic).toHaveAccessibleDescription("Anthropic rejected the key. Update it to use Anthropic models.");
    const cursor = await screen.findByRole("button", { name: "Cursor, Out of usage" });
    expect(cursor).toHaveAccessibleDescription("Your key key_…abcd");
    expect(await screen.findByRole("img", { name: "Cursor: Out of usage" })).toBeInTheDocument();

    fireEvent.click(cursor);
    expect(cursor).toHaveAttribute("aria-expanded", "true");
    expect(screen.getByRole("button", { name: "Remove key" })).toBeVisible();
  });

  it("opens the row a link points to", async () => {
    window.location.hash = "#coach-byok";
    serve();
    await waitFor(() => expect(screen.getByRole("button", { name: /^Anthropic/ })).toHaveAttribute("aria-expanded", "true"));
    expect(screen.getByLabelText("Personal Anthropic API key")).toBeVisible();
  });

  it("syncs in place and says what came of it", async () => {
    let fail = false;
    serve({ "/api/sync": () => (fail ? null : { ok: true, recovery: 2, sleep: 3, workouts: 7 }) });
    const sync = await screen.findByRole("button", { name: "Sync now" });
    expect(sync).toHaveAccessibleDescription("No sync yet");
    fireEvent.click(sync);
    await waitFor(() => expect(sync).toHaveAccessibleDescription(/^Today .+, 12 records updated$/));
    expect(fetchMock).toHaveBeenCalledWith("/api/sync", { method: "POST" });

    fail = true;
    fireEvent.click(sync);
    expect(await screen.findByText("Couldn’t sync")).toBeInTheDocument();
  });

  it("chooses the distance unit in place", async () => {
    serve();
    const miles = await screen.findByRole("radio", { name: "Miles" });
    await waitFor(() => expect(screen.getByRole("radio", { name: "Kilometers" })).toHaveAttribute("aria-checked", "true"));
    fireEvent.click(miles);
    await waitFor(() => expect(miles).toHaveAttribute("aria-checked", "true"));
    expect(fetchMock).toHaveBeenCalledWith("/api/settings", expect.objectContaining({
      method: "POST",
      body: JSON.stringify({ distance_unit: "mi" }),
    }));
  });

  it("asks before signing out, in the app's words", async () => {
    serve();
    const confirm = vi.fn(() => false);
    vi.stubGlobal("confirm", confirm);
    fireEvent.submit(screen.getByRole("button", { name: "Sign out" }).closest("form")!);
    expect(confirm).toHaveBeenCalledWith("Sign out of Coach?\n\nYou’ll need to sign in with Apple again to use Coach.");
  });
});
