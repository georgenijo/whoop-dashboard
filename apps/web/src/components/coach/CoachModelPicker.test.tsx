import {
  act,
  cleanup,
  fireEvent,
  render,
  screen,
  waitFor,
  within,
} from "@testing-library/react";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import CoachModelPicker from "./CoachModelPicker";
import SettingsPage from "@/app/(dashboard)/settings/page";

const router = vi.hoisted(() => ({ refresh: vi.fn() }));

vi.mock("next/navigation", () => ({
  useRouter: () => router,
}));

const fetchMock = vi.fn();

const cursorCatalogMock = vi.fn();
const anthropicCatalogMock = vi.fn();
const chatGPTCatalogMock = vi.fn();
const settingsMock = vi.fn();

beforeEach(() => {
  vi.resetAllMocks();
  cursorCatalogMock.mockImplementation(catalogResponse);
  anthropicCatalogMock.mockImplementation(anthropicResponse);
  chatGPTCatalogMock.mockImplementation(() => new Response(null, { status: 404 }));
  settingsMock.mockImplementation((_url, init) => {
    const body = JSON.parse(init.body);
    const response = Response.json(body.cursor_model_params ? {
      cursor_model_params: { [body.cursor_model_params.model_id]: body.cursor_model_params.params },
    } : body);
    // Keep Saving observable so final-state assertions cannot pass merely
    // because the request started or the optimistic accessible name changed.
    return new Promise<Response>((resolve) => setTimeout(() => resolve(response), 25));
  });
  fetchMock.mockImplementation((url, init) => {
    if (url === "/api/me/cursor-models") return cursorCatalogMock(url, init);
    if (url === "/api/me/anthropic-models") return anthropicCatalogMock(url, init);
    if (url === "/api/me/chatgpt-models") return chatGPTCatalogMock(url, init);
    if (url === "/api/settings") return settingsMock(url, init);
    throw new Error(`Unexpected fetch: ${url}`);
  });
  vi.stubGlobal("fetch", fetchMock);
});

afterEach(() => {
  cleanup();
  vi.unstubAllGlobals();
});

function anthropicResponse() {
  return Response.json({
    status: "ready",
    models: [
      { id: "claude-sonnet-4-6", display_name: "Claude Sonnet 4.6", thinking: "adaptive", efforts: ["off", "low", "medium", "high"], max_tokens: 64000 },
      { id: "claude-opus-live", display_name: "Claude Opus Live", thinking: "adaptive", efforts: ["off", "high", "xhigh", "max"], max_tokens: 64000 },
      { id: "claude-legacy", display_name: "Claude Legacy", thinking: "none", efforts: ["off"], max_tokens: 4096 },
      { id: "claude-thinking", display_name: "Claude Thinking", thinking: "enabled", efforts: ["off", "medium", "high"], max_tokens: 64000 },
    ],
  });
}

function catalogResponse() {
  return Response.json({
    status: "ready",
    models: [
      {
        id: "gpt-5.5-high",
        display_name: "GPT-5.5 High",
        description: "Deep reasoning for complex questions.",
        parameters: [
          {
            id: "effort",
            display_name: "Reasoning",
            values: [
              { value: "medium", display_name: "Medium" },
              { value: "high", display_name: "High" },
            ],
          },
        ],
        variants: [
          {
            params: [{ id: "effort", value: "medium" }],
            display_name: "Medium",
            description: null,
            is_default: true,
          },
        ],
      },
    ],
  });
}

function chatGPTResponse() {
  return Response.json({
    status: "ready",
    models: [{ id: "gpt-plan-live", display_name: "GPT Plan Live" }],
  });
}

function booleanReasoningCatalogResponse() {
  return Response.json({
    status: "ready",
    models: [
      {
        id: "claude-opus-5",
        display_name: "Opus 5",
        description: null,
        parameters: [
          {
            id: "thinking",
            display_name: "Reasoning",
            values: [
              { value: "true", display_name: null },
              { value: "false", display_name: null },
            ],
          },
        ],
        variants: [
          {
            params: [{ id: "thinking", value: "true" }],
            display_name: "Reasoning",
            description: null,
            is_default: true,
          },
        ],
      },
    ],
  });
}

function renderPicker(
  overrides: Partial<Parameters<typeof CoachModelPicker>[0]> = {},
) {
  const onSavingChange = vi.fn();
  render(
    <CoachModelPicker
      initialModelPref="anthropic:claude-sonnet-4-6"
      initialCoachEffort="high"
      disabled={false}
      onSavingChange={onSavingChange}
      {...overrides}
    />,
  );
  return { onSavingChange };
}

function openPicker() {
  fireEvent.click(
    screen.getByRole("button", {
      name: /Coach model:/,
    }),
  );
}

/** Queries in the page in view: the others carry a copy of the foot, out of sight. */
function listedPage() {
  return within(document.querySelector<HTMLElement>('.coach-model-page[data-listed="true"]')!);
}

async function expectSavedModel(name: string) {
  await waitFor(() => expect(screen.getByRole("button", { name })).toBeEnabled());
}

