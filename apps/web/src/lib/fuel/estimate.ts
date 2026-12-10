import "server-only";
import Anthropic, { APIError } from "@anthropic-ai/sdk";
import type {
  ContentBlock,
  ContentBlockParam,
  Message,
  MessageCreateParamsBase,
  MessageParam,
  Tool,
  ToolUnion,
} from "@anthropic-ai/sdk/resources/messages";
import { MissingApiKeyError, resolveApiKeyForUser } from "@/lib/coach/api-key";
import { effectiveAnthropicEffort } from "@/lib/coach/anthropic-model-options";
import { AnthropicModelCatalogError, listAnthropicModelsForKey } from "@/lib/coach/anthropic-models";
import { ChatGptAuthError } from "@/lib/coach/chatgpt-auth";
import { ChatGptRequestError, apiObject, streamChatGptResponse } from "@/lib/coach/chatgpt-client";
import { anthropicReasoningConfig, resolveCoachProvider, type CoachProvider } from "@/lib/coach/provider";
import {
  CONFIDENCES,
  FOOD_SOURCES,
  type Confidence,
  type EstimateItem,
  type FoodSource,
  type Meal,
} from "@/lib/db/fuel";
import { forModule } from "@/lib/logger";

// The Fuel estimator: one photo and/or one sentence in, a list of foods with
// per-unit calories and macros out. The sheet's Estimate button and Coach's
// estimate_food tool both call it.
//
// It runs on the account's OWN inference, the provider and model the person
// chose for Coach (user_settings.model_pref), exactly as a Coach turn does
// (DECISIONS 2026-12-09). It never falls back to another provider or another
// account's key. Claude and ChatGPT can both see photos and search the web;
// Cursor runs Coach as an agent with no one-shot call, so it gets a clear
// error instead of a silent switch.

const log = forModule("fuel.estimate");

export type EstimatePhoto = { bytes: Buffer; mimeType: "image/jpeg" };

export type EstimateRequest = {
  photos: EstimatePhoto[];
  note: string | null;
  meal: Meal | null;
  /** "Wed, Dec 10, 7:42 PM": the person's local time, for context only. */
  localTime: string | null;
  correction?: string | null;
  previous?: { place: string | null; items: EstimateItem[] } | null;
};

export type EstimateResult = {
  place: string | null;
  items: EstimateItem[];
  provider: CoachProvider;
  model: string;
};

export type FuelInferenceReason =
  | "missing_key"
  | "bad_key"
  | "provider_unsupported"
  | "provider_reauthorization_required"
  | "model_unavailable"
  | "quota"
  | "rate_limited"
  | "declined"
  | "no_estimate"
  | "unavailable";

const REASON_MESSAGES: Record<FuelInferenceReason, string> = {
  missing_key:
    "Fuel estimates run on your own Claude key. Add one in Settings, or switch Coach to ChatGPT.",
  bad_key: "Your Anthropic key was rejected. Check it in Settings.",
  provider_unsupported:
    "Photo estimates run on Claude or ChatGPT. Your Coach uses Cursor; choose a Claude or ChatGPT model in Settings.",
  provider_reauthorization_required: "Connect ChatGPT again in Settings to estimate food.",
  model_unavailable: "Your Coach model is unavailable. Choose another model in Settings.",
  quota: "You've reached a usage limit on your plan. Try again later.",
  rate_limited: "Too many requests right now. Try again in a minute.",
  declined: "The model declined to read this one. Try a different photo or describe it.",
  no_estimate: "Couldn't read that meal. Try a clearer photo, or say what it was.",
  unavailable: "The estimate didn't finish. Try again.",
};

export const FUEL_REASON_STATUS: Record<FuelInferenceReason, number> = {
  missing_key: 503,
  bad_key: 503,
  provider_unsupported: 503,
  provider_reauthorization_required: 503,
  model_unavailable: 503,
  quota: 429,
  rate_limited: 429,
  declined: 422,
  no_estimate: 422,
  unavailable: 502,
};

export class FuelInferenceError extends Error {
  constructor(
    readonly reason: FuelInferenceReason,
    readonly provider: CoachProvider | null = null,
  ) {
    super(REASON_MESSAGES[reason]);
    this.name = "FuelInferenceError";
  }
}

