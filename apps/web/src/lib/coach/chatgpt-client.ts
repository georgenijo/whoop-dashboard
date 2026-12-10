import "server-only";

import { forModule } from "@/lib/logger";
import { ChatGptAuthError, getChatGptAccessToken } from "./chatgpt-auth";

const API = "https://api.openai.com/v1";
const MAX_EVENT_CHARS = 16 * 1024 * 1024;
const log = forModule("coach.chatgpt");

export type ChatGptModel = { id: string; display_name: string };

export type ChatGptFailure =
  | "reauthorization_required"
  | "quota"
  | "restricted"
  | "model_unavailable"
  | "rate_limited"
  | "unavailable";

const failureMessages: Record<ChatGptFailure, string> = {
  reauthorization_required: "Reconnect ChatGPT to use your plan in Coach.",
  quota: "You've reached a ChatGPT plan usage limit. Check Usage in ChatGPT Settings.",
  restricted: "ChatGPT plan usage is unavailable for this account, workspace, or feature.",
  model_unavailable: "That ChatGPT model is unavailable. Choose another model in Coach.",
  rate_limited: "ChatGPT is rate limiting requests. Try again shortly.",
  unavailable: "ChatGPT could not finish the Coach request. Try again shortly.",
};

/**
 * What OpenAI said about a failed request (or, for a local failure, what went
 * wrong), safe to store in chat_logs: identifiers and a sanitized message, never
 * a bearer or the user's content. `status` is the HTTP status; a failure
 * reported inside an accepted stream has `stage: "stream"` and status 200.
 */
export type ChatGptUpstreamDetails = {
  stage?: "http" | "stream" | "network" | "response";
  status?: number;
  type?: string;
  code?: string;
  param?: string;
  requestId?: string;
  message?: string;
};

export class ChatGptRequestError extends Error {
  readonly status?: number;
  readonly code?: string;
  readonly requestId?: string;

  constructor(readonly reason: ChatGptFailure, readonly upstream: ChatGptUpstreamDetails = {}) {
    super(failureMessages[reason]);
    this.name = "ChatGptRequestError";
    this.status = upstream.status;
    this.code = upstream.code;
    this.requestId = upstream.requestId;
  }
}

type ApiObject = Record<string, unknown>;

export function apiObject(value: unknown): ApiObject {
  return value && typeof value === "object" && !Array.isArray(value)
    ? value as ApiObject
    : {};
}

function identifier(value: unknown): string | undefined {
  return typeof value === "string" && /^[\w.-]{1,128}$/.test(value) ? value : undefined;
}

function parameterPath(value: unknown): string | undefined {
  return typeof value === "string" && /^[\w.[\]-]{1,200}$/.test(value) ? value : undefined;
}

const MAX_UPSTREAM_MESSAGE = 300;

/**
 * An upstream error message reduced to what is safe to keep: credentials and
 * long opaque strings are redacted, and a quoted value is kept only when it is
 * a parameter path (`'instructions'`, `'tools[0].type'`), since other quoted
 * values can echo the request's content.
 */
