import { createHash, timingSafeEqual } from "node:crypto";
import { createServer, type IncomingMessage, type Server, type ServerResponse } from "node:http";
import { runTurn, type QueryFn } from "./agent.ts";
import type { ClaudeStatusFn } from "./claude-status.ts";
import { BRIDGE_VERSION, type BridgeConfig } from "./config.ts";
import type { LabTokenValidator } from "./lab-mcp.ts";
import type { ThreadStore } from "./store.ts";

export interface BridgeDeps {
  config: Pick<BridgeConfig, "pairingKey" | "claudeBin" | "claudeConfigDir" | "workDir" | "labServerUrl" | "model">;
  store: ThreadStore;
  query: QueryFn;
  validator: Pick<LabTokenValidator, "check">;
  claudeStatus: ClaudeStatusFn;
  /** Parent environment for Claude child processes (tests pass a fixture). */
  env?: NodeJS.ProcessEnv;
}

const MAX_JSON_BYTES = 1_000_000;
const MAX_DRAIN_BYTES = 25_000_000;
const HEARTBEAT_MS = 15_000;

function digest(value: string): Buffer {
  return createHash("sha256").update(value).digest();
}

/** Constant-time comparison (hashing first makes the lengths equal). */
export function safeEqual(a: string, b: string): boolean {
  return timingSafeEqual(digest(a), digest(b));
}

function sendJson(res: ServerResponse, status: number, body: unknown, headers: Record<string, string> = {}): void {
  const payload = JSON.stringify(body);
  res.writeHead(status, {
    "Content-Type": "application/json; charset=utf-8",
    "Content-Length": Buffer.byteLength(payload),
    "Cache-Control": "no-store",
    ...headers,
  });
  res.end(payload);
}

function sendText(res: ServerResponse, status: number, text: string): void {
  res.writeHead(status, { "Content-Type": "text/plain; charset=utf-8", "Cache-Control": "no-store" });
  res.end(text);
}

class HttpError extends Error {
  status: number;
  constructor(status: number, message: string) {
    super(message);
    this.status = status;
  }
}

async function readJson(req: IncomingMessage): Promise<unknown> {
  const chunks: Buffer[] = [];
  let size = 0;
  for await (const chunk of req) {
    size += (chunk as Buffer).length;
    if (size > MAX_JSON_BYTES) throw new HttpError(413, "Error: request body too large");
    chunks.push(chunk as Buffer);
  }
  try {
    return JSON.parse(Buffer.concat(chunks).toString("utf8"));
  } catch {
    throw new HttpError(400, "Error: request body must be valid JSON");
  }
}

async function drain(req: IncomingMessage): Promise<void> {
  let size = 0;
  for await (const chunk of req) {
    size += (chunk as Buffer).length;
    if (size > MAX_DRAIN_BYTES) {
      req.destroy();
      return;
    }
  }
}

function parseThreadId(value: unknown): number | null {
  if (value === null || value === undefined || value === "") return null;
  const id = typeof value === "number" ? value : typeof value === "string" ? Number(value) : Number.NaN;
  if (!Number.isInteger(id) || id <= 0) throw new HttpError(400, "Error: thread_id must be a positive integer");
  return id;
}

function sse(res: ServerResponse, event: string, data: unknown): void {
  if (res.writableEnded || res.destroyed) return;
  res.write(`event: ${event}\ndata: ${JSON.stringify(data)}\n\n`);
}

