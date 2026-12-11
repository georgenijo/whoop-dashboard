import "server-only";
import Anthropic from "@anthropic-ai/sdk";
import type { AuthSource } from "@/lib/auth";
import {
  addChatLog,
  addChatMessages,
  getUserSettings,
  setChatThreadContext,
  setChatThreadTitle,
  type ChatMessageInsert,
  type ChatThreadContext,
} from "@/lib/db";
import type { ApiKeyOrigin } from "./api-key";
import { chatGptFailureDetails } from "./chatgpt-client";
import { classifyChatError, type ClassifiedChatError } from "./error-mapping";
import { resolveCatalogModel } from "./model-resolution";
import {
  type DetailState,
  type RunAnthropicOptions,
  type Usage,
  textFromContent,
} from "./loop";
import { titleModel } from "./model-defaults";
import { TITLE_SYSTEM_PROMPT } from "./prompts";
import { localDate, resolveCoachTimeZone } from "./local-time";
import {
  anthropicReasoningConfig,
  modelPrefForSelection,
  resolveCoachProvider,
  type CoachModelSelection,
  type CoachProvider,
} from "./provider";
import { deriveTitleFromText } from "./title";
import { type ToolDetail, chatLogToolSummaries } from "./tools";
import { runCoachProviderTurn } from "./provider-runner";
import { CoachStatusStream } from "./status-stream";
import { CoachWorkLogCollector } from "./work-log";
import {
  type CoachRoutingReceipt,
  coachTurnRoutingMode,
  recentUserTextsFromBlocks,
  shadowRouteCoachTurn,
} from "./turn-router";
import type { CoachWorkLog } from "./work-log-types";
import {
  acquireGenerationLock, classifyGenerationError, clearGenerationFailure,
  GENERATION_CLIENT_OPTIONS, GENERATION_DEADLINE_MS, recordGenerationFailure,
} from "@/lib/ai-generation";
import { releaseSettingLock } from "@/lib/db/settings";
import type {
  CoachConversationMessage,
  CoachUserTurn,
} from "./image-types";
import {
  CoachPresentationStreamFilter,
  extractCoachPresentation,
  type CoachPresentationBlock,
} from "./presentation";

export type CoachTurnHandle = {
  readonly accumulator: ChatMessageInsert[];
  markCommitted: () => void;
  flushAborted: () => void;
};

/**
 * `model` is the "<provider>:<model>" running the turn, stamped on the
 * stopped turn's assistant rows like on a finished or failed one.
 */
export function createCoachTurnHandle(threadId: number, model: string | null = null): CoachTurnHandle {
  const accumulator: ChatMessageInsert[] = [];
  let flushed = false;
  return {
    accumulator,
    markCommitted: () => {
      flushed = true;
    },
    flushAborted: () => {
      if (flushed) return;
      flushed = true;
      if (accumulator.length === 0) return;
      addChatMessages(threadId, accumulator, "aborted", model);
    },
  };
}

const PROVIDER_NAMES: Record<CoachProvider, string> = {
  anthropic: "Claude",
  cursor: "Cursor",
  chatgpt: "ChatGPT",
};

/**
 * Plain-language body of the assistant row stored for a failed turn. It is
 * what history shows on every client, including one whose connection dropped
 * before the SSE `error` event.
 */
export function failedTurnMessage(classified: ClassifiedChatError, provider?: CoachProvider): string {
  const actionable =
    classified.kind === "bad_api_key" ||
    classified.kind === "quota_exceeded" ||
    classified.reason === "missing_key" ||
    classified.reason === "provider_reauthorization_required" ||
    classified.reason === "chatgpt_usage_limit" ||
    classified.reason === "out_of_memory" ||
    classified.reason === "model_unavailable";
  const who = provider ? PROVIDER_NAMES[provider] : "The model";
  const busy =
    classified.reason === "overloaded" ||
    classified.kind === "overloaded" ||
    classified.kind === "rate_limited";
  const unreachable = classified.reason === "network" || classified.kind === "network_error";
  // Name the provider and what happened in plain words; a raw upstream
  // message (status codes, JSON) never reaches history.
  const why =
    classified.reason === "timeout"
      ? `${who} took too long to answer.`
      : actionable
        ? classified.message
        : busy
          ? `${who} was busy and couldn't answer.`
          : unreachable
            ? `Coach couldn't reach ${who}.`
            : `${who} couldn't finish this reply.`;
  return `This reply didn't finish. ${why} Send your message again to retry.`;
}

