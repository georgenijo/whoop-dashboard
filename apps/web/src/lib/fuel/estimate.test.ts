// @vitest-environment node
import { beforeEach, describe, expect, it, vi } from "vitest";

vi.mock("server-only", () => ({}));

const state = vi.hoisted(() => ({
  provider: { provider: "anthropic", model: "claude-test" } as { provider: string; model: string },
  key: "sk-test" as string | null,
  catalog: [{ id: "claude-test", display_name: "Test", thinking: "adaptive", efforts: ["off", "low", "medium", "high"], max_tokens: 32000, output_effort: true, strict_tools: true }],
  responses: [] as unknown[],
  requests: [] as Record<string, unknown>[],
  blocks: [] as unknown[][],
  chatgpt: null as null | { output: unknown[] },
}));

vi.mock("@/lib/coach/provider", async () => {
  const actual = await vi.importActual<typeof import("@/lib/coach/provider")>("@/lib/coach/provider");
  return { ...actual, resolveCoachProvider: () => state.provider };
});
vi.mock("@/lib/coach/api-key", async () => {
  const actual = await vi.importActual<typeof import("@/lib/coach/api-key")>("@/lib/coach/api-key");
  return {
    ...actual,
    resolveApiKeyForUser: () => {
      if (!state.key) throw new actual.MissingApiKeyError();
      return { key: state.key, origin: "user" };
    },
  };
});
vi.mock("@/lib/coach/anthropic-models", async () => {
  const actual = await vi.importActual<typeof import("@/lib/coach/anthropic-models")>("@/lib/coach/anthropic-models");
  return { ...actual, listAnthropicModelsForKey: async () => state.catalog };
});
vi.mock("@/lib/coach/chatgpt-client", async () => {
  const actual = await vi.importActual<typeof import("@/lib/coach/chatgpt-client")>("@/lib/coach/chatgpt-client");
  return {
    ...actual,
    streamChatGptResponse: vi.fn(async (_u: number, request: Record<string, unknown>) => {
      state.requests.push(request);
      if (!state.chatgpt) throw new actual.ChatGptRequestError("unavailable");
      return { output: state.chatgpt.output, usage: {} };
    }),
  };
});
vi.mock("@anthropic-ai/sdk", async () => {
  const actual = await vi.importActual<typeof import("@anthropic-ai/sdk")>("@anthropic-ai/sdk");
  class FakeAnthropic {
    messages = {
      stream: (params: Record<string, unknown>) => {
        state.requests.push(structuredClone(params));
        const message = state.responses.shift() as { content: unknown[] };
        const listeners: ((b: unknown) => void)[] = [];
        return {
          on: (event: string, fn: (b: unknown) => void) => {
            if (event === "contentBlock") listeners.push(fn);
          },
          finalMessage: async () => {
            for (const block of message.content) listeners.forEach((fn) => fn(block));
            return message;
          },
        };
      },
    };
  }
  return { ...actual, default: FakeAnthropic };
});

import { FuelInferenceError, estimateFood, normalizeEstimate } from "./estimate";

const DAVES_URL = "https://store.daveshotchicken.com/nutrition-information/";

const submitted = {
  place: "Dave's Hot Chicken",
  items: [
    {
      name: "Hot slider", quantity: 2, unit: "slider", step: 1, kcal: 680, protein_g: 31, carbs_g: 42, fat_g: 43,
      source: "published", source_title: "Dave's Hot Chicken nutrition, rev. 3/16/26", source_url: DAVES_URL,
      confidence: "high", note: "",
    },
    {
      name: "Fries, regular", quantity: 0.5, unit: "regular", step: 0.5, kcal: 440, protein_g: 6, carbs_g: 58, fat_g: 20,
      source: "published", source_title: "Dave's Hot Chicken nutrition, rev. 3/16/26", source_url: "https://made-up.example/fries",
      confidence: "high", note: "Ate half",
    },
  ],
};

const request = { photos: [{ bytes: Buffer.from("jpeg"), mimeType: "image/jpeg" as const }], note: "2 hot sliders, half the fries", meal: "dinner" as const, localTime: "Wed, Dec 10, 7:42 PM" };

beforeEach(() => {
  state.provider = { provider: "anthropic", model: "claude-test" };
  state.key = "sk-test";
  state.responses = [];
  state.requests = [];
  state.chatgpt = null;
});