// --- prompt and schema -------------------------------------------------------

export const SUBMIT_TOOL_NAME = "submit_food_estimate";

const SYSTEM_PROMPT = `You estimate the nutrition of food someone ate, for their food log. You get a photo, a note, or both.

Work out each distinct item and how many were eaten, then find its numbers:
- Restaurant or chain food: search for the restaurant's own published nutrition (its website or nutrition PDF) and use those figures (source "published"). Prefer the restaurant's own document over third-party sites. Name the document in source_title. Put a URL in source_url only when it came from a search result; otherwise leave it empty.
- Packaged food with a readable label: use the label (source "label").
- Home cooking, or anything with no published figures: estimate from what you see, with portions you can justify (source "photo_estimate").
- Food only described in words, with nothing to look up: source "typed".

The note is the person's own account. It beats the photo for counts, portions and what was actually eaten: "ate half the fries" means quantity 0.5 of the fries. If the photo shows something the note doesn't mention, include it at confidence "low" with the note "Seen in the photo; not mentioned in your note".

Give per-unit figures (one slider, one regular fries, one 1.5 oz cup) and the quantity eaten. Use step 0.5 for sides and things people eat part of, step 1 for countable items. Keep names short and plain ("Hot slider", "Fries, regular"). Item notes are one short sentence or empty. place is the restaurant or brand, or empty for home cooking.

Search only with food and restaurant terms, never personal details.

When you have the numbers, call ${SUBMIT_TOOL_NAME} once. Write nothing else.`;

const NUMBER = { type: "number" } as const;

/** Strict-compatible for both Claude and OpenAI: every field required, no nulls. */
export const ESTIMATE_SCHEMA = {
  type: "object",
  additionalProperties: false,
  required: ["place", "items"],
  properties: {
    place: { type: "string", description: "Restaurant or brand; empty string for home cooking." },
    items: {
      type: "array",
      items: {
        type: "object",
        additionalProperties: false,
        required: [
          "name", "quantity", "unit", "step", "kcal", "protein_g", "carbs_g", "fat_g",
          "source", "source_title", "source_url", "confidence", "note",
        ],
        properties: {
          name: { type: "string" },
          quantity: { ...NUMBER, description: "How many units were eaten, e.g. 2 or 0.5." },
          unit: { type: "string", description: "The unit, e.g. slider, regular, 1.5 oz cup. Empty if none." },
          step: { ...NUMBER, description: "1 for countable items, 0.5 for sides." },
          kcal: { ...NUMBER, description: "Per unit." },
          protein_g: { ...NUMBER, description: "Per unit." },
          carbs_g: { ...NUMBER, description: "Per unit." },
          fat_g: { ...NUMBER, description: "Per unit." },
          source: { type: "string", enum: [...FOOD_SOURCES] },
          source_title: { type: "string", description: "The document the figures came from, or empty." },
          source_url: { type: "string", description: "A URL from a search result, or empty." },
          confidence: { type: "string", enum: [...CONFIDENCES] },
          note: { type: "string", description: "One short sentence, or empty." },
        },
      },
    },
  },
} as const;

const SUBMIT_DESCRIPTION =
  "Submit the finished estimate: the place and every item with per-unit figures and the quantity eaten.";

// --- validation --------------------------------------------------------------

const MAX_ITEMS = 20;

function str(value: unknown, max: number): string | null {
  if (typeof value !== "string") return null;
  const t = value.trim().replace(/\s+/g, " ");
  return t ? t.slice(0, max) : null;
}

function num(value: unknown, lo: number, hi: number): number | null {
  return typeof value === "number" && Number.isFinite(value) && value >= lo && value <= hi ? value : null;
}

const round1 = (n: number) => Math.round(n * 10) / 10;

function cleanUrl(value: unknown, seenHosts: ReadonlySet<string> | null): string | null {
  const raw = str(value, 500);
  if (!raw) return null;
  let url: URL;
  try {
    url = new URL(raw);
  } catch {
    return null;
  }
  if (url.protocol !== "https:") return null;
  // A URL the model didn't see in a search result is a guess. Keep the title,
  // drop the link.
  if (!seenHosts || !seenHosts.has(url.hostname.replace(/^www\./, ""))) return null;
  return url.toString();
}