/**
 * Make a failed turn terminal in thread history: the user's prompt plus an
 * `error` assistant row. Without it a client that lost the SSE connection
 * never learns the turn ended. Never throws; the original failure must still
 * reach the caller.
 */
function persistFailedCoachTurn(
  threadId: number,
  turn: CoachUserTurn,
  classified: ClassifiedChatError,
  handle: CoachTurnHandle | undefined,
  selection: CoachModelSelection,
): void {
  try {
    const notice = failedTurnMessage(classified, selection.provider);
    addChatMessages(
      threadId,
      [
        {
          role: "user",
          content: turn.displayText,
          blocks: turn.displayText ? [{ type: "text", text: turn.displayText }] : [],
          attachments: turn.images,
        },
        {
          role: "assistant",
          content: notice,
          // Non-null blocks: history queries hide rows whose blocks are NULL.
          blocks: [{ type: "text", text: notice }],
        },
      ],
      "error",
      modelPrefForSelection(selection),
    );
    // The turn is stored; a later disconnect must not also flush the partial
    // accumulator as an aborted turn.
    handle?.markCommitted();
  } catch (err) {
    console.warn("[coach] failed-turn persist failed", {
      thread_id: threadId,
      err: err instanceof Error ? err.message : String(err),
    });
  }
}

