import { after } from "next/server";
import {
  createChatThread,
  getChatThreadById,
  getChatThreadConversation,
  getUserSettings,
  setChatThreadTitle,
} from "@/lib/db";
import { requireAuth } from "@/lib/auth";
import {
  type ApiKeyOrigin,
  MissingApiKeyError,
  resolveApiKeyForUser,
} from "@/lib/coach/api-key";
import {
  createCoachTurnHandle,
  runAndPersistCoachTurn,
  titleChatThread,
} from "@/lib/coach/persistence";
import { cursorProviderEnabled, modelPrefForSelection, resolveCoachProvider } from "@/lib/coach/provider";
import { ChatGptAuthError, getChatGptAccessToken } from "@/lib/coach/chatgpt-auth";
import { classifyChatError } from "@/lib/coach/error-mapping";
import { deriveTitleFromText } from "@/lib/coach/title";
import { forModule } from "@/lib/logger";
import {
  ChatImageError,
  MAX_MULTIPART_BODY_BYTES,
  normalizeImageFiles,
} from "@/lib/coach/images";
import type { CoachUserTurn } from "@/lib/coach/image-types";
import { digestTool, toolRange } from "@/lib/coach/tool-digest";
import {
  type ExpectedModel,
  parseExpectedModel,
  savedModelMatches,
} from "@/lib/coach/expected-model";
import {
  assertVaultKeyConfigured,
  VaultMissingKeyError,
} from "@/lib/crypto/vault";

const chatLog = forModule("api.chat");

// Bare SSE comment line. Ignored by both the web (`readChatStream`) and iOS
// (`ChatService`) parsers, but the bytes keep the streaming connection from
// idling out during silent windows — model thinking (Anthropic OR Cursor
// Composer, which streams via a subprocess and goes quiet during startup +
// thinking) and tool execution. Provider-agnostic because it lives here, above
// the provider dispatch, rather than inside a single provider's loop.
const SSE_HEARTBEAT = new TextEncoder().encode(": hb\n\n");
// Flush response headers and acknowledge the accepted turn immediately. SSE
// clients ignore comment frames, while the web/iOS optimistic "Thinking…"
// state now has a live connection instead of waiting for Cursor's first token.
const SSE_READY = new TextEncoder().encode(": ready\n\n");

// Silence watchdog. If no real SSE bytes have gone out for HEARTBEAT_IDLE_MS,
// emit a heartbeat. Reset by every send, so a chatty stream never sees one —
// this is event-driven on the *absence* of activity, not a blind periodic
// timer. 8s gives wide margin under Cloudflare's ~100s idle window and the iOS
// 130s request timeout.
const HEARTBEAT_IDLE_MS = 8000;
const HEARTBEAT_CHECK_MS = 4000;

type ChatMessageInput = { role: "user" | "assistant"; content: string };
type ChatSseEvent =
  | "tool_use_start"
  | "tool_use_end"
  | "tool_progress"
  | "text_delta"
  | "status"
  | "done"
  | "error";

function parseThreadId(value: unknown): number | null {
  if (value === undefined || value === null || value === "") return null;
  const parsed = typeof value === "number" ? value : Number(value);
  return Number.isInteger(parsed) && parsed > 0 ? parsed : NaN;
}