describe("normalizeEstimate", () => {
  it("keeps a source URL only when its host came back from a search", () => {
    const out = normalizeEstimate(submitted, new Set(["store.daveshotchicken.com"]));
    expect(out.place).toBe("Dave's Hot Chicken");
    expect(out.items.map((i) => i.source_url)).toEqual([DAVES_URL, null]);
    expect(out.items[0]).toMatchObject({ quantity: 2, step: 1, per_unit: { kcal: 680, protein_g: 31, carbs_g: 42, fat_g: 43 }, note: null });
    expect(out.items[1]).toMatchObject({ quantity: 0.5, step: 0.5, note: "Ate half" });
  });

  it("drops malformed items, defaults unknown enums, and fails when nothing is left", () => {
    const out = normalizeEstimate(
      { place: "", items: [{ name: "", kcal: 1 }, { ...submitted.items[0], source: "vibes", confidence: "sure", step: 3 }] },
      null,
    );
    expect(out.place).toBeNull();
    expect(out.items).toHaveLength(1);
    expect(out.items[0]).toMatchObject({ source: "photo_estimate", confidence: "medium", step: 1, source_url: null });
    expect(() => normalizeEstimate({ items: [{ name: "x" }] }, null)).toThrow(FuelInferenceError);
  });
});

describe("estimateFood on the account's own provider", () => {
  it("runs Claude with the photo, web search and the strict submit tool, and reports progress", async () => {
    state.responses = [
      {
        stop_reason: "pause_turn",
        content: [
          { type: "server_tool_use", id: "s1", name: "web_search", input: { query: "Dave's Hot Chicken nutrition" } },
          { type: "web_search_tool_result", tool_use_id: "s1", content: [{ type: "web_search_result", url: DAVES_URL, title: "Nutrition Information | Dave's Hot Chicken", page_age: null, encrypted_content: "x" }] },
        ],
      },
      { stop_reason: "end_turn", content: [{ type: "text", text: "Here you go." }] },
      { stop_reason: "tool_use", content: [{ type: "tool_use", id: "t1", name: "submit_food_estimate", input: submitted }] },
    ];
    const lines: string[] = [];
    const result = await estimateFood(1, request, (line) => lines.push(line));

    expect(result.provider).toBe("anthropic");
    expect(result.items.map((i) => i.source_url)).toEqual([DAVES_URL, null]);
    expect(lines).toEqual([
      "Looking at the photo.",
      "Searching “Dave's Hot Chicken nutrition”.",
      "Found Nutrition Information | Dave's Hot Chicken.",
    ]);
    const first = state.requests[0];
    expect(first.model).toBe("claude-test");
    expect(first.tool_choice).toEqual({ type: "auto" });
    expect((first.tools as { type?: string; name: string; strict?: boolean }[]).map((t) => [t.type ?? "custom", t.name, t.strict ?? false])).toEqual([
      ["web_search_20260318", "web_search", false],
      ["custom", "submit_food_estimate", true],
    ]);
    const content = (first.messages as { content: { type: string }[] }[])[0].content;
    expect(content.map((b) => b.type)).toEqual(["image", "text"]);
    // pause_turn resends as-is; a text-only end gets one nudge.
    expect((state.requests[2].messages as { role: string; content: unknown }[]).at(-1)).toEqual({
      role: "user",
      content: "Call submit_food_estimate with your estimate now.",
    });
  });

  it("never falls back to another provider", async () => {
    state.key = null;
    await expect(estimateFood(1, request)).rejects.toMatchObject({ reason: "missing_key", provider: "anthropic" });
    state.provider = { provider: "cursor", model: "composer" };
    await expect(estimateFood(1, request)).rejects.toMatchObject({ reason: "provider_unsupported" });
    expect(state.requests).toEqual([]);
  });

  it("maps a refusal to a declined estimate", async () => {
    state.responses = [{ stop_reason: "refusal", content: [] }];
    await expect(estimateFood(1, request)).rejects.toMatchObject({ reason: "declined" });
  });

  it("runs ChatGPT through the person's connection with web search and a strict function", async () => {
    state.provider = { provider: "chatgpt", model: "gpt-test" };
    state.chatgpt = {
      output: [
        { type: "web_search_call", action: { query: "daves hot chicken slider calories" } },
        { type: "function_call", name: "submit_food_estimate", call_id: "c1", arguments: JSON.stringify(submitted) },
      ],
    };
    const lines: string[] = [];
    const result = await estimateFood(1, request, (line) => lines.push(line));
    expect(result).toMatchObject({ provider: "chatgpt", model: "gpt-test", place: "Dave's Hot Chicken" });
    // No result URLs to check against on this path: links are dropped.
    expect(result.items.every((i) => i.source_url === null)).toBe(true);
    expect(lines).toEqual(["Looking at the photo.", "Searched “daves hot chicken slider calories”."]);
    const sent = state.requests[0] as { tools: { type: string; strict?: boolean }[]; input: { content: { type: string }[] }[] };
    expect(sent.tools.map((t) => t.type)).toEqual(["web_search", "function"]);
    expect(sent.tools[1].strict).toBe(true);
    expect(sent.input[0].content.map((c) => c.type)).toEqual(["input_image", "input_text"]);
  });
});