export function sanitizeUpstreamMessage(value: unknown): string | undefined {
  if (typeof value !== "string") return undefined;
  const text = value
    .replace(/\bBearer\s+\S+/gi, "Bearer [redacted]")
    .replace(/\beyJ[\w-]+\.[\w-]+(?:\.[\w-]+)?/g, "[redacted]")
    .replace(/(?<!\w)(['"`])(.*?)\1(?!\w)/g, (match, quote: string, inner: string) =>
      /^[\w.[\]-]{1,80}$/.test(inner) ? match : `${quote}…${quote}`)
    .replace(/[\w.+-]+@[\w-]+(?:\.[\w-]+)+/g, "[email]")
    .replace(/[\w+/=-]{32,}/g, "[redacted]")
    .replace(/\s+/g, " ")
    .trim();
  return text ? text.slice(0, MAX_UPSTREAM_MESSAGE) : undefined;
}

function responseRequestId(response: Response): string | undefined {
  // The Responses endpoint for plan usage answers with x-oai-request-id.
  return identifier(response.headers.get("x-request-id") ?? response.headers.get("x-oai-request-id"));
}

function requestError(response: Response, body: unknown, stage: "http" | "stream"): ChatGptRequestError {
  const error = apiObject(body);
  const code = identifier(error.code);
  let reason: ChatGptFailure = "unavailable";
  if (code === "subscription_sharing_usage_limit_exceeded") reason = "quota";
  else if (response.status === 401 || code === "subscription_sharing_invalid_user") reason = "reauthorization_required";
  else if (code === "model_not_found") reason = "model_unavailable";
  else if (response.status === 403 || code === "subscription_sharing_user_not_eligible" || code === "subscription_sharing_unsupported_capability") reason = "restricted";
  else if (response.status === 429 || code === "rate_limit_exceeded") reason = "rate_limited";
  const upstream: ChatGptUpstreamDetails = {
    stage,
    status: response.status,
    type: identifier(error.type),
    code,
    param: parameterPath(error.param),
    requestId: responseRequestId(response),
    message: sanitizeUpstreamMessage(error.message ?? error.detail),
  };
  log.warn({ reason, ...upstreamLogFields(upstream) }, "ChatGPT plan request failed");
  return new ChatGptRequestError(reason, upstream);
}

function upstreamLogFields(upstream: ChatGptUpstreamDetails) {
  const { requestId, ...rest } = upstream;
  return Object.fromEntries(
    Object.entries({ ...rest, request_id: requestId }).filter(([, value]) => value !== undefined),
  );
}

/**
 * chat_logs details for a failed ChatGPT turn: the failure class plus what
 * OpenAI reported (status, code, param, request id, sanitized message). Null
 * for any other error.
 */
export function chatGptFailureDetails(error: unknown): Record<string, unknown> | null {
  if (error instanceof ChatGptRequestError) {
    return { reason: error.reason, ...upstreamLogFields(error.upstream) };
  }
  if (error instanceof ChatGptAuthError) return { reason: error.reason, stage: "auth" };
  return null;
}

function localFailure(error: unknown): string {
  if (!(error instanceof Error)) return "request failed";
  const cause = apiObject((error as { cause?: unknown }).cause).code;
  return identifier(cause) ? `${error.name} (${cause})` : error.name;
}

async function chatGptFetch(path: string, token: string, init: RequestInit): Promise<Response> {
  let response: Response;
  try {
    response = await fetch(`${API}${path}`, {
      ...init,
      headers: { ...init.headers, Authorization: `Bearer ${token}` },
      cache: "no-store",
      redirect: "error",
    });
  } catch (error) {
    throw new ChatGptRequestError("unavailable", { stage: "network", message: localFailure(error) });
  }
  if (!response.ok) {
    const body = apiObject(await response.json().catch(() => null));
    throw requestError(response, body.error ?? body, "http");
  }
  return response;
}

async function fetchWithRenewal(userId: number, path: string, token: string, init: RequestInit) {
  try {
    return { response: await chatGptFetch(path, token, init), token };
  } catch (error) {
    if (!(error instanceof ChatGptRequestError) || error.status !== 401) throw error;
    init.signal?.throwIfAborted();
    const replacement = await getChatGptAccessToken(userId, token);
    try {
      if (replacement === token) throw error;
      return { response: await chatGptFetch(path, replacement, init), token: replacement };
    } catch (retryError) {
      if (!(retryError instanceof ChatGptRequestError) || retryError.status !== 401) throw retryError;
      // OAuth accepted the grant but the fresh access token still failed API
      // admission. Record the rejection under the same lock as renewal so
      // concurrent calls stop using that bearer and respect the backoff.
      await getChatGptAccessToken(userId, replacement);
      throw new ChatGptRequestError("unavailable", retryError.upstream);
    }
  }
}

export async function listChatGptModels(userId: number): Promise<ChatGptModel[]> {
  const token = await getChatGptAccessToken(userId);
  const { response } = await fetchWithRenewal(userId, "/models", token, { signal: AbortSignal.timeout(30_000) });
  const { models } = apiObject(await response.json().catch(() => null));
  if (!Array.isArray(models)) {
    throw new ChatGptRequestError("unavailable", {
      stage: "response", status: response.status, requestId: responseRequestId(response), message: "model list had no models array",
    });
  }

  const visible = new Map<string, ChatGptModel>();
  for (const value of models) {
    const model = apiObject(value);
    if (
      model.visibility === "list" &&
      typeof model.slug === "string" && /^[\w.][\w.:-]{0,199}$/.test(model.slug) &&
      typeof model.display_name === "string" && model.display_name.trim() &&
      !visible.has(model.slug)
    ) {
      visible.set(model.slug, { id: model.slug, display_name: model.display_name });
    }
  }
  // Always fetch for the current grant. An in-flight response belonging to a
  // rejected bearer cannot seed a cache used by later requests.
  return [...visible.values()];
}

function parseEvent(frame: string): ApiObject {
  const data = frame.split(/\r?\n/)
    .filter((line) => line.startsWith("data:"))
    .map((line) => line.slice(5).replace(/^ /, ""))
    .join("\n");
  if (!data || data === "[DONE]") return {};
  try {
    return apiObject(JSON.parse(data));
  } catch {
    throw new ChatGptRequestError("unavailable", { stage: "stream", message: "stream event was not JSON" });
  }
}

function streamEventError(event: ApiObject, result: ApiObject): unknown {
  if (event.type === "response.incomplete" && !result.error) {
    return { type: event.type, code: apiObject(result.incomplete_details).reason };
  }
  return result.error ?? event.error ?? event;
}

export async function streamChatGptResponse(
  userId: number,
  request: ApiObject,
  onText: (text: string) => void,
  signal?: AbortSignal,
): Promise<{ output: ApiObject[]; usage: ApiObject }> {
  const timeout = AbortSignal.timeout(120_000);
  const requestSignal = signal ? AbortSignal.any([signal, timeout]) : timeout;
  signal?.throwIfAborted();
  const token = await getChatGptAccessToken(userId);
  try {
    const { response, token: responseToken } = await fetchWithRenewal(userId, "/responses", token, {
      method: "POST",
      headers: { "Content-Type": "application/json", Accept: "text/event-stream" },
      body: JSON.stringify({ ...request, store: false, stream: true }),
      signal: requestSignal,
    });
    const streamFailure = (message: string) => new ChatGptRequestError("unavailable", {
      stage: "stream", status: response.status, requestId: responseRequestId(response), message,
    });
    const reader = response.body?.getReader();
    if (!reader) throw streamFailure("response had no body");
    const decoder = new TextDecoder();
    let buffer = "";
    try {
      for (;;) {
        const { done, value } = await reader.read();
        if (done) break;
        requestSignal.throwIfAborted();
        buffer += decoder.decode(value, { stream: true });
        let separator = /\r?\n\r?\n/.exec(buffer);
        while (separator) {
          const event = parseEvent(buffer.slice(0, separator.index));
          buffer = buffer.slice(separator.index + separator[0].length);
          const result = apiObject(event.response);
          if (event.type === "response.completed" && Array.isArray(result.output)) {
            return { output: result.output.map(apiObject), usage: apiObject(result.usage) };
          }
          if (event.type === "response.failed" || event.type === "response.incomplete" || event.type === "error") {
            const error = requestError(response, streamEventError(event, result), "stream");
            if (error.reason === "reauthorization_required") {
              // An accepted stream may already have emitted visible text.
              // Renew for the next turn without replaying this request.
              requestSignal.throwIfAborted();
              await getChatGptAccessToken(userId, responseToken);
              throw new ChatGptRequestError("unavailable", error.upstream);
            }
            throw error;
          }
          if ((event.type === "response.output_text.delta" || event.type === "response.refusal.delta") && typeof event.delta === "string") {
            onText(event.delta);
          }
          separator = /\r?\n\r?\n/.exec(buffer);
        }
        if (buffer.length > MAX_EVENT_CHARS) throw streamFailure("stream event exceeded the size limit");
      }
      throw streamFailure("stream ended before response.completed");
    } finally {
      await reader.cancel().catch(() => undefined);
      reader.releaseLock();
    }
  } catch (error) {
    signal?.throwIfAborted();
    if (error instanceof ChatGptRequestError || error instanceof ChatGptAuthError) throw error;
    throw new ChatGptRequestError("unavailable", { stage: "network", message: localFailure(error) });
  }
}