async function parseChatRequest(req: Request): Promise<{
  turn: CoachUserTurn;
  requestedThreadId: number | null;
  days: number | null;
  /** The model the client showed; `undefined` when it didn't say. */
  expectedModel: ExpectedModel | undefined;
}> {
  if (req.headers.get("content-type")?.toLowerCase().startsWith("multipart/form-data")) {
    const contentLength = Number(req.headers.get("content-length"));
    if (
      Number.isFinite(contentLength) &&
      contentLength > MAX_MULTIPART_BODY_BYTES
    ) {
      throw new ChatImageError(
        "request_too_large",
        413,
        "Image request exceeds the 30 MB upload limit.",
      );
    }

    let form: FormData;
    try {
      form = await req.formData();
    } catch {
      throw new ChatImageError(
        "invalid_request",
        400,
        "Request body must be valid multipart form data.",
      );
    }
    const messageValue = form.get("message");
    if (messageValue !== null && typeof messageValue !== "string") {
      throw new ChatImageError("invalid_request", 400, "message must be text.");
    }
    const displayText = messageValue ?? "";
    const imageValues = form.getAll("images");
    if (
      imageValues.some(
        (value) =>
          typeof value === "string" ||
          typeof (value as Blob).arrayBuffer !== "function",
      )
    ) {
      throw new ChatImageError("invalid_request", 400, "images must be files.");
    }
    const files = imageValues as File[];
    if (!displayText.trim() && files.length === 0) {
      throw new ChatImageError(
        "invalid_request",
        400,
        "Enter a message or attach at least one image.",
      );
    }

    const requestedThreadId = parseThreadId(form.get("thread_id"));
    if (Number.isNaN(requestedThreadId as number)) {
      throw new ChatImageError(
        "invalid_request",
        400,
        "thread_id must be a positive integer.",
      );
    }
    const rawDays = form.get("days");
    const days =
      rawDays === null || rawDays === ""
        ? null
        : typeof rawDays === "string" && Number.isInteger(Number(rawDays))
          ? Number(rawDays)
          : Number.NaN;
    if (Number.isNaN(days)) {
      throw new ChatImageError("invalid_request", 400, "days must be an integer.");
    }
    const expectedModel = parseExpectedModel(form.get("expected_model"));
    if (expectedModel === null) {
      throw new ChatImageError("invalid_request", 400, "expected_model is malformed.");
    }

    if (files.length > 0) {
      try {
        assertVaultKeyConfigured();
      } catch (error) {
        if (error instanceof VaultMissingKeyError) {
          throw new ChatImageError(
            "attachment_storage_unavailable",
            503,
            "Encrypted attachment storage is unavailable.",
          );
        }
        throw error;
      }
    }
    const images = await normalizeImageFiles(files);
    return {
      turn: {
        displayText,
        modelText:
          displayText.trim() ||
          "Analyze the attached image(s) and explain what is relevant to my question, health, or training.",
        images,
      },
      requestedThreadId,
      days,
      expectedModel,
    };
  }

  let body: {
    messages: ChatMessageInput[];
    days?: number | null;
    thread_id?: number | string | null;
    expected_model?: unknown;
  };
  try {
    body = await req.json();
  } catch {
    throw new Response("Error: request body must be valid JSON", { status: 400 });
  }

  if (!Array.isArray(body.messages) || body.messages.length === 0) {
    throw new Response("Error: messages must include at least one item", { status: 400 });
  }

  const lastMessage = body.messages[body.messages.length - 1];
  if (
    !lastMessage ||
    lastMessage.role !== "user" ||
    typeof lastMessage.content !== "string" ||
    !lastMessage.content.trim()
  ) {
    throw new Response("Error: last message must be a non-empty user message", { status: 400 });
  }

  const requestedThreadId = parseThreadId(body.thread_id);
  if (Number.isNaN(requestedThreadId as number)) {
    throw new Response("Error: thread_id must be a positive integer", { status: 400 });
  }
  const expectedModel = parseExpectedModel(body.expected_model);
  if (expectedModel === null) {
    throw new Response("Error: expected_model is malformed", { status: 400 });
  }

  return {
    turn: {
      displayText: lastMessage.content,
      modelText: lastMessage.content,
      images: [],
    },
    requestedThreadId,
    days: body.days ?? null,
    expectedModel,
  };
}

function encodeSse(event: ChatSseEvent, data: unknown): Uint8Array {
  const encoder = new TextEncoder();
  return encoder.encode(`event: ${event}\ndata: ${JSON.stringify(data)}\n\n`);
}

function wantsStream(req: Request): boolean {
  const value = new URL(req.url).searchParams.get("stream");
  if (value === null) return true;
  const normalized = value.trim().toLowerCase();
  return normalized === "true" || normalized === "1";
}