describe("CoachModelPicker", () => {
  it("shows the chosen model's maker mark on the button, and its name when it has none", async () => {
    renderPicker();
    const trigger = screen.getByRole("button", { name: /Coach model:/ });
    expect(trigger.querySelector('svg[data-logo="claude"]')).not.toBeNull();
    expect(trigger).not.toHaveTextContent("Sonnet");
    cleanup();

    renderPicker({ initialModelPref: "cursor:missing-model" });
    await screen.findByRole("button", { name: "Coach model: missing-model" });
    expect(screen.getByRole("button", { name: /Coach model:/ })).toHaveTextContent("missing-model");
  });

  it("lists the chosen model's provider under one provider control, the others laid out out of sight", async () => {
    renderPicker();
    openPicker();
    const control = screen.getByRole("radiogroup", { name: "Provider" });
    expect(within(control).getAllByRole("radio").map((radio) => radio.textContent)).toEqual(["Anthropic", "Cursor"]);
    expect(within(control).getByRole("radio", { name: "Anthropic" })).toHaveAttribute("aria-checked", "true");
    await screen.findByRole("button", { name: "Select Claude Opus Live" });
    expect(screen.queryByRole("group", { name: "Cursor models" })).toBeNull();
    expect(screen.queryByRole("button", { name: "Select GPT-5.5 High" })).toBeNull();
    // Both lists stay in the menu, so it is as tall as the taller one.
    expect(document.querySelectorAll(".coach-model-page")).toHaveLength(2);

    fireEvent.click(within(control).getByRole("radio", { name: "Cursor" }));
    expect(screen.getByRole("button", { name: "Select GPT-5.5 High" })).toBeEnabled();
    expect(screen.queryByRole("group", { name: "Anthropic models" })).toBeNull();
    // Looking at another provider changes nothing.
    expect(settingsMock).not.toHaveBeenCalled();
    expect(screen.getByRole("button", { name: "Select GPT-5.5 High" })).toHaveAttribute("aria-pressed", "false");
  });

  it("moves between providers with the arrow keys", async () => {
    renderPicker();
    openPicker();
    const anthropic = screen.getByRole("radio", { name: "Anthropic" });
    const cursor = screen.getByRole("radio", { name: "Cursor" });
    expect(anthropic).toHaveAttribute("tabindex", "0");
    expect(cursor).toHaveAttribute("tabindex", "-1");
    anthropic.focus();
    fireEvent.keyDown(anthropic, { key: "ArrowRight" });
    expect(cursor).toHaveFocus();
    fireEvent.keyDown(cursor, { key: "ArrowRight" });
    expect(anthropic).toHaveFocus();
  });

  it("switches to a ChatGPT plan model and back to another provider, with the menu open", async () => {
    chatGPTCatalogMock.mockImplementation(chatGPTResponse);
    renderPicker();
    openPicker();
    fireEvent.click(await screen.findByRole("radio", { name: "ChatGPT" }));
    const chatGPT = screen.getByRole("group", { name: "ChatGPT models" });
    fireEvent.click(within(chatGPT).getByRole("button", { name: "Select GPT Plan Live" }));
    await expectSavedModel("Coach model: GPT Plan Live; ChatGPT plan");
    expect(settingsMock).toHaveBeenLastCalledWith("/api/settings", expect.objectContaining({
      method: "POST",
      body: JSON.stringify({ model_pref: "chatgpt:gpt-plan-live" }),
    }));
    expect(screen.getByRole("button", { name: "Coach model: GPT Plan Live; ChatGPT plan" })
      .querySelector('svg[data-logo="openai"]')).not.toBeNull();
    expect(listedPage().getByText("GPT Plan Live has no reasoning setting.")).toBeVisible();

    fireEvent.click(screen.getByRole("radio", { name: "Cursor" }));
    fireEvent.click(screen.getByRole("button", { name: "Select GPT-5.5 High" }));
    await expectSavedModel("Coach model: GPT-5.5 High; effort medium");
    expect(settingsMock).toHaveBeenLastCalledWith("/api/settings", expect.objectContaining({
      body: JSON.stringify({ model_pref: "cursor:gpt-5.5-high" }),
    }));
  });

  it.each([
    { label: "unconfigured account", response: () => Response.json({ status: "not_configured", models: [] }) },
    { label: "older server", response: () => new Response(null, { status: 404 }) },
  ])("hides ChatGPT for an $label with no saved ChatGPT model", async ({ response }) => {
    chatGPTCatalogMock.mockImplementation(response);
    renderPicker();
    await act(async () => openPicker());
    expect(screen.queryByRole("radio", { name: /ChatGPT/ })).toBeNull();
    fireEvent.click(screen.getByRole("radio", { name: "Cursor" }));
    expect(screen.getByRole("button", { name: "Select GPT-5.5 High" })).toBeEnabled();
  });

  it.each([
    {
      status: "reauthorization_required",
      message: "Reconnect ChatGPT in Settings to use your plan in Coach.",
      health: "Reconnect",
      fix: "Reconnect ChatGPT",
    },
    { status: "unavailable", message: "ChatGPT models are temporarily unavailable.", health: "Can’t reach", fix: null },
    { status: "not_configured", message: "ChatGPT isn’t connected.", health: "Not set up", fix: "Connect ChatGPT" },
  ])("keeps the saved ChatGPT choice selected when access is $status", async ({ status, message, health, fix }) => {
    chatGPTCatalogMock.mockImplementation(() => Response.json({ status, models: [] }));
    renderPicker({ initialModelPref: "chatgpt:gpt-plan-saved" });
    openPicker();
    expect(await screen.findByRole("radio", { name: `ChatGPT, ${health}` })).toHaveAttribute("aria-checked", "true");
    const chatGPT = screen.getByRole("group", { name: "ChatGPT models" });
    expect(within(chatGPT).getByText(message)).toBeVisible();
    if (fix) {
      expect(within(chatGPT).getByRole("link", { name: fix })).toHaveAttribute("href", "/settings#coach-chatgpt");
    } else {
      expect(within(chatGPT).queryByRole("link")).toBeNull();
    }
    const saved = within(chatGPT).getByRole("button", { name: "Select gpt-plan-saved" });
    expect(saved).toHaveAttribute("aria-pressed", "true");
    expect(saved).toBeDisabled();
    const problem = status === "unavailable" ? "" : `; ${health.toLowerCase()}`;
    expect(screen.getByRole("button", { name: `Coach model: gpt-plan-saved; ChatGPT unavailable${problem}` })).toBeEnabled();
    fireEvent.click(screen.getByRole("radio", { name: "Cursor" }));
    expect(screen.getByRole("button", { name: "Select GPT-5.5 High" })).toBeEnabled();
    expect(settingsMock).not.toHaveBeenCalled();
  });

  it("rolls back a ChatGPT model switch if access changes before saving", async () => {
    chatGPTCatalogMock.mockImplementation(chatGPTResponse);
    settingsMock.mockImplementation(() => Response.json({ error: "ChatGPT model unavailable" }, { status: 422 }));
    renderPicker();
    openPicker();
    fireEvent.click(await screen.findByRole("radio", { name: "ChatGPT" }));
    fireEvent.click(screen.getByRole("button", { name: "Select GPT Plan Live" }));
    // Said in the open menu.
    const alert = await screen.findByRole("alert");
    expect(alert).toHaveTextContent("ChatGPT model unavailable. Still using Claude Sonnet 4.6.");
    expect(alert.closest(".coach-model-menu")).not.toBeNull();
    await expectSavedModel("Coach model: Claude Sonnet 4.6; effort high");
    expect(router.refresh).not.toHaveBeenCalled();
  });

  it("selects a live Anthropic model and persists its dynamic id", async () => {
    const { onSavingChange } = renderPicker();
    openPicker();
    fireEvent.click(await screen.findByRole("button", { name: "Select Claude Opus Live" }));
    expect(screen.getByRole("status")).toHaveTextContent("Saving…");
    await waitFor(() => expect(settingsMock).toHaveBeenCalledWith("/api/settings", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ model_pref: "anthropic:claude-opus-live" }),
    }));
    await expectSavedModel("Coach model: Claude Opus Live; effort high");
    expect(screen.getByRole("button", { name: "Select Claude Opus Live" })).toHaveAttribute("aria-pressed", "true");
    expect(onSavingChange).toHaveBeenNthCalledWith(1, true);
    await waitFor(() => expect(onSavingChange).toHaveBeenLastCalledWith(false));
    // The cached /coach payload seeds the picker; a saved choice clears it.
    expect(router.refresh).toHaveBeenCalledOnce();
  });

  it("selects Cursor independently of an Anthropic network error", async () => {
    anthropicCatalogMock.mockRejectedValue(new Error("offline"));
    renderPicker();
    openPicker();
    expect(await screen.findByText("Couldn’t reach Anthropic to list models. Your key may still work.")).toBeVisible();
    expect(screen.getByRole("radio", { name: "Anthropic, Can’t reach" })).toBeInTheDocument();
    // Can't reach is no badge: the key may still work.
    expect(screen.getByRole("button", { name: /Coach model:/ }).querySelector(".coach-model-badge")).toBeNull();
    fireEvent.click(screen.getByRole("radio", { name: "Cursor" }));
    fireEvent.click(screen.getByRole("button", { name: "Select GPT-5.5 High" }));
    await expectSavedModel("Coach model: GPT-5.5 High; effort medium");
  });

  it("keeps Anthropic usable while Cursor is still loading", async () => {
    cursorCatalogMock.mockReturnValue(new Promise(() => {}));
    renderPicker();
    openPicker();
    expect(await screen.findByRole("button", { name: "Select Claude Opus Live" })).toBeEnabled();
    expect(screen.getByRole("status")).toHaveTextContent("Checking providers…");
    fireEvent.click(screen.getByRole("radio", { name: "Cursor" }));
    expect(screen.getByText("Checking Cursor models…")).toBeVisible();
  });

  it("keeps Cursor usable while Anthropic is still loading", async () => {
    anthropicCatalogMock.mockReturnValue(new Promise(() => {}));
    renderPicker();
    openPicker();
    expect(screen.getByText("Checking Anthropic models…")).toBeVisible();
    expect(screen.getByRole("button", { name: "Select claude-sonnet-4-6" })).toBeDisabled();
    fireEvent.click(screen.getByRole("radio", { name: "Cursor" }));
    expect(await screen.findByRole("button", { name: "Select GPT-5.5 High" })).toBeEnabled();
  });

  it.each([
    {
      status: "not_configured",
      message: "Add an Anthropic API key to use its models.",
      health: "Not set up",
      fix: "Add key",
    },
    {
      status: "invalid_key",
      message: "Anthropic rejected the key. Update it to use Anthropic models.",
      health: "Key rejected",
      fix: "Update key",
    },
    {
      status: "unavailable",
      message: "Couldn’t reach Anthropic to list models. Your key may still work.",
      health: "Can’t reach",
      fix: null,
    },
  ])("gates Anthropic when its catalog is $status, saying why and how to fix it", async ({ status, message, health, fix }) => {
    anthropicCatalogMock.mockImplementation(() => Response.json({ status, models: [] }));
    renderPicker({ initialModelPref: "anthropic:claude-saved-custom" });
    openPicker();
    expect(await screen.findByRole("radio", { name: `Anthropic, ${health}` })).toHaveAttribute("aria-checked", "true");
    expect(screen.getByText(message)).toBeVisible();
    if (fix) expect(screen.getByRole("link", { name: fix })).toHaveAttribute("href", "/settings#coach-byok");
    else expect(screen.queryByRole("link")).toBeNull();
    const saved = screen.getByRole("button", { name: "Select claude-saved-custom" });
    expect(saved).toBeDisabled();
    expect(saved).toHaveAttribute("aria-pressed", "true");
    expect(screen.queryByRole("button", { name: "Select Claude Sonnet 4.6" })).not.toBeInTheDocument();
    // A problem the person must fix is a badge on the button itself.
    const trigger = screen.getByRole("button", { name: /Coach model:/ });
    expect(trigger.querySelector(".coach-model-badge") !== null).toBe(fix !== null);
    expect(trigger).toHaveAccessibleName(`Coach model: claude-saved-custom${fix ? `; ${health.toLowerCase()}` : ""}`);
    fireEvent.click(saved);
    expect(settingsMock).not.toHaveBeenCalled();
  });

  it("marks each broken provider on its segment and offers to check them again", async () => {
    anthropicCatalogMock.mockImplementation(() => Response.json({ status: "not_configured", models: [] }));
    cursorCatalogMock.mockImplementation(() => Response.json({ status: "invalid_key", models: [] }));
    renderPicker();
    openPicker();
    expect(await screen.findByRole("radio", { name: "Cursor, Key rejected" })).toBeInTheDocument();
    expect(screen.getByRole("radio", { name: "Anthropic, Not set up" })).toBeInTheDocument();
    fireEvent.click(screen.getByRole("radio", { name: "Cursor, Key rejected" }));
    expect(screen.getByText("Cursor rejected the key. Update it to use Cursor models.")).toBeVisible();
    expect(screen.getByRole("link", { name: "Update key" })).toHaveAttribute("href", "/settings#coach-cursor-byok");

    const anthropicBefore = anthropicCatalogMock.mock.calls.length;
    const cursorBefore = cursorCatalogMock.mock.calls.length;
    cursorCatalogMock.mockImplementation(catalogResponse);
    anthropicCatalogMock.mockImplementation(anthropicResponse);
    fireEvent.click(screen.getByRole("button", { name: "Check providers again" }));
    await screen.findByRole("button", { name: "Select GPT-5.5 High" });
    expect(anthropicCatalogMock.mock.calls.length).toBe(anthropicBefore + 1);
    expect(cursorCatalogMock.mock.calls.length).toBe(cursorBefore + 1);
    expect(screen.getByRole("radio", { name: "Cursor" })).toBeInTheDocument();
    expect(screen.queryByRole("button", { name: "Check providers again" })).toBeNull();
  });

  it("says a provider is out of usage from its latest turn, and keeps its models choosable", async () => {
    anthropicCatalogMock.mockImplementation(async () => Response.json({
      ...(await anthropicResponse().json()),
      recent_failure: { reason: "quota", at: "2026-12-09T15:00:00.000Z" },
    }));
    renderPicker();
    await screen.findByRole("button", { name: "Coach model: Claude Sonnet 4.6; effort high; out of usage" });
    openPicker();
    expect(await screen.findByText("Anthropic credits ran out. Top up the account, or add another key.")).toBeVisible();
    expect(screen.getByRole("link", { name: "Change key" })).toHaveAttribute("href", "/settings#coach-byok");
    expect(screen.getByRole("button", { name: "Select Claude Opus Live" })).toBeEnabled();
  });

  it("keeps a saved Cursor model visible but gated when it is missing", async () => {
    renderPicker({ initialModelPref: "cursor:missing-model" });
    openPicker();
    await screen.findByRole("button", { name: "Select GPT-5.5 High" });
    expect(screen.getByRole("radio", { name: "Cursor" })).toHaveAttribute("aria-checked", "true");
    expect(screen.getByRole("button", { name: "Select missing-model" })).toBeDisabled();
    expect(screen.getByRole("button", { name: "Coach model: missing-model" })).toBeInTheDocument();
  });

  it("shows the newest of each family and folds older versions away, keeping the chosen one", async () => {
    anthropicCatalogMock.mockImplementation(() => Response.json({ status: "ready", models: [
      { id: "claude-opus-5-5", display_name: "Claude Opus 5.5", thinking: "adaptive", efforts: ["low", "high"], max_tokens: 1 },
      { id: "claude-opus-4-8", display_name: "Claude Opus 4.8", thinking: "adaptive", efforts: ["low", "high"], max_tokens: 1 },
      { id: "claude-sonnet-5-5", display_name: "Claude Sonnet 5.5", thinking: "adaptive", efforts: ["low", "high"], max_tokens: 1 },
      { id: "claude-sonnet-4-6", display_name: "Claude Sonnet 4.6", thinking: "adaptive", efforts: ["low", "high"], max_tokens: 1 },
      { id: "claude-sonnet-4-5", display_name: "Claude Sonnet 4.5", thinking: "adaptive", efforts: ["low", "high"], max_tokens: 1 },
    ] }));
    renderPicker();
    openPicker();
    await screen.findByRole("button", { name: "Select Claude Opus 5.5" });
    const anthropic = screen.getByRole("group", { name: "Anthropic models" });
    expect(within(anthropic).getAllByRole("button", { name: /^Select / }).map((row) => row.getAttribute("aria-label")))
      .toEqual(["Select Claude Opus 5.5", "Select Claude Sonnet 5.5", "Select Claude Sonnet 4.6"]);
    const older = within(anthropic).getByRole("button", { name: "Show 2 older Anthropic models" });
    expect(older).toHaveTextContent("2 older");
    fireEvent.click(older);
    expect(within(anthropic).getByRole("button", { name: "Select Claude Opus 4.8" })).toBeEnabled();
    expect(within(anthropic).getByRole("button", { name: "Select Claude Sonnet 4.5" })).toBeEnabled();

    // Closed, the menu folds them again.
    fireEvent.keyDown(document, { key: "Escape" });
    openPicker();
    await screen.findByRole("button", { name: "Select Claude Opus 5.5" });
    expect(screen.queryByRole("button", { name: "Select Claude Opus 4.8" })).toBeNull();
  });

  it("finds a model across providers once the catalog is long", async () => {
    cursorCatalogMock.mockImplementation(() => Response.json({ status: "ready", models: Array.from({ length: 10 }, (_, index) => ({
      id: `composer-${index}`, display_name: `Composer ${index}`, description: null, parameters: [], variants: [],
    })) }));
    renderPicker();
    openPicker();
    const search = await screen.findByRole("searchbox", { name: "Find a model" });
    fireEvent.change(search, { target: { value: "o" } });
    // One list of every match, each naming its provider; no provider control.
    expect(screen.queryByRole("radiogroup", { name: "Provider" })).toBeNull();
    // The lists stay laid out out of sight, so the menu keeps its height under the typing.
    expect(document.querySelectorAll('.coach-model-page[data-listed="false"]')).toHaveLength(2);
    const results = screen.getByRole("group", { name: "Matching models" });
    const opus = within(results).getByRole("button", { name: "Select Claude Opus Live" });
    expect(opus).toHaveTextContent("Anthropic");
    expect(within(results).getByRole("button", { name: "Select Composer 3" })).toHaveTextContent("Cursor");
    expect(within(results).getByRole("button", { name: "Select Composer 3" })
      .querySelector('svg[data-logo="cursor"]')).not.toBeNull();
    fireEvent.change(search, { target: { value: "nothing here" } });
    expect(screen.getByText("No models match “nothing here”.")).toBeVisible();
    fireEvent.change(search, { target: { value: "" } });
    expect(screen.getByRole("radiogroup", { name: "Provider" })).toBeInTheDocument();
  });

  it("has no search for a short catalog", async () => {
    renderPicker();
    openPicker();
    await screen.findByRole("button", { name: "Select Claude Opus Live" });
    expect(screen.queryByRole("searchbox")).toBeNull();
  });

  it("sets the chosen model's reasoning under the list, filtering levels it doesn't support", async () => {
    renderPicker({ initialCoachEffort: "max" });
    openPicker();
    await screen.findByRole("button", { name: "Select Claude Opus Live" });
    const reasoning = screen.getByRole("radiogroup", { name: "Reasoning" });
    expect(within(reasoning).getAllByRole("radio").map((radio) => radio.textContent))
      .toEqual(["None", "Low", "Medium", "High"]);
    expect(within(reasoning).getByRole("radio", { name: "High" })).toHaveAttribute("aria-checked", "true");
    expect(listedPage().getByText("Thorough. Applies to Claude Sonnet 4.6.")).toBeVisible();
    expect(screen.getByRole("button", { name: "Coach model: Claude Sonnet 4.6; effort high" })).toBeInTheDocument();
    fireEvent.click(within(reasoning).getByRole("radio", { name: "None" }));
    await waitFor(() => expect(settingsMock).toHaveBeenCalledWith("/api/settings", expect.objectContaining({ body: JSON.stringify({ coach_effort: "off" }) })));
    await expectSavedModel("Coach model: Claude Sonnet 4.6; effort off");
    expect(listedPage().getByText("No extended reasoning. Applies to Claude Sonnet 4.6.")).toBeVisible();
  });

  it("keeps reasoning about the chosen model while another provider is listed", async () => {
    renderPicker();
    openPicker();
    await screen.findByRole("button", { name: "Select Claude Opus Live" });
    fireEvent.click(screen.getByRole("radio", { name: "Cursor" }));
    expect(listedPage().getByText("Thorough. Applies to Claude Sonnet 4.6.")).toBeVisible();
  });

  it("offers more than five levels as one pop-up", async () => {
    anthropicCatalogMock.mockImplementation(() => Response.json({ status: "ready", models: [{
      id: "claude-opus-5-5", display_name: "Claude Opus 5.5", thinking: "adaptive",
      efforts: ["off", "low", "medium", "high", "xhigh", "max"], max_tokens: 128000,
    }] }));
    renderPicker({ initialModelPref: "anthropic:claude-opus-5-5" });
    openPicker();
    const levels = await screen.findByRole("combobox", { name: "Reasoning" });
    expect(levels).toHaveValue("high");
    expect(within(levels).getAllByRole("option").map((option) => option.textContent))
      .toEqual(["None", "Low", "Medium", "High", "Extra high", "Max"]);
    fireEvent.change(levels, { target: { value: "xhigh" } });
    expect(screen.getByRole("button", { name: "Coach model: Claude Opus 5.5; effort xhigh" })).toBeDisabled();
    await waitFor(() => expect(settingsMock).toHaveBeenCalledWith("/api/settings", expect.objectContaining({ body: JSON.stringify({ coach_effort: "xhigh" }) })));
    await expectSavedModel("Coach model: Claude Opus 5.5; effort xhigh");
    expect(listedPage().getByText("More thorough. Applies to Claude Opus 5.5.")).toBeVisible();
  });

  it("hides None for Sonnet 5.5 and displays a supported effort for saved off", async () => {
    anthropicCatalogMock.mockImplementation(() => Response.json({ status: "ready", models: [{
      id: "claude-sonnet-5-5", display_name: "Claude Sonnet 5.5", thinking: "adaptive",
      efforts: ["low", "medium", "high", "xhigh", "max"], max_tokens: 128000,
    }] }));
    renderPicker({ initialModelPref: "anthropic:claude-sonnet-5-5", initialCoachEffort: "off" });
    openPicker();
    const reasoning = await screen.findByRole("radiogroup", { name: "Reasoning" });
    expect(within(reasoning).queryByRole("radio", { name: "None" })).not.toBeInTheDocument();
    expect(within(reasoning).getByRole("radio", { name: "High" })).toHaveAttribute("aria-checked", "true");
    expect(screen.getByRole("button", { name: "Coach model: Claude Sonnet 5.5; effort high" })).toBeInTheDocument();
  });

  it("says a model without thinking has no reasoning setting", async () => {
    renderPicker({ initialModelPref: "anthropic:claude-legacy" });
    openPicker();
    await waitFor(() => expect(listedPage().getByText("Claude Legacy has no reasoning setting.")).toBeVisible());
    expect(screen.queryByRole("radiogroup", { name: "Reasoning" })).toBeNull();
    expect(screen.getByRole("button", { name: "Coach model: Claude Legacy; effort off" })).toBeInTheDocument();
  });

  it("uses supported legacy thinking profiles", async () => {
    renderPicker({ initialModelPref: "anthropic:claude-thinking" });
    openPicker();
    const reasoning = await screen.findByRole("radiogroup", { name: "Reasoning" });
    expect(within(reasoning).getAllByRole("radio")).toHaveLength(3);
    expect(within(reasoning).queryByRole("radio", { name: "Low" })).not.toBeInTheDocument();
    fireEvent.click(within(reasoning).getByRole("radio", { name: "Medium" }));
    await waitFor(() => expect(settingsMock).toHaveBeenCalledWith("/api/settings", expect.objectContaining({ body: JSON.stringify({ coach_effort: "medium" }) })));
    await expectSavedModel("Coach model: Claude Thinking; effort medium");
  });

  it("refreshes both catalogs on reopen after an external key change", async () => {
    renderPicker();
    openPicker();
    await screen.findByRole("button", { name: "Select Claude Opus Live" });
    const requestsBefore = anthropicCatalogMock.mock.calls.length;
    const cursorRequestsBefore = cursorCatalogMock.mock.calls.length;
    fireEvent.keyDown(document, { key: "Escape" });
    anthropicCatalogMock.mockImplementation(() => Response.json({ status: "not_configured", models: [] }));
    openPicker();
    await screen.findByText("Add an Anthropic API key to use its models.");
    expect(anthropicCatalogMock.mock.calls.length).toBe(requestsBefore + 1);
    expect(cursorCatalogMock.mock.calls.length).toBe(cursorRequestsBefore + 1);
    expect(screen.getByRole("button", { name: "Select claude-sonnet-4-6" })).toBeDisabled();
    expect(screen.queryByRole("radiogroup", { name: "Reasoning" })).toBeNull();
  });

  it("rolls back selection and reports save failures", async () => {
    settingsMock.mockImplementation(() => Response.json({ error: "Catalog changed; try again" }, { status: 502 }));
    renderPicker();
    openPicker();
    fireEvent.click(await screen.findByRole("button", { name: "Select Claude Opus Live" }));
    expect(await screen.findByRole("alert")).toHaveTextContent(
      "Catalog changed; try again. Still using Claude Sonnet 4.6.",
    );
    expect(screen.getByRole("button", { name: "Coach model: Claude Sonnet 4.6; effort high" })).toBeInTheDocument();
    expect(router.refresh).not.toHaveBeenCalled();
    // Closed, the notice stays by the button.
    fireEvent.keyDown(document, { key: "Escape" });
    expect(screen.getByRole("alert")).toHaveTextContent("Catalog changed; try again.");
  });

  it("persists Cursor effort independently", async () => {
    renderPicker({ initialModelPref: "cursor:gpt-5.5-high" });
    openPicker();
    const reasoning = await screen.findByRole("radiogroup", { name: "Reasoning" });
    expect(listedPage().getByText("Balanced. Applies to GPT-5.5 High.")).toBeVisible();
    fireEvent.click(within(reasoning).getByRole("radio", { name: "High" }));
    await waitFor(() => expect(settingsMock).toHaveBeenCalledWith("/api/settings", expect.objectContaining({ body: JSON.stringify({ cursor_model_params: { model_id: "gpt-5.5-high", params: [{ id: "effort", value: "high" }] } }) })));
    await expectSavedModel("Coach model: GPT-5.5 High; effort high");
    expect(listedPage().getByText("Thorough. Applies to GPT-5.5 High.")).toBeVisible();
  });

  it("renders boolean Cursor reasoning as a switch", async () => {
    cursorCatalogMock.mockImplementation(booleanReasoningCatalogResponse);
    renderPicker({ initialModelPref: "cursor:claude-opus-5" });
    openPicker();
    const reasoning = await screen.findByRole("switch", { name: "Reason before answering" });
    expect(reasoning).toHaveAttribute("aria-checked", "true");
    expect(listedPage().getByText("Reasons before answering. Applies to Opus 5.")).toBeVisible();
    fireEvent.click(reasoning);
    await waitFor(() => expect(settingsMock).toHaveBeenCalledWith("/api/settings", expect.objectContaining({ body: JSON.stringify({ cursor_model_params: { model_id: "claude-opus-5", params: [{ id: "thinking", value: "false" }] } }) })));
    await expectSavedModel("Coach model: Opus 5; reasoning off");
    expect(listedPage().getByText("No extended reasoning. Applies to Opus 5.")).toBeVisible();
  });

  it("closes with Escape back to the button, and opens again on the chosen model's provider", async () => {
    renderPicker();
    openPicker();
    await screen.findByRole("button", { name: "Select Claude Opus Live" });
    fireEvent.click(screen.getByRole("radio", { name: "Cursor" }));
    fireEvent.keyDown(document, { key: "Escape" });
    expect(screen.getByRole("button", { name: /Coach model:/ })).toHaveFocus();
    expect(screen.queryByRole("region", { name: "Choose a model" })).not.toBeInTheDocument();
    openPicker();
    expect(screen.getByRole("radio", { name: "Anthropic" })).toHaveAttribute("aria-checked", "true");
  });

  it("closes on a press outside it", async () => {
    renderPicker();
    openPicker();
    await screen.findByRole("button", { name: "Select Claude Opus Live" });
    fireEvent.pointerDown(document.body);
    expect(screen.queryByRole("region", { name: "Choose a model" })).not.toBeInTheDocument();
  });

  it("keeps mobile panels inside the visual viewport as its height changes", () => {
    const viewportState = { height: 390 };
    const viewportListeners = new Map<
      string,
      EventListenerOrEventListenerObject
    >();
    const visualViewport = {
      get height() {
        return viewportState.height;
      },
      width: 844,
      offsetTop: 0,
      offsetLeft: 0,
      scale: 1,
      pageTop: 0,
      pageLeft: 0,
      onresize: null,
      onscroll: null,
      addEventListener: vi.fn(
        (type: string, listener: EventListenerOrEventListenerObject) => {
          viewportListeners.set(type, listener);
        },
      ),
      removeEventListener: vi.fn((type: string) => {
        viewportListeners.delete(type);
      }),
      dispatchEvent: vi.fn(),
    } as unknown as VisualViewport;
    vi.stubGlobal("visualViewport", visualViewport);
    vi.stubGlobal("innerHeight", 390);
    vi.stubGlobal("innerWidth", 844);
    fetchMock.mockReturnValue(new Promise(() => {}));
    renderPicker();

    const trigger = screen.getByRole("button", { name: /Coach model:/ });
    vi.spyOn(trigger, "getBoundingClientRect").mockReturnValue({
      top: 300,
      right: 820,
      bottom: 338,
      left: 620,
      width: 200,
      height: 38,
      x: 620,
      y: 300,
      toJSON: () => ({}),
    });

    fireEvent.click(trigger);
    const control = trigger.closest<HTMLElement>(".coach-model-control");
    expect(control).not.toBeNull();
    expect(
      control?.style.getPropertyValue("--coach-model-mobile-max-height"),
    ).toBe("278px");
    expect(control?.style.getPropertyValue("--coach-model-mobile-bottom")).toBe(
      "100px",
    );

    viewportState.height = 240;
    const resizeListener = viewportListeners.get("resize");
    act(() => {
      const event = new Event("resize");
      if (typeof resizeListener === "function") resizeListener(event);
      else resizeListener?.handleEvent(event);
    });

    expect(
      control?.style.getPropertyValue("--coach-model-mobile-max-height"),
    ).toBe("216px");
    expect(control?.style.getPropertyValue("--coach-model-mobile-bottom")).toBe(
      "162px",
    );
  });

  it("cannot change models during an active Coach turn", () => {
    renderPicker({ disabled: true });
    expect(screen.getByRole("button", { name: /Coach model:/ })).toBeDisabled();
  });
});