export async function runAndPersistCoachTurn(
  userId: number,
  thread: { id: number },
  turn: CoachUserTurn,
  conversation: CoachConversationMessage[],
  days: number | null,
  source: AuthSource,
  apiKey: string,
  apiKeyOrigin: ApiKeyOrigin,
  { selection = resolveCoachProvider(userId), ...options }: RunAnthropicOptions & {
    selection?: CoachModelSelection;
  } = {},
  handle?: CoachTurnHandle
): Promise<{
  reply: string;
  workLog: CoachWorkLog;
  presentationBlocks: CoachPresentationBlock[];
  context: ChatThreadContext | null;
}> {
  const startedAt = new Date().toISOString();
  const startMs = Date.now();
  const promptPreview = turn.displayText
    ? turn.displayText.slice(0, 200)
    : `[image message: ${turn.images.length} attachments]`;
  const toolDetails: ToolDetail[] = [];
  const usage: Usage = {
    input_tokens_total: 0,
    output_tokens_total: 0,
    cache_creation_input_tokens_total: 0,
    cache_read_input_tokens_total: 0,
    calls: 0,
  };
  const detailState: DetailState = { iterations: 0 };
  const accumulator = handle?.accumulator;
  const workLogCollector = new CoachWorkLogCollector();
  const presentationStream = new CoachPresentationStreamFilter();
  // Text before a tool is a status line, not the answer: it is held and sent
  // as `status` until it is clearly the answer (see CoachStatusStream).
  const statusStream =
    options.onTextDelta && options.onStatus
      ? new CoachStatusStream({ text: options.onTextDelta, status: options.onStatus })
      : null;
  const clientTextDelta = statusStream
    ? (text: string) => statusStream.push(text)
    : options.onTextDelta;
  const providerOptions = workLogCollector.wrap({
    ...options,
    onTextDelta: clientTextDelta
      ? (text) => {
          const visibleText = presentationStream.push(text);
          if (visibleText) clientTextDelta(visibleText);
        }
      : undefined,
    onToolUseStart: (event) => {
      statusStream?.toolStarted();
      options.onToolUseStart?.(event);
    },
  });

  // Sanitised failure class for the #444 detector; set only on the error path.
  let errorClass: string | null = null;
  // What the provider reported for a failed turn (status, code, request id,
  // sanitized message); never tokens or user content. Error path only.
  let upstream: Record<string, unknown> | null = null;

  // Issue #489 — shadow routing. Default-off (COACH_TURN_ROUTING unset): no
  // router code runs. In shadow mode the plan is only recorded; the turn still
  // executes on the existing provider path below.
  const routing = computeShadowRouting(turn, conversation, process.env, shadowRoutingTimeZone(userId));

  const buildDetails = () =>
    JSON.stringify({
      ...(errorClass ? { error_class: errorClass } : {}),
      ...(upstream ? { upstream } : {}),
      full_prompt: turn.displayText,
      prompt_chars: turn.displayText.length,
      attachments: turn.images.map(({ id, width, height }) => ({
        id,
        width,
        height,
      })),
      iterations: detailState.iterations,
      tools: chatLogToolSummaries(toolDetails),
      usage,
      thread_id: thread.id,
      provider: selection.provider,
      model: selection.model,
      effort: detailState.effort ?? null,
      ...(detailState.prefetch ? { prefetch: detailState.prefetch } : {}),
      timing: {
        persistence_ms: detailState.persistence_ms ?? null,
        first_text_ms: detailState.first_text_ms ?? null,
        ...(routing ? { router_ms: routing.router_ms } : {}),
      },
      ...(detailState.cursor ? { cursor: detailState.cursor } : {}),
      ...(routing
        ? {
            routing: {
              ...routing,
              observed_tools: [...new Set(toolDetails.map((detail) => detail.name))],
            },
          }
        : {}),
    });

  try {
    const result = await runCoachProviderTurn({
      userId,
      threadId: thread.id,
      selection,
      turn,
      conversation,
      anthropicApiKey: apiKey,
      anthropicApiKeyOrigin: apiKeyOrigin,
      toolDetails,
      usage,
      detailState,
      options: providerOptions,
      accumulator,
    });
    statusStream?.finish();
    detailState.iterations = result.iterations;
    const durationMs = Date.now() - startMs;
    const workLog = workLogCollector.complete(durationMs, toolDetails);
    const presentation = extractCoachPresentation(result.reply);
    for (let index = result.messages.length - 1; index >= 0; index -= 1) {
      const message = result.messages[index];
      if (message?.role === "assistant" && message.content === result.reply) {
        message.content = presentation.reply;
        message.work_log = workLog;
        message.presentation_blocks = presentation.presentationBlocks;
        break;
      }
    }
    const persistenceStartedMs = Date.now();
    addChatMessages(thread.id, result.messages, "complete", modelPrefForSelection(selection));
    detailState.persistence_ms = Date.now() - persistenceStartedMs;
    handle?.markCommitted();
    // Issue #608 — only a completed turn updates the meter; a failed or
    // aborted turn leaves the previous figure in place. No usage reported
    // (or zero) keeps whatever was there rather than writing a fake 0.
    const context: ChatThreadContext | null =
      usage.context_tokens != null && usage.context_tokens > 0
        ? { tokens: usage.context_tokens, approximate: usage.context_approximate === true }
        : null;
    if (context) {
      // The turn is already committed; a failed meter write must not turn it
      // into an error (and a Retry would then duplicate it).
      try {
        setChatThreadContext(userId, thread.id, context);
      } catch (err) {
        console.warn("[coach] context_tokens write failed", {
          thread_id: thread.id,
          err: err instanceof Error ? err.message : String(err),
        });
      }
    }
    addChatLog({
      user_id: userId,
      started_at: startedAt,
      prompt_preview: promptPreview,
      duration_ms: durationMs,
      status: "ok",
      response_length: result.reply.length,
      error_message: null,
      days_context: days,
      type: "api",
      source,
      details: buildDetails(),
      thread_id: thread.id,
    });
    return {
      reply: presentation.reply,
      workLog,
      presentationBlocks: presentation.presentationBlocks,
      context,
    };
  } catch (err) {
    const msg = err instanceof Error ? err.message : String(err);
    let failure: ClassifiedChatError | null = null;
    if (options.signal?.aborted) {
      errorClass = "aborted";
    } else {
      failure = classifyChatError(err);
      errorClass = failure.reason ?? failure.kind;
      upstream = chatGptFailureDetails(err);
    }
    addChatLog({
      user_id: userId,
      started_at: startedAt,
      prompt_preview: promptPreview,
      duration_ms: Date.now() - startMs,
      status: "error",
      response_length: 0,
      error_message: msg.slice(0, 500),
      days_context: days,
      type: "api",
      source,
      details: buildDetails(),
      thread_id: thread.id,
    });
    // A user abort keeps its own path (`flushAborted` stores the partial
    // reply); every other failure is stored so history shows it ended.
    if (failure) persistFailedCoachTurn(thread.id, turn, failure, handle, selection);
    throw err;
  }
}