function chatStreamResponse(body: BodyInit, threadId: number): Response {
  return new Response(body, {
    headers: {
      "Content-Type": "text/event-stream; charset=utf-8",
      "Cache-Control": "no-cache, no-transform",
      "Connection": "keep-alive",
      "X-Accel-Buffering": "no",
      "x-thread-id": String(threadId),
    },
  });
}

function persistDeterministicTitle(threadId: number, firstUserText: string): void {
  try {
    const title = deriveTitleFromText(firstUserText);
    if (title) setChatThreadTitle(threadId, title);
  } catch (error) {
    // The Coach turn is already persisted at this point. Titling is cosmetic
    // and must never turn a successful reply into an API/SSE failure.
    chatLog.warn(
      {
        thread_id: threadId,
        err: error instanceof Error ? error.message : String(error),
      },
      "deterministic_title_failed",
    );
  }
}

function registerTitleRefinement(
  userId: number,
  threadId: number,
  firstUserText: string,
  apiKey: string | null,
): () => void {
  if (!apiKey) return () => undefined;

  // Register while the Route Handler still owns the request context. The
  // callback runs only after the response completes; the mutable gate prevents
  // failed turns from receiving an LLM-generated title.
  let enabled = false;
  after(() => {
    if (!enabled) return;
    return titleChatThread(userId, threadId, firstUserText, apiKey);
  });
  return () => {
    enabled = true;
  };
}