describe("Settings model catalog integration", () => {
  const anthropicKeyMock = vi.fn();
  const cursorKeyMock = vi.fn();

  beforeEach(() => {
    anthropicKeyMock.mockReset().mockImplementation(() => Response.json({
      present: false, masked: null, fallback_available: false, source: "none",
    }));
    cursorKeyMock.mockReset().mockImplementation(() => Response.json({
      present: true, masked: "cursor-…1234", fallback_available: false,
    }));
    settingsMock.mockImplementation((_url, init) => init?.method === "POST"
      ? Response.json(JSON.parse(init.body))
      : Response.json({ system_prompt: "", model_pref: "anthropic:claude-opus-live", anthropic_available: false, cursor_available: true }));
    fetchMock.mockImplementation(async (url, init) => {
      if (url === "/api/me/cursor-models") return cursorCatalogMock(url, init);
      if (url === "/api/me/anthropic-models") return anthropicCatalogMock(url, init);
      if (url === "/api/me/chatgpt-models") return chatGPTCatalogMock(url, init);
      if (url === "/api/settings") return settingsMock(url, init);
      if (url === "/api/me/anthropic-key") return anthropicKeyMock(url, init);
      if (url === "/api/me/cursor-key") return cursorKeyMock(url, init);
      if (url === "/api/connectors/whoop") return Response.json({ status: "disconnected", provider: "whoop" });
      throw new Error(`Unexpected fetch: ${url}`);
    });
    vi.stubGlobal("confirm", vi.fn(() => true));
  });

  it("holds the Coach model picker behind the loaded selection", async () => {
    // Hold GET /api/settings unresolved so the effective saved/default
    // selection (possibly the COACH_DEFAULT_MODEL override, server-side)
    // has not landed while catalogs are already ready.
    let releaseSettings!: (response: Response) => void;
    settingsMock.mockImplementation((_url, init) => init?.method === "POST"
      ? Response.json(JSON.parse(init.body))
      : new Promise<Response>((resolve) => { releaseSettings = resolve; }));
    render(<SettingsPage />);
    const select = screen.getByRole("combobox", { name: "Coach model" });
    await within(select).findByRole("option", { name: "Claude Opus Live" });
    // Before settings load: disabled, no wrong model displayed or selectable.
    expect(select).toBeDisabled();
    expect(within(select).getByText("Loading your saved model…")).toBeInTheDocument();
    expect(select).toHaveValue("");
    // After the effective selection arrives: real value enabled and applied.
    await act(async () => releaseSettings(
      Response.json({ system_prompt: "", model_pref: "anthropic:claude-opus-live" }),
    ));
    expect(select).toBeEnabled();
    expect(select).toHaveValue("anthropic:claude-opus-live");
  });

  it.each([
    { label: "non-OK HTTP status", respond: () => new Response(null, { status: 500 }) },
    { label: "rejected request", respond: () => Promise.reject(new Error("network down")) },
    { label: "invalid JSON", respond: () => new Response("<html>", { status: 200, headers: { "Content-Type": "text/html" } }) },
  ])("fails closed with a retry on settings load failure: $label", async ({ respond }) => {
    const postMock = vi.fn();
    let fail = true;
    settingsMock.mockImplementation((_url, init) => {
      if (init?.method === "POST") {
        postMock();
        return Response.json(JSON.parse(init.body));
      }
      return fail
        ? respond()
        : Response.json({ system_prompt: "", model_pref: "anthropic:claude-opus-live" });
    });
    render(<SettingsPage />);
    const select = screen.getByRole("combobox", { name: "Coach model" });
    // The failure is explained instead of an eternal loading state.
    expect(await screen.findByRole("alert")).toHaveTextContent("Couldn't load your saved model.");
    expect(within(select).getByText("Unavailable")).toBeInTheDocument();
    expect(select).toBeDisabled();
    // A loading failure cannot silently become a saveable wrong selection:
    // nothing is POSTed while the selection is unknown.
    expect(postMock).not.toHaveBeenCalled();

    // Retry with a good response recovers the true selection.
    await act(async () => {
      fail = false;
      fireEvent.click(screen.getByRole("button", { name: "Retry" }));
    });
    await waitFor(() => expect(select).toBeEnabled());
    expect(select).toHaveValue("anthropic:claude-opus-live");
    expect(screen.queryByRole("alert")).toBeNull();
    expect(screen.queryByRole("button", { name: "Retry" })).toBeNull();
    // Still never POSTed; the recovery was read-only.
    expect(settingsMock.mock.calls.filter(([, init]) => (init as RequestInit | undefined)?.method === "POST"))
      .toHaveLength(0);
  });

  it("groups the live models by provider", async () => {
    render(<SettingsPage />);
    const select = screen.getByRole("combobox", { name: "Coach model" });
    expect(await within(select).findByRole("option", { name: "Claude Opus Live" })).toBeEnabled();
    expect(within(select).getByRole("group", { name: "Anthropic" })).toBeInTheDocument();
    expect(within(select).getByRole("group", { name: "Cursor" })).toBeInTheDocument();
    expect(within(select).queryByRole("group", { name: "ChatGPT" })).toBeNull();
    expect(select).toHaveValue("anthropic:claude-opus-live");
    fireEvent.change(select, { target: { value: "anthropic:claude-thinking" } });
    await waitFor(() => expect(settingsMock).toHaveBeenCalledWith("/api/settings", expect.objectContaining({ body: JSON.stringify({ model_pref: "anthropic:claude-thinking" }) })));
    await waitFor(() => {
      expect(select).toHaveValue("anthropic:claude-thinking");
      expect(select).toBeEnabled();
    });
  });

  it("saves ChatGPT from its Settings group and refreshes the route cache", async () => {
    chatGPTCatalogMock.mockImplementation(chatGPTResponse);
    render(<SettingsPage />);
    const select = screen.getByRole("combobox", { name: "Coach model" });
    const chatGPT = await within(select).findByRole("group", { name: "ChatGPT" });
    expect(within(chatGPT).getByRole("option", { name: "GPT Plan Live" })).toBeEnabled();
    expect(select).toHaveAccessibleDescription("ChatGPT models use your ChatGPT plan limits.");
    await waitFor(() => expect(select).toHaveValue("anthropic:claude-opus-live"));
    fireEvent.change(select, { target: { value: "chatgpt:gpt-plan-live" } });
    await waitFor(() => expect(router.refresh).toHaveBeenCalledOnce());
    expect(settingsMock).toHaveBeenLastCalledWith("/api/settings", expect.objectContaining({
      method: "POST",
      body: JSON.stringify({ model_pref: "chatgpt:gpt-plan-live" }),
    }));
    expect(select).toHaveValue("chatgpt:gpt-plan-live");
    expect(select).toHaveAccessibleDescription("Your selected model uses your ChatGPT plan limits.");
    expect(select).toBeEnabled();
  });

  it("shows a saved ChatGPT model when discovery is unavailable and allows switching away", async () => {
    settingsMock.mockImplementation((_url, init) => init?.method === "POST"
      ? Response.json(JSON.parse(init.body))
      : Response.json({ system_prompt: "", model_pref: "chatgpt:gpt-plan-saved" }));
    render(<SettingsPage />);
    const select = screen.getByRole("combobox", { name: "Coach model" });
    const saved = await within(select).findByRole("option", { name: "ChatGPT gpt-plan-saved (saved, unavailable)" });
    expect(saved).toBeDisabled();
    expect(select).toHaveValue("chatgpt:gpt-plan-saved");
    expect(select).toHaveAccessibleDescription("ChatGPT models are temporarily unavailable.");
    expect(await within(select).findByRole("option", { name: "GPT-5.5 High" })).toBeEnabled();
    fireEvent.change(select, { target: { value: "cursor:gpt-5.5-high" } });
    await waitFor(() => expect(router.refresh).toHaveBeenCalledOnce());
    expect(select).toHaveValue("cursor:gpt-5.5-high");
    expect(within(select).queryByRole("group", { name: "ChatGPT" })).toBeNull();
  });

  it("keeps unavailable saved models visible and other providers usable", async () => {
    anthropicCatalogMock.mockImplementation(() => Response.json({ status: "invalid_key", models: [] }));
    render(<SettingsPage />);
    expect(await screen.findByRole("option", { name: "claude-opus-live (saved, unavailable)" })).toBeDisabled();
    expect(screen.getByRole("combobox", { name: "Coach model" })).toHaveValue("anthropic:claude-opus-live");
    expect(await screen.findByRole("option", { name: "GPT-5.5 High" })).toBeEnabled();
    fireEvent.click(await screen.findByRole("button", { name: "Anthropic, Key rejected" }));
    expect(screen.getByText("Anthropic rejected the current key. Update it below to load models.")).toBeVisible();
  });

  it.each([
    { source: "user", present: true, fallback_available: true, catalog: "ready", detail: "Your key sk-ant-…1234", value: "Working" },
    { source: "env", present: false, fallback_available: true, catalog: "ready", detail: "Using the shared key", value: "Working" },
    { source: "none", present: false, fallback_available: false, catalog: "not_configured", detail: "Add an Anthropic API key to use its models.", value: "Not set up" },
  ])("says whose Anthropic key is used ($source), and opens in place", async ({ source, present, fallback_available, catalog, detail, value }) => {
    anthropicKeyMock.mockImplementation(() => Response.json({ present, masked: present ? "sk-ant-…1234" : null, fallback_available, source }));
    if (catalog !== "ready") anthropicCatalogMock.mockImplementation(() => Response.json({ status: catalog, models: [] }));
    render(<SettingsPage />);
    const row = await screen.findByRole("button", { name: `Anthropic, ${value}` });
    await waitFor(() => expect(row).toHaveAccessibleDescription(detail));
    expect(row).toHaveAttribute("aria-expanded", "false");
    expect(document.getElementById(row.getAttribute("aria-controls")!)).not.toBeVisible();
    fireEvent.click(row);
    expect(row).toHaveAttribute("aria-expanded", "true");
    expect(document.getElementById(row.getAttribute("aria-controls")!)).toBeVisible();
    expect(screen.getByRole("button", { name: /^Cursor/ })).toHaveAttribute("aria-expanded", "false");
  });

  it("refreshes Anthropic models after saving a personal key", async () => {
    anthropicCatalogMock.mockImplementation(() => Response.json({ status: "not_configured", models: [] }));
    render(<SettingsPage />);
    fireEvent.click(await screen.findByRole("button", { name: "Anthropic, Not set up" }));
    await screen.findByText("Add an Anthropic key below to enable its model catalog.");
    const requestsBefore = anthropicCatalogMock.mock.calls.length;
    anthropicCatalogMock.mockImplementation(anthropicResponse);
    anthropicKeyMock.mockImplementation(() => Response.json({ ok: true, present: true, masked: "sk-ant-…1234", fallback_available: false, source: "user" }));
    fireEvent.change(screen.getByLabelText("Personal Anthropic API key"), { target: { value: "sk-ant-valid-personal-key" } });
    fireEvent.click(within(document.getElementById("coach-byok-panel")!).getByRole("button", { name: "Use this key" }));
    expect(await screen.findByRole("option", { name: "Claude Opus Live" })).toBeEnabled();
    expect(anthropicCatalogMock.mock.calls.length).toBe(requestsBefore + 1);
    const row = screen.getByRole("button", { name: "Anthropic, Working" });
    expect(row).toHaveAccessibleDescription("Your key sk-ant-…1234");
  });

  it("refreshes Anthropic models after removal and shows no shared key when absent", async () => {
    anthropicKeyMock.mockImplementation(() => Response.json({ present: true, masked: "sk-ant-…1234", fallback_available: false, source: "user" }));
    render(<SettingsPage />);
    await screen.findByRole("option", { name: "Claude Opus Live" });
    const row = await screen.findByRole("button", { name: "Anthropic, Working" });
    await waitFor(() => expect(row).toHaveAccessibleDescription("Your key sk-ant-…1234"));
    fireEvent.click(row);
    const requestsBefore = anthropicCatalogMock.mock.calls.length;
    anthropicCatalogMock.mockImplementation(() => Response.json({ status: "not_configured", models: [] }));
    anthropicKeyMock.mockImplementation(() => Response.json({ ok: true, present: false, masked: null, fallback_available: false, source: "none" }));
    fireEvent.click(within(document.getElementById("coach-byok-panel")!).getByRole("button", { name: "Remove key" }));
    expect(await screen.findByRole("button", { name: "Anthropic, Not set up" })).toBeVisible();
    await waitFor(() => expect(anthropicCatalogMock.mock.calls.length).toBe(requestsBefore + 1));
    expect(await screen.findByRole("option", { name: "claude-opus-live (saved, unavailable)" })).toBeDisabled();
    expect(screen.getByRole("combobox", { name: "Coach model" })).toHaveValue("anthropic:claude-opus-live");
    expect(vi.mocked(confirm)).toHaveBeenCalledWith(expect.stringContaining("will be unavailable"));
  });

  it("ignores an older Anthropic catalog after a key save refresh", async () => {
    let finishOldCatalog!: (response: Response) => void;
    anthropicCatalogMock.mockReturnValueOnce(new Promise<Response>((resolve) => {
      finishOldCatalog = resolve;
    }));
    render(<SettingsPage />);
    await waitFor(() => expect(anthropicCatalogMock).toHaveBeenCalledTimes(1));
    fireEvent.click(screen.getByRole("button", { name: /^Anthropic/ }));
    anthropicKeyMock.mockImplementation(() => Response.json({
      ok: true, present: true, masked: "sk-ant-…1234", fallback_available: false, source: "user",
    }));
    fireEvent.change(screen.getByLabelText("Personal Anthropic API key"), {
      target: { value: "sk-ant-valid-personal-key" },
    });
    fireEvent.click(within(document.getElementById("coach-byok-panel")!).getByRole("button", { name: "Use this key" }));
    expect(await screen.findByRole("option", { name: "Claude Opus Live" })).toBeEnabled();
    await act(async () => finishOldCatalog(Response.json({ status: "not_configured", models: [] })));
    expect(screen.getByRole("option", { name: "Claude Opus Live" })).toBeEnabled();
  });

  it("preserves an Anthropic selection when a Cursor key is removed", async () => {
    render(<SettingsPage />);
    const row = await screen.findByRole("button", { name: /^Cursor/ });
    await waitFor(() => expect(row).toHaveAccessibleDescription("Your key cursor-…1234"));
    fireEvent.click(row);
    cursorKeyMock.mockImplementation(() => Response.json({ present: false, masked: null, fallback_available: false, model_pref: "anthropic:claude-opus-live" }));
    fireEvent.click(within(document.getElementById("coach-cursor-byok-panel")!).getByRole("button", { name: "Remove key" }));
    await screen.findByRole("button", { name: "Cursor, Not set up" });
    expect(screen.getByRole("combobox", { name: "Coach model" })).toHaveValue("anthropic:claude-opus-live");
  });
});

