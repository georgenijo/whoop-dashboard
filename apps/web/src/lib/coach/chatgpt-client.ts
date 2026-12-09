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

export class ChatGptRequestError extends Error {
  constructor(
    readonly reason: ChatGptFailure,
    readonly status?: number,
    readonly code?: string,
    readonly requestId?: string,
  ) {
    super(failureMessages[reason]);
    this.name = "ChatGptRequestError";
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

function requestError(response: Response, body: unknown): ChatGptRequestError {
  const code = identifier(apiObject(body).code);
  let reason: ChatGptFailure = "unavailable";
  if (code === "subscription_sharing_usage_limit_exceeded") reason = "quota";
  else if (response.status === 401 || code === "subscription_sharing_invalid_user") reason = "reauthorization_required";
  else if (code === "model_not_found") reason = "model_unavailable";
  else if (response.status === 403 || code === "subscription_sharing_user_not_eligible" || code === "subscription_sharing_unsupported_capability") reason = "restricted";
  else if (response.status === 429 || code === "rate_limit_exceeded") reason = "rate_limited";
  const requestId = identifier(response.headers.get("x-request-id"));
  log.warn({ reason, status: response.status, code, request_id: requestId }, "ChatGPT plan request failed");
  return new ChatGptRequestError(reason, response.status, code, requestId);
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
  } catch {
    throw new ChatGptRequestError("unavailable");
  }
  if (!response.ok) {
    const body = apiObject(await response.json().catch(() => null));
    throw requestError(response, body.error);
  }
  return response;
}

type CachedCatalog = { token: string; expiresAt: number; models: ChatGptModel[] };
let cachedCatalog: CachedCatalog | undefined;
let blockedBearer: { token: string; retryAfter: number } | undefined;

function invalidateCatalog(token: string) {
  if (cachedCatalog?.token === token) cachedCatalog = undefined;
}

async function recoverRejectedBearer(userId: number, token: string): Promise<string> {
  invalidateCatalog(token);
  return getChatGptAccessToken(userId, token);
}

async function fetchWithRenewal(userId: number, path: string, token: string, init: RequestInit) {
  if (blockedBearer?.token === token && blockedBearer.retryAfter > Date.now()) {
    throw new ChatGptRequestError("unavailable");
  }
  try {
    return { response: await chatGptFetch(path, token, init), token };
  } catch (error) {
    if (!(error instanceof ChatGptRequestError) || error.status !== 401) throw error;
    init.signal?.throwIfAborted();
    const replacement = await recoverRejectedBearer(userId, token);
    try {
      if (replacement === token) throw error;
      return { response: await chatGptFetch(path, replacement, init), token: replacement };
    } catch (retryError) {
      if (!(retryError instanceof ChatGptRequestError) || retryError.status !== 401) throw retryError;
      invalidateCatalog(replacement);
      // OAuth accepted the grant but the fresh access token still failed API
      // admission. Keep the grant and avoid repeatedly rotating it on errors.
      blockedBearer = { token: replacement, retryAfter: Date.now() + 60_000 };
      throw new ChatGptRequestError("unavailable", retryError.status, retryError.code, retryError.requestId);
    }
  }
}

export async function listChatGptModels(userId: number): Promise<ChatGptModel[]> {
  // Check the account binding before reading the cache. A replacement login
  // also changes the bearer, so it immediately gets its own model list.
  const token = await getChatGptAccessToken(userId);
  if (cachedCatalog?.token === token && cachedCatalog.expiresAt > Date.now()) return cachedCatalog.models;
  const { response, token: catalogToken } = await fetchWithRenewal(userId, "/models", token, { signal: AbortSignal.timeout(30_000) });
  const { models } = apiObject(await response.json().catch(() => null));
  if (!Array.isArray(models)) throw new ChatGptRequestError("unavailable");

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
  const catalog = [...visible.values()];
  cachedCatalog = { token: catalogToken, models: catalog, expiresAt: Date.now() + 60_000 };
  return catalog;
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
    throw new ChatGptRequestError("unavailable");
  }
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
    const reader = response.body?.getReader();
    if (!reader) throw new ChatGptRequestError("unavailable");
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
            const error = requestError(response, result.error ?? event);
            if (error.reason === "reauthorization_required") {
              // An accepted stream may already have emitted visible text.
              // Renew for the next turn without replaying this request.
              requestSignal.throwIfAborted();
              await recoverRejectedBearer(userId, responseToken);
              throw new ChatGptRequestError("unavailable");
            }
            throw error;
          }
          if ((event.type === "response.output_text.delta" || event.type === "response.refusal.delta") && typeof event.delta === "string") {
            onText(event.delta);
          }
          separator = /\r?\n\r?\n/.exec(buffer);
        }
        if (buffer.length > MAX_EVENT_CHARS) throw new ChatGptRequestError("unavailable");
      }
    } finally {
      await reader.cancel().catch(() => undefined);
      reader.releaseLock();
    }
  } catch (error) {
    signal?.throwIfAborted();
    if (error instanceof ChatGptRequestError || error instanceof ChatGptAuthError) throw error;
    throw new ChatGptRequestError("unavailable");
  }
  throw new ChatGptRequestError("unavailable");
}