export async function POST(req: Request) {
  try {
    const { user, source } = await requireAuth(req);
    const { turn, requestedThreadId, days, expectedModel } = await parseChatRequest(req);
    if (req.signal.aborted) return new Response(null, { status: 499 });

    // Provider selection drives which key is mandatory. Anthropic (the
    // default) requires its key up front — a missing key is a configuration
    // failure surfaced as 503, which also keeps the chat_threads table free of
    // empty "ghost" threads. The Cursor provider uses a personal or shared
    // CURSOR_API_KEY and only
    // needs an Anthropic key opportunistically, for auto-titling.
    const settings = getUserSettings(user.id);
    const selection = resolveCoachProvider(user.id, settings);
    const currentModelPref = modelPrefForSelection(selection);
    // Older clients know only the established providers. A ChatGPT plan turn
    // requires confirmation of the model the client is actually displaying.
    if (expectedModel ? !savedModelMatches(expectedModel, { ...settings, model_pref: currentModelPref }) : selection.provider === "chatgpt") {
      return Response.json({
        error: "Your Coach model changed on another device. Choose a model and send again.",
        kind: "upstream_error",
        code: "model_changed",
        reason: "model_changed",
        model_pref: currentModelPref,
      }, { status: 409 });
    }
    if (selection.provider === "cursor" && !cursorProviderEnabled(user.id)) {
      return Response.json({ error: "No Cursor API key configured. Add a key in Settings or choose another provider.", reason: "missing_key", provider: "cursor" }, { status: 503 });
    }
    let apiKey: string | null = null;
    let apiKeyOrigin: ApiKeyOrigin = "env";
    if (selection.provider !== "chatgpt") {
      try {
        const resolved = resolveApiKeyForUser(user.id);
        apiKey = resolved.key;
        apiKeyOrigin = resolved.origin;
      } catch (err) {
        if (!(err instanceof MissingApiKeyError)) throw err;
        if (selection.provider === "anthropic") {
          return Response.json({
            error: "No Anthropic API key configured. Add your own key in Settings, connect ChatGPT, or choose another model.",
            reason: "missing_key",
            provider: "anthropic",
          }, { status: 503 });
        }
        // Cursor provider: Anthropic key is optional (used only for auto-title).
      }
    }

    if (selection.provider === "chatgpt") {
      try {
        await getChatGptAccessToken(user.id);
      } catch (error) {
        if (req.signal.aborted) return new Response(null, { status: 499 });
        if (!(error instanceof ChatGptAuthError)) throw error;
        const classified = classifyChatError(error);
        return Response.json({ error: classified.message, kind: classified.kind, reason: classified.reason, provider: "chatgpt" }, { status: classified.status });
      }
    }
    if (req.signal.aborted) return new Response(null, { status: 499 });

    const thread =
      requestedThreadId == null
        ? createChatThread(user.id)
        : getChatThreadById(user.id, requestedThreadId);
    if (!thread) {
      return new Response("Error: thread not found", { status: 404 });
    }

    const conversation = getChatThreadConversation(user.id, thread.id);
    const shouldAutoTitle =
      !thread.title?.trim() &&
      !conversation.some((message) => message.role === "assistant");
    const titleSeed = turn.displayText.trim()
      ? turn.displayText
      : "Image analysis.";
    const enableTitleRefinement = shouldAutoTitle
      ? registerTitleRefinement(
          user.id,
          thread.id,
          titleSeed,
          turn.displayText.trim() ? apiKey : null,
        )
      : () => undefined;

    if (!wantsStream(req)) {
      try {
        const { reply, workLog, presentationBlocks, context } = await runAndPersistCoachTurn(
          user.id,
          thread,
          turn,
          conversation,
          days,
          source,
          apiKey ?? "",
          apiKeyOrigin,
          { signal: req.signal, selection },
        );
        if (shouldAutoTitle) {
          persistDeterministicTitle(thread.id, titleSeed);
          enableTitleRefinement();
        }
        return Response.json({
          thread_id: thread.id,
          reply,
          work_log: workLog,
          presentation_blocks: presentationBlocks,
          context,
        });
      } catch (err) {
        const classified = classifyChatError(err);
        if (classified.kind !== "bad_api_key") {
          chatLog.error(
            {
              thread_id: thread.id,
              user_id: user.id,
              kind: classified.kind,
              err: err instanceof Error ? err.message : String(err),
            },
            "non-stream turn failed",
          );
        }
        // The failed turn is stored in history, so a new thread needs its title.
        if (shouldAutoTitle) persistDeterministicTitle(thread.id, titleSeed);
        // `provider` lets a client name which provider failed (issue: the
        // iOS banner had Anthropic hardcoded for a Cursor quota error).
        const payload: Record<string, unknown> = {
          error: classified.message,
          kind: classified.kind,
          provider: selection.provider,
        };
        if (classified.origin) payload.origin = classified.origin;
        if (classified.reason) payload.reason = classified.reason;
        return Response.json(payload, { status: classified.status });
      }
    }

    const abortController = new AbortController();
    const signal = AbortSignal.any([req.signal, abortController.signal]);
    const turnHandle = createCoachTurnHandle(thread.id, currentModelPref);
    const relayAbort = () => {
      turnHandle.flushAborted();
      abortController.abort();
    };
    req.signal.addEventListener("abort", relayAbort, { once: true });
    if (req.signal.aborted) relayAbort();

    // Hoisted so cancel() (a sibling of start(), not in its scope) can tear the
    // watchdog down too.
    let heartbeatTimer: ReturnType<typeof setInterval> | undefined;
    let streamClosed = false;

    const stream = new ReadableStream<Uint8Array>({
      async start(controller) {
        let lastActivityMs = Date.now();
        const send = (event: ChatSseEvent, data: unknown) => {
          if (!signal.aborted && !streamClosed) {
            controller.enqueue(encodeSse(event, data));
            lastActivityMs = Date.now();
          }
        };
        const sendHeartbeat = () => {
          if (!signal.aborted && !streamClosed) {
            controller.enqueue(SSE_HEARTBEAT);
            lastActivityMs = Date.now();
          }
        };
        const close = () => {
          streamClosed = true;
          if (heartbeatTimer) clearInterval(heartbeatTimer);
          try {
            controller.close();
          } catch {
            // The client may have already closed the connection.
          }
        };

        controller.enqueue(SSE_READY);
        lastActivityMs = Date.now();

        // Silence watchdog: emit a heartbeat only after the wire has been quiet
        // for HEARTBEAT_IDLE_MS. Every send() resets the clock, so an actively
        // streaming turn never triggers it. Covers whichever provider this turn
        // dispatches to (Anthropic SDK loop or the Cursor subprocess loop).
        heartbeatTimer = setInterval(() => {
          if (streamClosed || signal.aborted) return;
          if (Date.now() - lastActivityMs >= HEARTBEAT_IDLE_MS) sendHeartbeat();
        }, HEARTBEAT_CHECK_MS);

        const toolInputs = new Map<string, unknown>();
        try {
          const { reply, workLog, presentationBlocks, context } = await runAndPersistCoachTurn(
            user.id,
            thread,
            turn,
            conversation,
            days,
            source,
            apiKey ?? "",
            apiKeyOrigin,
            {
              signal,
              selection,
              onTextDelta: (text) => send("text_delta", { text }),
              onStatus: (text) => send("status", { text }),
              onToolUseStart: ({ id, name, input }) => {
                toolInputs.set(id, input);
                const range = toolRange(input);
                send("tool_use_start", { id, name, input, ...(range ? { range } : {}) });
              },
              onToolUseEnd: ({ id, name, duration_ms, rows, status, error, response, digest }) => {
                // Prefer the digest the producer computed from the full result;
                // `response` here may be the 12k-truncated capture.
                const finalDigest =
                  status === "ok"
                    ? (digest ?? digestTool(name, toolInputs.get(id), response))
                    : null;
                toolInputs.delete(id);
                send("tool_use_end", {
                  id,
                  name,
                  duration_ms,
                  rows,
                  status,
                  ...(error ? { error } : {}),
                  ...(response === undefined ? {} : { response }),
                  ...(finalDigest ? { digest: finalDigest } : {}),
                });
              },
              onToolProgress: ({ id, tool, stage, message }) =>
                send("tool_progress", {
                  id,
                  tool,
                  stage,
                  ...(message ? { message } : {}),
                }),
            },
            turnHandle
          );

          if (signal.aborted) {
            close();
            return;
          }

          // Persist a useful title before the terminal event so the client's
          // immediate thread refresh sees it. Optional LLM refinement belongs
          // in Next's post-response lifecycle and must never hold the SSE
          // connection open.
          if (shouldAutoTitle) {
            persistDeterministicTitle(thread.id, titleSeed);
            enableTitleRefinement();
          }
          send("done", {
            reply,
            work_log: workLog,
            presentation_blocks: presentationBlocks,
            // Issue #608 — context-window meter; null when the provider
            // reported no usage (the client keeps its previous figure).
            context,
          });
          close();
          return;
        } catch (err) {
          if (!signal.aborted) {
            const classified = classifyChatError(err);
            // The failed turn is already stored (before this terminal event),
            // so a new thread needs its title like a successful one.
            if (shouldAutoTitle) persistDeterministicTitle(thread.id, titleSeed);
            if (classified.kind !== "bad_api_key") {
              chatLog.error(
                {
                  thread_id: thread.id,
                  user_id: user.id,
                  kind: classified.kind,
                  err: err instanceof Error ? err.message : String(err),
                },
                "stream turn failed",
              );
            }
            try {
              const payload: Record<string, unknown> = {
                kind: classified.kind,
                message: classified.message,
                provider: selection.provider,
                // The status the same failure gets outside a stream, so a
                // client can tell a transient model-catalog outage (503) from
                // a model that is really unavailable (422).
                status: classified.status,
              };
              if (classified.origin) payload.origin = classified.origin;
              if (classified.reason) payload.reason = classified.reason;
              send("error", payload);
            } catch {
              // Nothing useful to send once the SSE response is gone.
            }
          }
          close();
        } finally {
          req.signal.removeEventListener("abort", relayAbort);
        }
      },
      cancel() {
        streamClosed = true;
        if (heartbeatTimer) clearInterval(heartbeatTimer);
        turnHandle.flushAborted();
        abortController.abort();
        req.signal.removeEventListener("abort", relayAbort);
      },
    });

    return chatStreamResponse(stream, thread.id);
  } catch (err) {
    if (err instanceof ChatImageError) {
      return Response.json(
        { error: err.message, code: err.code },
        { status: err.status },
      );
    }
    if (err instanceof Response) return err;
    throw err;
  }
}