/** Validates and clamps the model's estimate. Throws no_estimate when nothing usable remains. */
export function normalizeEstimate(
  raw: unknown,
  seenHosts: ReadonlySet<string> | null,
): { place: string | null; items: EstimateItem[] } {
  const obj = apiObject(raw);
  const list = Array.isArray(obj.items) ? obj.items.slice(0, MAX_ITEMS) : [];
  const items: EstimateItem[] = [];
  for (const value of list) {
    const it = apiObject(value);
    const name = str(it.name, 80);
    const quantity = num(it.quantity, 0.05, 50);
    const kcal = num(it.kcal, 0, 5000);
    const protein = num(it.protein_g, 0, 1000);
    const carbs = num(it.carbs_g, 0, 1000);
    const fat = num(it.fat_g, 0, 1000);
    if (!name || quantity == null || kcal == null || protein == null || carbs == null || fat == null) continue;
    const step = it.step === 0.25 || it.step === 0.5 ? it.step : 1;
    const source: FoodSource = (FOOD_SOURCES as readonly unknown[]).includes(it.source)
      ? (it.source as FoodSource)
      : "photo_estimate";
    const confidence: Confidence = (CONFIDENCES as readonly unknown[]).includes(it.confidence)
      ? (it.confidence as Confidence)
      : "medium";
    items.push({
      name,
      quantity: Math.max(step, Math.round(quantity / step) * step),
      unit: str(it.unit, 30),
      step,
      per_unit: { kcal: round1(kcal), protein_g: round1(protein), carbs_g: round1(carbs), fat_g: round1(fat) },
      source,
      source_title: str(it.source_title, 160),
      source_url: cleanUrl(it.source_url, seenHosts),
      confidence,
      note: str(it.note, 200),
    });
  }
  if (items.length === 0) throw new FuelInferenceError("no_estimate");
  return { place: str(obj.place, 80), items };
}

// --- request text ------------------------------------------------------------

function requestText(req: EstimateRequest): string {
  const lines: string[] = [];
  if (req.note) lines.push(`Note: ${req.note}`);
  if (req.meal) lines.push(`Meal: ${req.meal}`);
  if (req.localTime) lines.push(`Eaten: ${req.localTime}`);
  if (req.photos.length === 0) lines.push("No photo; work from the note.");
  if (req.previous && req.correction) {
    lines.push(
      "",
      "Your previous estimate:",
      JSON.stringify({
        place: req.previous.place ?? "",
        items: req.previous.items.map((i) => ({
          name: i.name, quantity: i.quantity, unit: i.unit ?? "", ...i.per_unit, source: i.source,
        })),
      }),
      `The person says: ${req.correction}`,
      "Revise the estimate to match.",
    );
  }
  return lines.join("\n");
}

export type ProgressFn = (line: string) => void;

function firstLine(req: EstimateRequest): string {
  if (req.correction) return "Applying your correction.";
  return req.photos.length > 0 ? "Looking at the photo." : "Reading your note.";
}

function hostOf(url: string): string | null {
  try {
    return new URL(url).hostname.replace(/^www\./, "");
  } catch {
    return null;
  }
}

// --- Anthropic -----------------------------------------------------------------

const LEGACY_WEB_SEARCH =
  /^claude-(?:3|sonnet-4(?:-5)?(?:$|-\d{8})|opus-4(?:-1|-5)?(?:$|-\d{8})|haiku-4-5)/;

function webSearchTool(model: string): ToolUnion {
  // Claude 4.6 and later take the current dynamic-filtering web search; the
  // installed SDK types stop at 20260209, so the newer literal is cast.
  const type = LEGACY_WEB_SEARCH.test(model) ? "web_search_20250305" : "web_search_20260318";
  return { type, name: "web_search", max_uses: 4 } as unknown as ToolUnion;
}