export function createBridgeServer(deps: BridgeDeps): Server {
  const { config, store } = deps;
  const activeThreads = new Set<number>();

  async function handleChat(req: IncomingMessage, res: ServerResponse, token: string): Promise<void> {
    const contentType = req.headers["content-type"] ?? "";

    if (/^multipart\/form-data/i.test(contentType)) {
      // Images are not supported on the bridge. Answer in-stream so the app shows a friendly message.
      await drain(req);
      res.writeHead(200, {
        "Content-Type": "text/event-stream; charset=utf-8",
        "Cache-Control": "no-cache, no-transform",
        "X-Accel-Buffering": "no",
      });
      sse(res, "error", {
        kind: "unsupported",
        message: "Image attachments aren't supported by Coach on your own computer yet. Send the question as text instead.",
      });
      res.end();
      return;
    }

    const body = (await readJson(req)) as {
      messages?: Array<{ role?: unknown; content?: unknown }>;
      thread_id?: unknown;
    } | null;
    if (!body || !Array.isArray(body.messages) || body.messages.length === 0) {
      throw new HttpError(400, "Error: messages must include at least one item");
    }
    const last = body.messages[body.messages.length - 1];
    if (!last || last.role !== "user" || typeof last.content !== "string" || !last.content.trim()) {
      throw new HttpError(400, "Error: last message must be a non-empty user message");
    }
    const requestedId = parseThreadId(body.thread_id);
    const thread = requestedId === null ? store.createThread() : store.getThread(requestedId);
    if (!thread) throw new HttpError(404, "Error: thread not found");
    if (activeThreads.has(thread.id)) throw new HttpError(409, "Error: this thread already has a turn in progress");

    const prompt = last.content;
    store.appendMessage(thread, { role: "user", content: prompt });
    activeThreads.add(thread.id);

    const abortController = new AbortController();
    const onClose = () => {
      if (!res.writableEnded) abortController.abort();
    };
    res.on("close", onClose);

    res.writeHead(200, {
      "Content-Type": "text/event-stream; charset=utf-8",
      "Cache-Control": "no-cache, no-transform",
      "X-Accel-Buffering": "no",
      "x-thread-id": String(thread.id),
    });
    res.write(": ready\n\n");
    const heartbeat = setInterval(() => {
      if (!res.writableEnded && !res.destroyed) res.write(": hb\n\n");
    }, HEARTBEAT_MS);
    heartbeat.unref();

    try {
      const events = runTurn(deps.query, {
        config,
        token,
        prompt,
        resumeSessionId: thread.session_id,
        abortController,
        ...(deps.env ? { parentEnv: deps.env } : {}),
      });
      for await (const event of events) {
        switch (event.type) {
          case "session":
            store.setSessionId(thread, event.sessionId);
            break;
          case "text_delta":
            sse(res, "text_delta", { text: event.text });
            break;
          case "tool_use_start":
            sse(res, "tool_use_start", { id: event.id, name: event.name });
            break;
          case "tool_use_end":
            sse(res, "tool_use_end", {
              id: event.id,
              name: event.name,
              duration_ms: event.duration_ms,
              rows: event.rows,
              status: event.status,
              ...(event.error ? { error: event.error } : {}),
            });
            break;
          case "done":
            store.appendMessage(thread, { role: "assistant", content: event.reply, work_log: event.workLog });
            sse(res, "done", {
              reply: event.reply,
              work_log: event.workLog,
              presentation_blocks: [],
              context: null,
            });
            break;
          case "error":
            sse(res, "error", { kind: event.kind, message: event.message });
            break;
        }
      }
    } finally {
      clearInterval(heartbeat);
      activeThreads.delete(thread.id);
      res.off("close", onClose);
      if (!res.writableEnded) res.end();
    }
  }

  async function handleApi(req: IncomingMessage, res: ServerResponse, url: URL): Promise<void> {
    const header = req.headers.authorization ?? "";
    const match = /^Bearer\s+(\S+)$/i.exec(header);
    if (!match) {
      sendJson(res, 401, { error: "unauthorized" });
      return;
    }
    const token = match[1];
    const verdict = await deps.validator.check(token);
    if (verdict === "unauthorized") {
      sendJson(res, 401, { error: "unauthorized" });
      return;
    }
    if (verdict === "unreachable") {
      sendJson(res, 502, { error: "lab_server_unreachable" });
      return;
    }

    const path = url.pathname.replace(/\/+$/, "") || "/";
    const method = req.method ?? "GET";

    if (path === "/api/threads") {
      if (method === "GET") return sendJson(res, 200, store.listThreads());
      if (method === "POST") return sendJson(res, 200, { id: store.createThread().id });
      return sendText(res, 405, "Method not allowed");
    }

    const threadMatch = /^\/api\/threads\/([^/]+)$/.exec(path);
    if (threadMatch) {
      const id = Number(threadMatch[1]);
      if (!Number.isInteger(id) || id <= 0) return sendText(res, 400, "Invalid thread id");
      if (method === "GET") {
        const thread = store.getThread(id);
        if (!thread) return sendText(res, 404, "Thread not found");
        return sendJson(res, 200, { thread: store.threadInfo(thread), messages: thread.messages, context: null });
      }
      if (method === "DELETE") {
        if (activeThreads.has(id)) return sendText(res, 409, "Thread has a turn in progress");
        if (!store.deleteThread(id)) return sendText(res, 404, "Thread not found");
        res.writeHead(204);
        res.end();
        return;
      }
      return sendText(res, 405, "Method not allowed");
    }

    if (path === "/api/chat") {
      if (method !== "POST") return sendText(res, 405, "Method not allowed");
      return handleChat(req, res, token);
    }

    sendText(res, 404, "Not found");
  }

  return createServer((req, res) => {
    const url = new URL(req.url ?? "/", "http://bridge.local");
    const run = async () => {
      if (url.pathname === "/health") {
        if (req.method !== "GET") return sendText(res, 405, "Method not allowed");
        return sendJson(res, 200, { ok: true });
      }

      // Everything else needs the pairing key. Always 403, never 401: the iOS
      // client signs the user out on any 401.
      const presented = req.headers["x-bridge-key"];
      if (typeof presented !== "string" || !safeEqual(presented, config.pairingKey)) {
        if (req.method !== "GET" && req.method !== "HEAD") req.resume();
        return sendJson(res, 403, { error: "forbidden" });
      }

      if (url.pathname === "/status") {
        if (req.method !== "GET") return sendText(res, 405, "Method not allowed");
        const claude = await deps.claudeStatus();
        return sendJson(res, 200, { ok: true, bridgeVersion: BRIDGE_VERSION, claude });
      }
      if (url.pathname === "/api" || url.pathname.startsWith("/api/")) {
        return handleApi(req, res, url);
      }
      sendText(res, 404, "Not found");
    };
    run().catch((err: unknown) => {
      if (res.headersSent) {
        if (!res.writableEnded) res.end();
        return;
      }
      if (err instanceof HttpError) {
        sendText(res, err.status, err.message);
      } else {
        // Never log request content; the error class is enough to debug.
        console.error(`bridge: request failed (${err instanceof Error ? err.name : "error"})`);
        sendJson(res, 500, { error: "bridge_error" });
      }
    });
  });
}