/** Routing is default-off; the settings read only happens in shadow mode. */
function shadowRoutingTimeZone(userId: number): string | null {
  if (coachTurnRoutingMode(process.env) !== "shadow") return null;
  try {
    return getUserSettings(userId)?.tz ?? null;
  } catch {
    return null;
  }
}

/** Never throws: a routing problem must not affect a live turn. */
export function computeShadowRouting(
  turn: CoachUserTurn,
  conversation: CoachConversationMessage[],
  env: Record<string, string | undefined> = process.env,
  timeZone: string | null = null,
): CoachRoutingReceipt | null {
  if (coachTurnRoutingMode(env) !== "shadow") return null;
  try {
    // Same day frame the Cursor prefetch uses (cursor-loop.ts): the user's
    // own timezone, America/New_York when unknown.
    const today = localDate(new Date(), resolveCoachTimeZone(timeZone));
    return shadowRouteCoachTurn({
      text: turn.displayText,
      hasImages: turn.images.length > 0,
      recentUserTexts: recentUserTextsFromBlocks(conversation),
      today,
    });
  } catch (err) {
    console.warn("[coach] shadow routing failed", {
      err: err instanceof Error ? err.message : String(err),
    });
    return null;
  }
}

export async function titleChatThread(
  userId: number,
  threadId: number,
  firstUserText: string,
  apiKey: string,
): Promise<void> {
  // Prefer an LLM-generated title; fall back to a derived one so a thread is
  // always named even when Anthropic is unavailable. Never throws.
  let title = "";
  const lock = acquireGenerationLock(userId, "title", apiKey);
  if (!lock) {
    const fallback = deriveTitleFromText(firstUserText);
    if (fallback) setChatThreadTitle(threadId, fallback);
    return;
  }
  try {
    const client = new Anthropic({ apiKey, ...GENERATION_CLIENT_OPTIONS });
    // Issue #587 — resolve the configured title model against the account
    // catalog (same-family fallback) and build the reasoning fields through
    // anthropicReasoningConfig so thinking/effort only reached models that
    // accept them. Titles need no reasoning; "off" normalizes to a supported
    // effort when a model rejects disabled thinking.
    const { model, option } = await resolveCatalogModel(apiKey, titleModel());
    const response = await client.messages.create({
      model,
      max_tokens: 30,
      system: TITLE_SYSTEM_PROMPT,
      messages: [
        {
          role: "user",
          content: `Title this conversation: "${firstUserText}"`,
        },
      ],
      ...(option ? anthropicReasoningConfig("off", option, 30) : {}),
    }, { signal: AbortSignal.timeout(GENERATION_DEADLINE_MS) });
    title = textFromContent(response.content)
      .replace(/^['"`]+|['"`]+$/g, "")
      .trim()
      .slice(0, 80);
    if (!title) throw new Error("Empty title response");
    clearGenerationFailure(userId, "title");
  } catch (err) {
    recordGenerationFailure(userId, "title", classifyGenerationError(err), apiKey);
  } finally {
    releaseSettingLock(lock);
  }
  // The reply's own title is already on the thread (`deriveTitleFromText`,
  // written when the turn was stored). The generated one replaces that, and
  // only that: a title the person typed meanwhile stays.
  const derived = deriveTitleFromText(firstUserText);
  if (!title) title = derived;
  if (title) {
    setChatThreadTitle(threadId, title, derived || null);
  }
}