function anthropicFailure(err: unknown): FuelInferenceError {
  if (err instanceof FuelInferenceError) return err;
  if (err instanceof APIError) {
    if (err.status === 401 || err.status === 403) return new FuelInferenceError("bad_key", "anthropic");
    if (err.status === 404) return new FuelInferenceError("model_unavailable", "anthropic");
    if (err.status === 429) return new FuelInferenceError("rate_limited", "anthropic");
  }
  return new FuelInferenceError("unavailable", "anthropic");
}

async function estimateWithAnthropic(
  userId: number,
  model: string,
  req: EstimateRequest,
  progress: ProgressFn,
  signal?: AbortSignal,
): Promise<EstimateResult> {
  let key: string;
  try {
    key = resolveApiKeyForUser(userId).key;
  } catch (err) {
    if (err instanceof MissingApiKeyError) throw new FuelInferenceError("missing_key", "anthropic");
    throw err;
  }
  let option;
  try {
    option = (await listAnthropicModelsForKey(key)).find((o) => o.id === model);
  } catch (err) {
    if (err instanceof AnthropicModelCatalogError && err.reason === "invalid_key") {
      throw new FuelInferenceError("bad_key", "anthropic");
    }
    throw new FuelInferenceError("unavailable", "anthropic");
  }
  if (!option) throw new FuelInferenceError("model_unavailable", "anthropic");

  const maxTokens = Math.min(16_000, option.max_tokens ?? 4096);
  const submit: Tool = {
    name: SUBMIT_TOOL_NAME,
    description: SUBMIT_DESCRIPTION,
    input_schema: ESTIMATE_SCHEMA as unknown as Tool["input_schema"],
    ...(option.strict_tools ? { strict: true } : {}),
  };
  const base: MessageCreateParamsBase = {
    model,
    max_tokens: maxTokens,
    system: SYSTEM_PROMPT,
    messages: [],
    tools: [webSearchTool(model), submit],
    tool_choice: { type: "auto" },
    ...anthropicReasoningConfig(effectiveAnthropicEffort(option, "medium"), option, maxTokens),
  };
  const content: ContentBlockParam[] = [
    ...req.photos.map(
      (p): ContentBlockParam => ({
        type: "image",
        source: { type: "base64", media_type: p.mimeType, data: p.bytes.toString("base64") },
      }),
    ),
    { type: "text", text: requestText(req) },
  ];
  const messages: MessageParam[] = [{ role: "user", content }];
  const client = new Anthropic({ apiKey: key, timeout: 120_000, maxRetries: 1 });
  const seenHosts = new Set<string>();
  const onBlock = (block: ContentBlock) => {
    if (block.type === "server_tool_use" && block.name === "web_search") {
      const query = str(apiObject(block.input).query, 90);
      if (query) progress(`Searching “${query}”.`);
    } else if (block.type === "web_search_tool_result" && Array.isArray(block.content)) {
      for (const r of block.content) {
        const host = hostOf(r.url);
        if (host) seenHosts.add(host);
      }
      const top = block.content[0];
      if (top) progress(`Found ${str(top.title, 80) ?? hostOf(top.url) ?? "a source"}.`);
    }
  };

  progress(firstLine(req));
  let nudged = false;
  for (let round = 0; round < 6; round++) {
    signal?.throwIfAborted();
    let message: Message;
    try {
      const stream = client.messages.stream({ ...base, messages }, { signal });
      stream.on("contentBlock", onBlock);
      message = await stream.finalMessage();
    } catch (err) {
      signal?.throwIfAborted();
      log.warn({ err: err instanceof Error ? err.message : String(err) }, "anthropic estimate failed");
      throw anthropicFailure(err);
    }
    if (message.stop_reason === "refusal") throw new FuelInferenceError("declined", "anthropic");
    const call = message.content.find(
      (b): b is Extract<ContentBlock, { type: "tool_use" }> => b.type === "tool_use" && b.name === SUBMIT_TOOL_NAME,
    );
    if (call) {
      return { ...normalizeEstimate(call.input, seenHosts), provider: "anthropic", model };
    }
    if (message.stop_reason === "max_tokens") throw new FuelInferenceError("no_estimate", "anthropic");
    // Server tools can pause a long turn; resend to let it continue.
    messages.push({ role: "assistant", content: message.content });
    if (message.stop_reason !== "pause_turn") {
      if (nudged) break;
      nudged = true;
      messages.push({ role: "user", content: `Call ${SUBMIT_TOOL_NAME} with your estimate now.` });
    }
  }
  throw new FuelInferenceError("no_estimate", "anthropic");
}