describe("CoachModelPicker context meter (issue #608)", () => {
  it("shows no meter without a recorded figure", async () => {
    render(
      <CoachModelPicker
        initialModelPref="anthropic:claude-sonnet-4-6"
        initialCoachEffort="high"
        disabled={false}
        onSavingChange={() => {}}
        context={null}
      />,
    );
    await waitFor(() => expect(anthropicCatalogMock).toHaveBeenCalled());
    expect(screen.queryByRole("meter")).toBeNull();
  });

  it("uses the table default until the catalog reports max_input_tokens, then the catalog limit", async () => {
    anthropicCatalogMock.mockImplementation(() =>
      Response.json({
        status: "ready",
        models: [
          {
            id: "claude-sonnet-4-6",
            display_name: "Claude Sonnet 4.6",
            thinking: "adaptive",
            efforts: ["off", "high"],
            max_tokens: 64000,
            max_input_tokens: 1_000_000,
          },
        ],
      }),
    );
    render(
      <CoachModelPicker
        initialModelPref="anthropic:claude-sonnet-4-6"
        initialCoachEffort="high"
        disabled={false}
        onSavingChange={() => {}}
        context={{ tokens: 180_000, approximate: false }}
      />,
    );
    // Before the catalog lands: 200k table window → 90% → red.
    expect(screen.getByRole("meter")).toHaveTextContent("180k / 200k");
    expect(screen.getByRole("meter").className).toContain("is-danger");
    await waitFor(() =>
      expect(screen.getByRole("meter")).toHaveTextContent("180k / 1M"),
    );
    expect(screen.getByRole("meter").className).toContain("is-ok");
  });
});