// --- ChatGPT (Responses API on the person's ChatGPT connection) ------------------

function chatGptFailure(err: unknown): FuelInferenceError {
  if (err instanceof FuelInferenceError) return err;
  if (err instanceof ChatGptAuthError) {
    return new FuelInferenceError(
      err.reason === "unavailable" ? "unavailable" : "provider_reauthorization_required",
      "chatgpt",
    );
  }
  if (err instanceof ChatGptRequestError) {
    const map: Record<string, FuelInferenceReason> = {
      reauthorization_required: "provider_reauthorization_required",
      quota: "quota",
      rate_limited: "rate_limited",
      model_unavailable: "model_unavailable",
    };
    return new FuelInferenceError(map[err.reason] ?? "unavailable", "chatgpt");
  }
  return new FuelInferenceError("unavailable", "chatgpt");
}

async function estimateWithChatGpt(
  userId: number,
  model: string,
  req: EstimateRequest,
  progress: ProgressFn,
  signal?: AbortSignal,
): Promise<EstimateResult> {
  const content: Record<string, unknown>[] = [
    ...req.photos.map((p) => ({
      type: "input_image",
      image_url: `data:${p.mimeType};base64,${p.bytes.toString("base64")}`,
      detail: "auto",
    })),
    { type: "input_text", text: requestText(req) },
  ];
  const submit = {
    type: "function",
    name: SUBMIT_TOOL_NAME,
    description: SUBMIT_DESCRIPTION,
    parameters: ESTIMATE_SCHEMA,
    strict: true,
  };
  const request = (withSearch: boolean) => ({
    model,
    instructions: SYSTEM_PROMPT,
    input: [{ role: "user", content }],
    tools: withSearch ? [{ type: "web_search" }, submit] : [submit],
    tool_choice: "auto",
    parallel_tool_calls: false,
  });

  progress(firstLine(req));
  let output: Record<string, unknown>[];
  try {
    try {
      ({ output } = await streamChatGptResponse(userId, request(true), () => undefined, signal));
    } catch (err) {
      // A plan that can't use hosted web search still has the model's own
      // knowledge and the photo. Retry once without the search tool.
      if (!(err instanceof ChatGptRequestError) || err.status !== 400) throw err;
      log.info({ code: err.code }, "chatgpt estimate retrying without web search");
      ({ output } = await streamChatGptResponse(userId, request(false), () => undefined, signal));
    }
  } catch (err) {
    signal?.throwIfAborted();
    throw chatGptFailure(err);
  }
  for (const item of output) {
    if (item.type !== "web_search_call") continue;
    const query = str(apiObject(item.action).query, 90);
    if (query) progress(`Searched “${query}”.`);
  }
  const call = output.find((item) => item.type === "function_call" && item.name === SUBMIT_TOOL_NAME);
  if (!call || typeof call.arguments !== "string") throw new FuelInferenceError("no_estimate", "chatgpt");
  let parsed: unknown;
  try {
    parsed = JSON.parse(call.arguments);
  } catch {
    throw new FuelInferenceError("no_estimate", "chatgpt");
  }
  // The Responses output here carries no result URLs to check a link against.
  return { ...normalizeEstimate(parsed, null), provider: "chatgpt", model };
}

// --- entry point -----------------------------------------------------------------

export async function estimateFood(
  userId: number,
  req: EstimateRequest,
  progress: ProgressFn = () => undefined,
  signal?: AbortSignal,
): Promise<EstimateResult> {
  const selection = resolveCoachProvider(userId);
  if (selection.provider === "anthropic") {
    return estimateWithAnthropic(userId, selection.model, req, progress, signal);
  }
  if (selection.provider === "chatgpt") {
    return estimateWithChatGpt(userId, selection.model, req, progress, signal);
  }
  throw new FuelInferenceError("provider_unsupported", selection.provider);
}
