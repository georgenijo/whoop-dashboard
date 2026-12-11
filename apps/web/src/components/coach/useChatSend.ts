"use client";

import {
  newRunningWorkLog,
  parseCoachWorkLog,
  type CoachToolActivity,
  type CoachWorkLog,
} from "@/lib/coach/work-log-types";
import {
  parseCoachPresentationBlocks,
  type CoachPresentationBlock,
} from "@/lib/coach/presentation";
import { useRouter } from "next/navigation";
import { loadFailureFrom, type LoadFailure } from "@/lib/load-failure";
import {
  CONNECTION_LOST_MESSAGE,
  CoachRequestError,
  classifyCoachFailure,
  type CoachTurnError,
} from "./chat-errors";
import {
  useCallback,
  useEffect,
  useRef,
  useState,
  type Dispatch,
  type RefObject,
  type SetStateAction,
} from "react";

export type ChatMessageStatus = "complete" | "aborted" | "error";
export type ChatAttachment = {
  id: string;
  url: string;
  mime_type: "image/jpeg";
  width: number;
  height: number;
  size_bytes: number;
};

export type ComposerAttachment = {
  id: string;
  url: string;
  mime_type: string;
  width?: number;
  height?: number;
  size_bytes: number;
  pending?: boolean;
};

export type PendingChatImage = {
  id: string;
  file: File;
  previewUrl: string;
};

export type ChatMessage = {
  id: number;
  role: "user" | "assistant";
  content: string;
  created_at: string;
  status?: ChatMessageStatus;
  work_log?: CoachWorkLog | null;
  presentation_blocks?: CoachPresentationBlock[];
  attachments: ChatAttachment[];
};

/** Issue #608 — mirrors the server's `ChatThreadContext`. */
export type ThreadContext = {
  tokens: number;
  approximate: boolean;
};

/** Accepts only a well-formed, positive figure; anything else hides the meter. */
export function parseThreadContext(value: unknown): ThreadContext | null {
  if (!isRecord(value)) return null;
  const { tokens, approximate } = value;
  if (typeof tokens !== "number" || !Number.isFinite(tokens) || tokens <= 0) {
    return null;
  }
  return { tokens, approximate: approximate === true };
}

export type ComposerMessage = {
  /**
   * Stable React key: `m:<db id>` for persisted rows, `local:<n>` for an
   * optimistic message until the thread is reloaded from the server.
   */
  clientId: string;
  role: "user" | "assistant";
  content: string;
  /** When the message was written (ISO); a sent question uses the send time. */
  createdAt?: string;
  streaming?: boolean;
  status?: ChatMessageStatus;
  workLog?: CoachWorkLog | null;
  /**
   * What Coach is saying it does while it works ("Pulling this week's
   * recovery."), from the stream's `status` event. Never part of the answer:
   * it is replaced by the next status, folds into the work log's notes when a
   * tool starts, and goes when the answer's first words arrive.
   */
  liveStatus?: string;
  workStartedAt?: number;
  presentationBlocks?: CoachPresentationBlock[];
  attachments?: ComposerAttachment[];
  /** Set when the turn failed; drives the actionable error + Retry. */
  error?: CoachTurnError;
};

/** What a single bubble renders; the list owns the key. */
export type BubbleMessage = Omit<ComposerMessage, "clientId">;

type FailedTurn = { text: string; images: PendingChatImage[] };

/**
 * A message typed while a reply runs. It waits on the page, under the
 * transcript, and sends when Coach answers, as in the app (`ChatSendQueue`).
 * Held in memory only: leaving the conversation drops it.
 */
export type QueuedTurn = {
  id: string;
  text: string;
  images: PendingChatImage[];
  /** The model chosen when it was queued; a different one needs a yes first. */
  modelPref?: string;
};

/** `syncedThreadRef`'s mark for a blank new chat. */
const BLANK = "blank";

type UseChatSendParams = {
  initialMessages: ChatMessage[];
  initialContext?: ThreadContext | null;
  modelPref?: string;
  onModelChanged?: (modelPref: string) => void;
  /** Null: a blank new chat, whose first question makes its thread. */
  threadId: number | null;
  /** The thread the chat route answered in, when it differs from `threadId`. */
  setThreadId: (threadId: number) => void;
  refreshThreads: () => Promise<unknown>;
  setBadApiKey?: (value: boolean) => void;
};

type SendParams = Omit<UseChatSendParams, "initialMessages" | "initialContext"> & {
  /** A completed reply reported the thread's new context size (issue #608). */
  onContext: (threadId: number, context: ThreadContext) => void;
  // Clears the client router cache once a turn has settled (see
  // `sendChatMessage`). Injected so the module-level sender stays hook-free.
  refreshRouter: () => void;
  text: string;
  messages: ComposerMessage[];
  setMessages: Dispatch<SetStateAction<ComposerMessage[]>>;
  setInput: Dispatch<SetStateAction<string>>;
  setLoading: Dispatch<SetStateAction<boolean>>;
  setFinishing: Dispatch<SetStateAction<boolean>>;
  setPreparingImages: Dispatch<SetStateAction<boolean>>;
  pendingImages: PendingChatImage[];
  getPendingImages: () => PendingChatImage[];
  setPendingImages: (images: PendingChatImage[]) => void;
  inputRef: RefObject<HTMLTextAreaElement | null>;
  abortRef: RefObject<AbortController | null>;
  /**
   * Bumped by every new turn, Retry, thread switch, and unmount. Async work
   * checks it to know whether it still owns the transcript; `abortRef` only
   * says whether there is still something for Stop to cancel.
   */
  turnRef: RefObject<number>;
  /** On failure, which images to put back (default: all of this turn's). */
  restoreImages?: PendingChatImage[];
  /** Resending a failed turn: only clear the composer if it still holds that draft. */
  retry?: boolean;
  /**
   * A queued message. The composer may hold the next draft by now, so the send
   * neither clears it nor, on failure, fills it: the question stays on the
   * page with the failure, and Retry resends it.
   */
  fromQueue?: boolean;
  restoreModelConflictDraft: (draft: FailedTurn) => void;
  onTurnFailed: (turn: FailedTurn | null) => void;
};

type ToolStartEvent = { id: string; name: string; input: unknown };
type ToolEndEvent = {
  id: string;
  name: string;
  duration_ms: number | null;
  rows: number | null;
  status: "ok" | "error";
  error?: string;
  response?: unknown;
};
type ToolProgressEvent = {
  id?: string;
  tool: string;
  stage: string;
  message?: string;
};
type StreamHandlers = {
  appendText: (text: string) => void;
  setStatus: (text: string) => void;
  startTool: (event: ToolStartEvent) => void;
  endTool: (event: ToolEndEvent) => void;
  progressTool: (event: ToolProgressEvent) => void;
  done: (
    reply: string,
    workLog: CoachWorkLog | null,
    presentationBlocks: CoachPresentationBlock[],
    context: ThreadContext | null,
  ) => void;
};

let localIdCounter = 0;
function nextLocalId(): string {
  localIdCounter += 1;
  return `local:${localIdCounter}`;
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function updateAssistantMessage(
  setMessages: Dispatch<SetStateAction<ComposerMessage[]>>,
  index: number,
  update: (message: ComposerMessage) => ComposerMessage,
) {
  setMessages((previous) => {
    const current = previous[index];
    if (!current) return previous;
    const next = [...previous];
    next[index] = update(current);
    return next;
  });
}

function appendAssistantText(
  setMessages: Dispatch<SetStateAction<ComposerMessage[]>>,
  index: number,
  text: string,
) {
  updateAssistantMessage(setMessages, index, (message) => ({
    ...message,
    content: `${message.content}${text}`,
    liveStatus: undefined,
  }));
}

function setAssistantStatus(
  setMessages: Dispatch<SetStateAction<ComposerMessage[]>>,
  index: number,
  text: string,
) {
  updateAssistantMessage(setMessages, index, (message) => ({ ...message, liveStatus: text }));
}

function activeWorkLog(message: ComposerMessage): CoachWorkLog {
  return message.workLog ?? newRunningWorkLog();
}

function startAssistantTool(
  setMessages: Dispatch<SetStateAction<ComposerMessage[]>>,
  index: number,
  event: ToolStartEvent,
) {
  updateAssistantMessage(setMessages, index, (message) => {
    const workLog = activeWorkLog(message);
    // What streamed before the tool was narration: a long one the server
    // already sent as text, and the status line it held back.
    const notes = [...workLog.notes, message.content.trim(), message.liveStatus?.trim() ?? ""]
      .filter((note) => note.length > 0);
    const tools = workLog.tools.some((tool) => tool.id === event.id)
      ? workLog.tools
      : [
          ...workLog.tools,
          {
            id: event.id,
            name: event.name,
            input: event.input,
            state: "running" as const,
            status: null,
            duration_ms: null,
            rows: null,
          },
        ];
    return {
      ...message,
      content: "",
      liveStatus: undefined,
      workLog: { ...workLog, notes, tools },
    };
  });
}

function findToolIndex(
  tools: CoachToolActivity[],
  id: string | undefined,
  name: string,
): number {
  if (id) {
    const exact = tools.findIndex((tool) => tool.id === id);
    if (exact >= 0) return exact;
  }
  for (let index = tools.length - 1; index >= 0; index -= 1) {
    const tool = tools[index];
    if (tool.name === name && tool.state === "running") return index;
  }
  return -1;
}

function endAssistantTool(
  setMessages: Dispatch<SetStateAction<ComposerMessage[]>>,
  index: number,
  event: ToolEndEvent,
) {
  updateAssistantMessage(setMessages, index, (message) => {
    const workLog = activeWorkLog(message);
    const tools = [...workLog.tools];
    const toolIndex = findToolIndex(tools, event.id, event.name);
    const completed: CoachToolActivity = {
      ...(toolIndex >= 0
        ? tools[toolIndex]
        : {
            id: event.id,
            name: event.name,
            input: {},
          }),
      state: "complete",
      status: event.status,
      duration_ms: event.duration_ms,
      rows: event.rows,
      ...(event.error ? { error: event.error } : {}),
      ...(event.response === undefined ? {} : { response: event.response }),
    };
    if (toolIndex >= 0) tools[toolIndex] = completed;
    else tools.push(completed);
    return { ...message, workLog: { ...workLog, tools } };
  });
}

function progressAssistantTool(
  setMessages: Dispatch<SetStateAction<ComposerMessage[]>>,
  index: number,
  event: ToolProgressEvent,
) {
  updateAssistantMessage(setMessages, index, (message) => {
    const workLog = activeWorkLog(message);
    const tools = [...workLog.tools];
    const toolIndex = findToolIndex(tools, event.id, event.tool);
    if (toolIndex < 0) return message;
    tools[toolIndex] = {
      ...tools[toolIndex],
      stage: event.stage,
      stage_message: event.message,
    };
    return { ...message, workLog: { ...workLog, tools } };
  });
}

function finishAssistant(
  setMessages: Dispatch<SetStateAction<ComposerMessage[]>>,
  index: number,
  reply: string,
  authoritativeWorkLog: CoachWorkLog | null,
  presentationBlocks: CoachPresentationBlock[],
) {
  updateAssistantMessage(setMessages, index, (message) => ({
    ...message,
    content: reply,
    streaming: false,
    liveStatus: undefined,
    presentationBlocks,
    workLog: authoritativeWorkLog ?? {
      ...activeWorkLog(message),
      status: "complete",
      duration_ms:
        message.workStartedAt == null ? null : Date.now() - message.workStartedAt,
    },
  }));
}

function failAssistant(
  setMessages: Dispatch<SetStateAction<ComposerMessage[]>>,
  index: number,
  error: CoachTurnError,
) {
  updateAssistantMessage(setMessages, index, (message) => ({
    ...message,
    streaming: false,
    error,
    workLog: {
      ...activeWorkLog(message),
      status: "error",
      duration_ms:
        message.workStartedAt == null ? null : Date.now() - message.workStartedAt,
    },
  }));
}

// The user pressed Stop: keep whatever text already arrived and mark it, the
// same way the server persists the partial reply (`status = 'aborted'`).
function stopAssistant(
  setMessages: Dispatch<SetStateAction<ComposerMessage[]>>,
  index: number,
) {
  updateAssistantMessage(setMessages, index, (message) => ({
    ...message,
    streaming: false,
    status: "aborted",
    workLog: {
      ...activeWorkLog(message),
      status: "aborted",
      duration_ms:
        message.workStartedAt == null ? null : Date.now() - message.workStartedAt,
    },
  }));
}

function applyThreadHeader(
  response: Response,
  currentThreadId: number | null,
  setThreadId: (threadId: number) => void,
): number | null {
  const value = response.headers.get("x-thread-id");
  if (!value) return null;
  const nextThreadId = Number(value);
  if (Number.isInteger(nextThreadId) && nextThreadId > 0) {
    if (nextThreadId !== currentThreadId) setThreadId(nextThreadId);
    return nextThreadId;
  }
  return null;
}

function toComposerMessages(messages: ChatMessage[]): ComposerMessage[] {
  return messages.map((message) => {
    const presentationBlocks = parseCoachPresentationBlocks(message.presentation_blocks);
    return {
      clientId: `m:${message.id}`,
      role: message.role,
      content: message.content,
      createdAt: message.created_at,
      status: message.status,
      workLog: message.work_log ?? null,
      ...(presentationBlocks.length > 0 ? { presentationBlocks } : {}),
      attachments: message.attachments,
    };
  });
}

function withoutPendingTurn(messages: ComposerMessage[]): ComposerMessage[] {
  const last = messages.at(-1);
  if (!last?.streaming) return messages;
  const withoutAssistant = messages.slice(0, -1);
  return withoutAssistant.at(-1)?.role === "user"
    ? withoutAssistant.slice(0, -1)
    : withoutAssistant;
}

// A failed turn commits nothing server-side, so its user message only exists
// locally. Drop it (with its error reply) before the next send so a resend --
// Retry, or the restored draft sent again -- doesn't show the question twice.
function withoutFailedTurn(messages: ComposerMessage[]): ComposerMessage[] {
  const last = messages.at(-1);
  if (last?.role !== "assistant" || !last.error || last.error.stored) return messages;
  return messages.at(-2)?.role === "user" ? messages.slice(0, -2) : messages.slice(0, -1);
}

function userCount(messages: ComposerMessage[]): number {
  return messages.filter((message) => message.role === "user").length;
}

type StoredTurn =
  /** History has no trace of the turn: safe to resend. */
  | { kind: "absent" }
  /** The server finished it; only delivery of the reply failed. */
  | { kind: "answered"; messages: ComposerMessage[] }
  /** Stored as interrupted (mid-stream disconnect). Resending would store the prompt twice. */
  | { kind: "interrupted"; messages: ComposerMessage[] }
  /** History couldn't be read, so resending might duplicate it. */
  | { kind: "unknown" };

/**
 * Before a Retry resends, check whether the "failed" turn actually reached
 * the database: the connection can drop after the server commits but before
 * `done` arrives, or mid-stream (the server then persists the partial turn as
 * aborted).
 */
async function storedFailedTurn(
  threadId: number | null,
  base: ComposerMessage[],
  text: string,
): Promise<StoredTurn> {
  // A blank chat whose first send never heard back has no thread to read.
  if (threadId === null) return { kind: "absent" };
  const persisted = await refreshPersistedMessages(threadId);
  if (!persisted) return { kind: "unknown" };
  // Fewer stored prompts than we already show means the read can't be trusted
  // (the history route degrades a failed DB read to an empty list).
  if (userCount(persisted) < userCount(base)) return { kind: "unknown" };
  if (userCount(persisted) === userCount(base)) return { kind: "absent" };
  const lastUserIndex = persisted.findLastIndex((message) => message.role === "user");
  // Multipart uploads can store CRLF line endings for a typed LF draft.
  const normalize = (value: string) => value.replace(/\r\n?/g, "\n").trim();
  if (normalize(persisted[lastUserIndex]?.content ?? "") !== normalize(text)) {
    return { kind: "absent" };
  }
  const reply = persisted[lastUserIndex + 1];
  // The server stored the failure itself (user prompt + error row): nothing
  // answered it, so a resend is the right move.
  if (reply?.status === "error") return { kind: "absent" };
  return reply?.role === "assistant" && reply.status !== "aborted"
    ? { kind: "answered", messages: persisted }
    : { kind: "interrupted", messages: persisted };
}

const INTERRUPTED_TURN_ERROR: CoachTurnError = {
  errorClass: "network",
  detail:
    "The connection dropped mid-reply. Your message and whatever arrived were saved, so ask again to continue.",
  retryable: false,
  stored: true,
};

// Show a stored interrupted turn as stored, with a notice (and no Retry,
// since resending would store the prompt a second time).
function markInterrupted(messages: ComposerMessage[]): ComposerMessage[] {
  const last = messages.at(-1);
  if (last?.role === "assistant") {
    return [...messages.slice(0, -1), { ...last, error: INTERRUPTED_TURN_ERROR }];
  }
  return [
    ...messages,
    { clientId: nextLocalId(), role: "assistant", content: "", error: INTERRUPTED_TURN_ERROR },
  ];
}

async function postMessage(
  userMessage: ComposerMessage,
  images: PendingChatImage[],
  threadId: number | null,
  modelPref: string | undefined,
  signal: AbortSignal,
): Promise<Response> {
  if (images.length > 0) {
    const formData = new FormData();
    formData.set("message", userMessage.content);
    if (threadId !== null) formData.set("thread_id", String(threadId));
    formData.set("days", "9999");
    if (modelPref) formData.set("expected_model", JSON.stringify({ model_pref: modelPref }));
    for (const image of images) {
      formData.append("images", image.file);
    }
    return fetch("/api/chat", {
      method: "POST",
      body: formData,
      signal,
    });
  }

  return fetch("/api/chat", {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({
      messages: [{ role: userMessage.role, content: userMessage.content }],
      // Absent for a blank chat: the route answers in a new thread.
      ...(threadId !== null ? { thread_id: threadId } : {}),
      expected_model: modelPref ? { model_pref: modelPref } : undefined,
      days: 9999,
    }),
    signal,
  });
}

async function refreshPersistedMessages(
  threadId: number,
): Promise<ComposerMessage[] | null> {
  try {
    const response = await fetch(
      `/api/chat/history?thread_id=${encodeURIComponent(threadId)}`,
      { cache: "no-store" },
    );
    if (!response.ok) return null;
    return toComposerMessages((await response.json()) as ChatMessage[]);
  } catch {
    return null;
  }
}

/**
 * Thread switch: the transcript plus its context-window figure in one
 * request (`include=context`, issue #608).
 */
async function loadThread(
  threadId: number,
): Promise<{ messages: ComposerMessage[]; context: ThreadContext | null } | { failure: LoadFailure }> {
  const online = typeof navigator === "undefined" || navigator.onLine !== false;
  try {
    const response = await fetch(
      `/api/chat/history?thread_id=${encodeURIComponent(threadId)}&include=context`,
      { cache: "no-store" },
    );
    if (!response.ok) return { failure: loadFailureFrom(response.status, { online }) };
    const body = (await response.json()) as unknown;
    // A bare array is the pre-#608 body shape; treat it as "no figure".
    if (Array.isArray(body)) {
      return { messages: toComposerMessages(body as ChatMessage[]), context: null };
    }
    if (!isRecord(body) || !Array.isArray(body.messages)) return { failure: "server" };
    return {
      messages: toComposerMessages(body.messages as ChatMessage[]),
      context: parseThreadContext(body.context),
    };
  } catch {
    // No answer at all: offline, or the request never got through.
    return { failure: loadFailureFrom(null, { online }) };
  }
}

async function responseError(response: Response): Promise<CoachRequestError> {
  const body = await response.text();
  try {
    const parsed = JSON.parse(body) as unknown;
    if (isRecord(parsed) && typeof parsed.error === "string") {
      return new CoachRequestError(parsed.error, {
        kind: parsed.kind,
        reason: parsed.reason,
        status: response.status,
        modelPref: typeof parsed.model_pref === "string" ? parsed.model_pref : undefined,
      });
    }
  } catch {
    // Plain-text errors remain valid for legacy and infrastructure responses.
  }
  return new CoachRequestError(body || `Server error ${response.status}`, {
    status: response.status,
  });
}

function releasePreviewUrls(images: PendingChatImage[]) {
  for (const image of images) URL.revokeObjectURL(image.previewUrl);
}

type ComposerImages = Pick<SendParams, "getPendingImages" | "setPendingImages">;

function removeSentImages(params: ComposerImages, sent: PendingChatImage[]) {
  if (sent.length === 0) return;
  const sentIds = new Set(sent.map((image) => image.id));
  const current = params.getPendingImages();
  if (current.some((image) => sentIds.has(image.id))) {
    params.setPendingImages(current.filter((image) => !sentIds.has(image.id)));
  }
}

// A failed send puts its images back in the composer (ahead of anything the
// user attached since), without duplicating any that are still there, and
// never past the 3-image limit.
function restoreDraftImages(params: ComposerImages, draft: PendingChatImage[]) {
  if (draft.length === 0) return;
  const current = params.getPendingImages();
  const currentIds = new Set(current.map((image) => image.id));
  const restored = draft
    .filter((image) => !currentIds.has(image.id))
    .slice(0, Math.max(0, 3 - current.length));
  if (restored.length > 0) params.setPendingImages([...restored, ...current]);
}

function restoreDraftIfEmpty(
  setInput: Dispatch<SetStateAction<string>>,
  draftText: string,
) {
  setInput((current) => (current === "" ? draftText : current));
}

function optimisticAttachments(
  images: PendingChatImage[],
): ComposerAttachment[] {
  return images.map((image) => ({
    id: image.id,
    url: image.previewUrl,
    mime_type: image.file.type,
    size_bytes: image.file.size,
    pending: true,
  }));
}

async function yieldForPreparingState(images: PendingChatImage[]) {
  if (images.length === 0 || typeof requestAnimationFrame !== "function") return;
  await new Promise<void>((resolve) => {
    requestAnimationFrame(() => resolve());
  });
}

function parseSsePayload(event: string, data: string): Record<string, unknown> {
  try {
    const payload = JSON.parse(data) as unknown;
    return isRecord(payload) ? payload : {};
  } catch {
    throw new Error(`Invalid Coach stream event: ${event}`);
  }
}

export function workPhaseLabel(
  workLog: CoachWorkLog | null | undefined,
  hasVisibleText = false,
): string | null {
  if (!workLog || workLog.status !== "running") return null;
  const running = [...workLog.tools].reverse().find((tool) => tool.state === "running");
  if (running?.stage_message) return running.stage_message;
  if (running?.stage) return running.stage.replaceAll("_", " ");
  if (running) return `Running ${running.name.replaceAll("_", " ")}…`;
  if (workLog.tools.length > 0) return "Analyzing results…";
  if (hasVisibleText) return "Writing response…";
  return "Thinking…";
}

async function readChatStream(
  response: Response,
  handlers: StreamHandlers,
): Promise<void> {
  if (!response.body) throw new Error("Coach stream did not include a response body");

  const reader = response.body.getReader();
  const decoder = new TextDecoder();
  let buffer = "";
  let eventName = "message";
  let dataLines: string[] = [];
  let sawDone = false;

  const dispatch = () => {
    const event = eventName;
    const data = dataLines.join("\n");
    eventName = "message";
    dataLines = [];
    if (!data) return;

    const payload = parseSsePayload(event, data);
    if (event === "text_delta") {
      if (typeof payload.text === "string") handlers.appendText(payload.text);
    } else if (event === "status") {
      if (typeof payload.text === "string") handlers.setStatus(payload.text);
    } else if (event === "tool_use_start" && typeof payload.name === "string") {
      handlers.startTool({
        id:
          typeof payload.id === "string"
            ? payload.id
            : `legacy:${payload.name}:${Date.now()}`,
        name: payload.name,
        input: payload.input ?? {},
      });
    } else if (event === "tool_use_end" && typeof payload.name === "string") {
      handlers.endTool({
        id: typeof payload.id === "string" ? payload.id : "",
        name: payload.name,
        duration_ms:
          typeof payload.duration_ms === "number" ? payload.duration_ms : null,
        rows:
          typeof payload.rows === "number" || payload.rows === null
            ? payload.rows
            : null,
        status: payload.status === "error" ? "error" : "ok",
        ...(typeof payload.error === "string" ? { error: payload.error } : {}),
        ...(Object.hasOwn(payload, "response") ? { response: payload.response } : {}),
      });
    } else if (
      event === "tool_progress" &&
      typeof payload.tool === "string" &&
      typeof payload.stage === "string"
    ) {
      handlers.progressTool({
        ...(typeof payload.id === "string" ? { id: payload.id } : {}),
        tool: payload.tool,
        stage: payload.stage,
        ...(typeof payload.message === "string" ? { message: payload.message } : {}),
      });
    } else if (event === "done") {
      sawDone = true;
      handlers.done(
        typeof payload.reply === "string" ? payload.reply : "",
        parseCoachWorkLog(payload.work_log),
        parseCoachPresentationBlocks(payload.presentation_blocks),
        parseThreadContext(payload.context),
      );
    } else if (event === "error") {
      throw new CoachRequestError(
        typeof payload.message === "string"
          ? payload.message
          : "Coach stream failed",
        {
          kind: payload.kind,
          reason: payload.reason,
          status: typeof payload.status === "number" ? payload.status : undefined,
        },
      );
    }
  };

  const processLine = (line: string) => {
    if (line === "") {
      dispatch();
      return;
    }
    if (line.startsWith(":")) return;
    const colonIndex = line.indexOf(":");
    const field = colonIndex === -1 ? line : line.slice(0, colonIndex);
    let value = colonIndex === -1 ? "" : line.slice(colonIndex + 1);
    if (value.startsWith(" ")) value = value.slice(1);
    if (field === "event") eventName = value;
    if (field === "data") dataLines.push(value);
  };

  const consume = (chunk: string) => {
    buffer += chunk;
    const lines = buffer.split(/\r\n|\r|\n/);
    buffer = lines.pop() ?? "";
    for (const line of lines) processLine(line);
  };

  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      consume(decoder.decode(value, { stream: true }));
    }
    const tail = decoder.decode();
    if (tail) consume(tail);
    if (buffer) processLine(buffer);
  } finally {
    reader.releaseLock();
  }
  if (!sawDone) throw new Error(CONNECTION_LOST_MESSAGE);
}

async function sendChatMessage(params: SendParams) {
  if (!params.text.trim() && params.pendingImages.length === 0) return;
  if (params.abortRef.current) return;
  params.setBadApiKey?.(false);
  params.onTurnFailed(null);

  const draftText = params.text;
  const draftImages = params.pendingImages;
  const userMessage: ComposerMessage = {
    clientId: nextLocalId(),
    role: "user",
    content: params.text,
    createdAt: new Date().toISOString(),
    attachments: optimisticAttachments(draftImages),
  };
  const nextMessages = [
    ...withoutFailedTurn(withoutPendingTurn(params.messages)),
    userMessage,
  ];
  params.setMessages(nextMessages);
  params.setLoading(true);
  params.setPreparingImages(draftImages.length > 0);
  if (params.retry) {
    params.setInput((current) => (current === draftText ? "" : current));
  } else if (!params.fromQueue) {
    params.setInput("");
  }
  if (params.inputRef.current && !params.fromQueue) params.inputRef.current.style.height = "auto";

  const controller = new AbortController();
  params.abortRef.current = controller;
  params.turnRef.current += 1;
  const turn = params.turnRef.current;
  const assistantIndex = nextMessages.length;
  const workStartedAt = Date.now();
  params.setMessages((previous) => [
    ...previous,
    {
      clientId: nextLocalId(),
      role: "assistant",
      content: "",
      streaming: true,
      workLog: newRunningWorkLog(),
      workStartedAt,
    },
  ]);
  const isCurrent = () => params.turnRef.current === turn;
  let sessionExpired = false;
  const releaseStop = () => {
    if (params.abortRef.current === controller) params.abortRef.current = null;
  };

  try {
    await yieldForPreparingState(draftImages);
    const response = await postMessage(
      userMessage,
      draftImages,
      params.threadId,
      params.modelPref,
      controller.signal,
    );
    if (!isCurrent()) return;
    params.setPreparingImages(false);
    const responseThreadId =
      applyThreadHeader(response, params.threadId, params.setThreadId) ?? params.threadId;
    if (!response.ok) throw await responseError(response);
    // The images are on their way to the server now; take them out of the
    // composer (by id, so anything added since stays). Their preview URLs
    // stay alive: the optimistic user message still shows them.
    removeSentImages(params, draftImages);

    await readChatStream(response, {
      appendText: (text) =>
        appendAssistantText(params.setMessages, assistantIndex, text),
      setStatus: (text) =>
        setAssistantStatus(params.setMessages, assistantIndex, text),
      startTool: (event) =>
        startAssistantTool(params.setMessages, assistantIndex, event),
      endTool: (event) =>
        endAssistantTool(params.setMessages, assistantIndex, event),
      progressTool: (event) =>
        progressAssistantTool(params.setMessages, assistantIndex, event),
      done: (reply, workLog, presentationBlocks, context) => {
        if (context && isCurrent() && responseThreadId !== null) {
          params.onContext(responseThreadId, context);
        }
        finishAssistant(
          params.setMessages,
          assistantIndex,
          reply,
          workLog,
          presentationBlocks,
        );
        // The reply is complete: nothing left for Stop to cancel. An image
        // turn still swaps in persisted attachment URLs below; Send shows as
        // busy ("Saving images…") rather than silently ignoring a click.
        params.setLoading(false);
        if (draftImages.length > 0) params.setFinishing(true);
      },
    });
    if (!isCurrent()) return;
    if (draftImages.length > 0 && responseThreadId !== null) {
      const persistedMessages = await refreshPersistedMessages(responseThreadId);
      if (!isCurrent()) {
        // Thread switch / unmount: the transcript showing the previews is gone.
        releasePreviewUrls(draftImages);
        return;
      }
      if (persistedMessages) {
        params.setMessages(persistedMessages);
      } else {
        params.setMessages((previous) =>
          previous.map((message) => ({
            ...message,
            attachments: message.attachments?.filter(
              (attachment) => !attachment.pending,
            ),
          })),
        );
      }
    }
    releasePreviewUrls(draftImages);
    void params.refreshThreads();
  } catch (error) {
    // Only this hook aborts the controller: Stop while current, or a thread
    // switch / unmount (which has already bumped `turnRef`). Abort reasons
    // are re-thrown verbatim by fetch/read, so check the signal, not the error.
    if (controller.signal.aborted) {
      releaseStop();
      if (isCurrent()) {
        // Stopped: the turn was sent, so its images leave the composer. Their
        // previews stay alive for the stopped user message.
        removeSentImages(params, draftImages);
        stopAssistant(params.setMessages, assistantIndex);
      } else {
        // Thread switch / unmount: the transcript showing them is gone.
        releasePreviewUrls(draftImages);
      }
      void params.refreshThreads();
      return;
    }
    if (!isCurrent()) return;
    if (error instanceof CoachRequestError && error.info.kind === "bad_api_key") {
      params.setBadApiKey?.(true);
    }
    const failure = classifyCoachFailure(error);
    if (error instanceof CoachRequestError && failure.errorClass === "model_changed" && error.info.modelPref) {
      params.onModelChanged?.(error.info.modelPref);
    }
    sessionExpired = failure.errorClass === "session_expired";
    if (failure.errorClass === "model_changed") {
      params.restoreModelConflictDraft({ text: draftText, images: params.restoreImages ?? draftImages });
    } else if (!params.fromQueue) {
      restoreDraftIfEmpty(params.setInput, draftText);
      restoreDraftImages(params, params.restoreImages ?? draftImages);
    }
    params.onTurnFailed({ text: draftText, images: draftImages });
    failAssistant(params.setMessages, assistantIndex, failure);
  } finally {
    releaseStop();
    if (isCurrent()) {
      params.setLoading(false);
      params.setFinishing(false);
      params.setPreparingImages(false);
      if (!params.fromQueue) params.inputRef.current?.focus();
    }
    // The turn has settled (completed, failed, or aborted), and the server may
    // have persisted messages either way. `staleTimes.dynamic` caches this
    // page's RSC payload, whose `initialMessages` now predates the turn:
    // navigating away and back would remount with the exchange missing.
    // `router.refresh()` clears the client router cache. It is also safe for
    // live state: the hook ignores same-thread `initialMessages` changes.
    // Not after an expired session, though: the refresh would bounce to the
    // sign-in page before the user can copy their restored draft.
    if (!sessionExpired) params.refreshRouter();
  }
}

export function useChatSend({
  initialMessages,
  initialContext = null,
  modelPref,
  onModelChanged,
  threadId,
  setThreadId,
  refreshThreads,
  setBadApiKey,
}: UseChatSendParams) {
  const router = useRouter();
  const refreshRouter = useCallback(() => router.refresh(), [router]);
  const [messages, setMessages] = useState<ComposerMessage[]>(
    toComposerMessages(initialMessages),
  );
  const [input, setInputState] = useState("");
  const inputTextRef = useRef("");
  const setInput = useCallback<Dispatch<SetStateAction<string>>>((value) => {
    const next = typeof value === "function" ? value(inputTextRef.current) : value;
    inputTextRef.current = next;
    setInputState(next);
  }, []);
  const [loading, setLoading] = useState(false);
  const [finishing, setFinishing] = useState(false);
  const [preparingImages, setPreparingImages] = useState(false);
  const [pendingImages, setPendingImagesState] = useState<PendingChatImage[]>([]);
  const [attachmentError, setAttachmentError] = useState<string | null>(null);
  const pendingImagesRef = useRef<PendingChatImage[]>([]);
  const savedDraftsRef = useRef<FailedTurn[]>([]);
  const [savedDraftCount, setSavedDraftCount] = useState(0);
  const [queue, setQueueState] = useState<QueuedTurn[]>([]);
  const queueRef = useRef<QueuedTurn[]>([]);
  const setQueue = useCallback((next: QueuedTurn[]) => {
    queueRef.current = next;
    setQueueState(next);
  }, []);
  // Halted when a reply fails and paused by Stop (even when empty, so a
  // follow-up typed while the stopped reply unwinds waits too). A halted queue
  // never sends by itself: the reader resumes or clears it.
  const [queueHalted, setQueueHalted] = useState(false);
  // Bumped once a turn has fully settled. `loading` drops as soon as the reply
  // completes, before the turn lets go of Stop, so the queue waits for this.
  const [settledTurns, setSettledTurns] = useState(0);
  const inputRef = useRef<HTMLTextAreaElement>(null);
  const abortRef = useRef<AbortController | null>(null);
  const turnRef = useRef(0);
  const threadCacheRef = useRef(new Map<number, ComposerMessage[]>());
  // Issue #608 — context-window figure for the open thread. Null hides the
  // meter: a new thread, or one with no reply recorded since the column
  // existed. Per-thread cache so switching back paints it instantly.
  const [context, setContext] = useState<ThreadContext | null>(initialContext);
  const contextCacheRef = useRef(new Map<number, ThreadContext | null>());
  const threadIdRef = useRef(threadId);
  useEffect(() => {
    threadIdRef.current = threadId;
  }, [threadId]);
  // The thread whose transcript this hook shows; `BLANK` for a new chat and
  // null before the first sync.
  const syncedThreadRef = useRef<number | typeof BLANK | null>(null);
  // A blank chat's first reply names its new thread. That is the same
  // conversation, not a switch: mark it synced first, so the switch effect
  // neither resets the composer nor aborts the reply being streamed.
  const adoptThreadId = useCallback(
    (id: number) => {
      if (syncedThreadRef.current === BLANK) {
        syncedThreadRef.current = id;
        threadIdRef.current = id;
      }
      setThreadId(id);
    },
    [setThreadId],
  );
  const handleContext = useCallback((forThread: number, next: ThreadContext) => {
    contextCacheRef.current.set(forThread, next);
    if (threadIdRef.current === forThread) setContext(next);
  }, []);
  // Sending waits for the selected thread's history, so a new turn is never
  // appended to (or overwritten by) a transcript that is still loading.
  const threadLoadingRef = useRef(false);
  const [threadLoad, setThreadLoad] = useState<"idle" | "loading" | "error">("idle");
  // Why the last conversation load failed, for the failure's sentence.
  const [threadLoadFailure, setThreadLoadFailure] = useState<LoadFailure>("server");
  const retryingRef = useRef(false);
  const messagesRef = useRef(messages);
  const failedTurnRef = useRef<FailedTurn | null>(null);
  const rememberFailedTurn = useCallback((turn: FailedTurn | null) => {
    failedTurnRef.current = turn;
  }, []);
  const activeMessage = [...messages]
    .reverse()
    .find((message) => message.streaming && message.role === "assistant");

  const setPendingImages = useCallback((images: PendingChatImage[]) => {
    pendingImagesRef.current = images;
    setPendingImagesState(images);
  }, []);
  const getPendingImages = useCallback(() => pendingImagesRef.current, []);

  const restoreModelConflictDraft = useCallback((draft: FailedTurn) => {
    // The request never accepted the photo, so it may still be in the
    // composer. Keep it with the text from that request, not a newer draft.
    removeSentImages({ getPendingImages, setPendingImages }, draft.images);
    if (!inputTextRef.current && pendingImagesRef.current.length === 0) {
      setInput(draft.text);
      setPendingImages(draft.images);
      return;
    }
    savedDraftsRef.current.push(draft);
    setSavedDraftCount(savedDraftsRef.current.length);
  }, [getPendingImages, setInput, setPendingImages]);

  const restoreSavedDraft = useCallback(() => {
    if (abortRef.current || inputTextRef.current || pendingImagesRef.current.length > 0) return;
    const draft = savedDraftsRef.current.shift();
    if (!draft) return;
    setInput(draft.text);
    setPendingImages(draft.images);
    setSavedDraftCount(savedDraftsRef.current.length);
    inputRef.current?.focus();
  }, [setInput, setPendingImages]);

  // A reply is running, or messages already wait: a new one joins the queue,
  // so they are asked in the order they were written.
  const enqueue = useCallback(
    (text: string) => {
      const images = pendingImagesRef.current;
      setQueue([...queueRef.current, { id: crypto.randomUUID(), text, images, modelPref }]);
      setInput("");
      // The queued message owns these previews now; they are not released.
      setPendingImages([]);
      setAttachmentError(null);
      if (inputRef.current) inputRef.current.style.height = "auto";
    },
    [modelPref, setInput, setPendingImages, setQueue],
  );

  const removeQueued = useCallback(
    (id: string) => {
      const item = queueRef.current.find((queued) => queued.id === id);
      if (!item) return;
      releasePreviewUrls(item.images);
      const rest = queueRef.current.filter((queued) => queued.id !== id);
      setQueue(rest);
      if (rest.length === 0) setQueueHalted(false);
    },
    [setQueue],
  );

  const clearQueue = useCallback(() => {
    releasePreviewUrls(queueRef.current.flatMap((queued) => queued.images));
    setQueue([]);
    setQueueHalted(false);
  }, [setQueue]);

  // Resume is also the yes to asking with the model chosen now, when the
  // messages were queued under another one.
  const resumeQueue = useCallback(() => {
    if (queueRef.current.some((queued) => queued.modelPref !== modelPref)) {
      setQueue(queueRef.current.map((queued) => ({ ...queued, modelPref })));
    }
    setQueueHalted(false);
  }, [modelPref, setQueue]);

  // A reply that failed holds the messages queued behind it until Resume.
  const settleTurn = useCallback(() => {
    if (failedTurnRef.current && queueRef.current.length > 0) setQueueHalted(true);
    setSettledTurns((count) => count + 1);
  }, []);

  useEffect(() => {
    messagesRef.current = messages;
  }, [messages]);

  const addImages = useCallback(
    (files: File[]) => {
      const supported = files.filter((file) =>
        ["image/jpeg", "image/png", "image/webp"].includes(file.type),
      );
      if (supported.length !== files.length) {
        setAttachmentError("Choose JPEG, PNG, or WebP images.");
        return;
      }
      if (supported.some((file) => file.size > 8 * 1024 * 1024)) {
        setAttachmentError("Each image must be 8 MB or smaller.");
        return;
      }
      const available = 3 - pendingImagesRef.current.length;
      if (available <= 0 || supported.length > available) {
        setAttachmentError("You can attach up to 3 images.");
        return;
      }
      const additions = supported.map((file) => ({
        id: crypto.randomUUID(),
        file,
        previewUrl: URL.createObjectURL(file),
      }));
      setAttachmentError(null);
      setPendingImages([...pendingImagesRef.current, ...additions]);
    },
    [setPendingImages],
  );

  const removeImage = useCallback(
    (id: string) => {
      const image = pendingImagesRef.current.find((item) => item.id === id);
      // A failed turn's images are back in the composer but its user message
      // still shows them; only revoke a preview nothing else displays.
      const shownInTranscript =
        image != null &&
        messagesRef.current.some((message) =>
          message.attachments?.some((attachment) => attachment.url === image.previewUrl),
        );
      if (image && !shownInTranscript) URL.revokeObjectURL(image.previewUrl);
      setPendingImages(
        pendingImagesRef.current.filter((item) => item.id !== id),
      );
      setAttachmentError(null);
    },
    [setPendingImages],
  );

  // Switching threads is client-side (see `useThreadList`): reset the
  // composer and load the selected thread's messages here, in one effect.
  useEffect(() => {
    // Reset only when the thread actually changes. `router.refresh()` after a
    // turn hands this hook a fresh `initialMessages` for the SAME thread; the
    // local state is already authoritative then, and resetting it would wipe
    // the draft, abort a follow-up turn, and flash the transcript.
    const key = threadId ?? BLANK;
    if (syncedThreadRef.current === key) return;
    const previousThreadId = syncedThreadRef.current;
    syncedThreadRef.current = key;
    // Remember what the thread we're leaving looked like, so coming back
    // (Back button, sidebar) paints instantly while it revalidates. Skipped
    // mid-turn: that transcript is about to be aborted and is half-built.
    if (typeof previousThreadId === "number" && !abortRef.current) {
      threadCacheRef.current.set(previousThreadId, messagesRef.current);
    }
    if (previousThreadId === null && threadId !== null) {
      contextCacheRef.current.set(threadId, initialContext);
    }
    turnRef.current += 1;
    const load = turnRef.current;
    abortRef.current?.abort();
    abortRef.current = null;
    failedTurnRef.current = null;
    releasePreviewUrls(pendingImagesRef.current);
    releasePreviewUrls(savedDraftsRef.current.flatMap((draft) => draft.images));
    savedDraftsRef.current = [];
    setSavedDraftCount(0);
    // Queued messages belong to the conversation they were written in.
    releasePreviewUrls(queueRef.current.flatMap((queued) => queued.images));
    setQueue([]);
    setQueueHalted(false);
    setPendingImages([]);
    setInput("");
    setLoading(false);
    setFinishing(false);
    setPreparingImages(false);
    setAttachmentError(null);
    if (inputRef.current) inputRef.current.style.height = "auto";
    if (previousThreadId === null) {
      // First mount: the server already rendered this thread (or a blank chat).
      setMessages(toComposerMessages(initialMessages));
      return;
    }
    // A new chat is a blank page with nothing to load.
    const cached = threadId === null ? [] : threadCacheRef.current.get(threadId);
    setMessages(cached ?? []);
    setContext(threadId === null ? null : contextCacheRef.current.get(threadId) ?? null);
    threadLoadingRef.current = threadId !== null;
    setThreadLoad(cached ? "idle" : "loading");
    if (threadId === null) return;
    void loadThread(threadId).then((loaded) => {
      // A later switch, or unmount, owns the transcript now.
      if (turnRef.current !== load) return;
      threadLoadingRef.current = false;
      if ("messages" in loaded) {
        threadCacheRef.current.set(threadId, loaded.messages);
        contextCacheRef.current.set(threadId, loaded.context);
        setMessages(loaded.messages);
        setContext(loaded.context);
        setThreadLoad("idle");
      } else {
        setThreadLoadFailure(loaded.failure);
        setThreadLoad(cached ? "idle" : "error");
      }
    });
  }, [initialContext, initialMessages, setInput, setPendingImages, setQueue, threadId]);

  // Try a failed conversation load again from its failure view, keeping the
  // draft, the photos and the queue. The failure stays up (its button busy)
  // until this settles; as during any thread load, Send does nothing until
  // then and the draft stays where it is.
  const retryThreadLoad = useCallback(async () => {
    if (threadId === null || threadLoadingRef.current) return;
    const load = turnRef.current;
    threadLoadingRef.current = true;
    const loaded = await loadThread(threadId);
    if (turnRef.current !== load) return;
    threadLoadingRef.current = false;
    if ("messages" in loaded) {
      threadCacheRef.current.set(threadId, loaded.messages);
      contextCacheRef.current.set(threadId, loaded.context);
      setMessages(loaded.messages);
      setContext(loaded.context);
      setThreadLoad("idle");
    } else {
      setThreadLoadFailure(loaded.failure);
    }
  }, [threadId]);

  useEffect(
    () => () => {
      // Unmount (e.g. leaving /coach): don't leave a stream running, or a
      // Retry's history check resending, into a component that's gone.
      turnRef.current += 1;
      abortRef.current?.abort();
      abortRef.current = null;
      releasePreviewUrls(pendingImagesRef.current);
      pendingImagesRef.current = [];
      releasePreviewUrls(savedDraftsRef.current.flatMap((draft) => draft.images));
      savedDraftsRef.current = [];
      releasePreviewUrls(queueRef.current.flatMap((queued) => queued.images));
      queueRef.current = [];
    },
    [],
  );

  const send = useCallback(
    async (text: string) => {
      if (threadLoadingRef.current) return;
      if (!text.trim() && pendingImagesRef.current.length === 0) return;
      if (abortRef.current || queueRef.current.length > 0) {
        enqueue(text);
        return;
      }
      // Asking directly ends a Stop's pause of the (empty) queue, so
      // follow-ups typed during this reply queue and send as usual.
      setQueueHalted(false);
      await sendChatMessage({
        text,
        modelPref,
        onModelChanged,
        messages,
        threadId,
        setThreadId: adoptThreadId,
        setMessages,
        setInput,
        setLoading,
        setFinishing,
        setPreparingImages,
        pendingImages,
        getPendingImages,
        setPendingImages,
        inputRef,
        abortRef,
        turnRef,
        refreshThreads,
        refreshRouter,
        setBadApiKey,
        restoreModelConflictDraft,
        onTurnFailed: rememberFailedTurn,
        onContext: handleContext,
      });
      settleTurn();
    },
    [
      enqueue,
      getPendingImages,
      handleContext,
      messages,
      modelPref,
      onModelChanged,
      rememberFailedTurn,
      restoreModelConflictDraft,
      pendingImages,
      refreshRouter,
      refreshThreads,
      setBadApiKey,
      setInput,
      setPendingImages,
      settleTurn,
      adoptThreadId,
      threadId,
    ],
  );

  // Stop the streaming reply. Text already received stays, marked stopped,
  // and anything queued behind it waits for Resume.
  const stop = useCallback(() => {
    if (!abortRef.current) return;
    setQueueHalted(true);
    abortRef.current.abort();
  }, []);

  // Resend the last failed user message. `withoutFailedTurn` drops the failed
  // pair so the resend's optimistic user message replaces it. First, history
  // is checked so a turn the server did store is never stored twice.
  const retry = useCallback(async () => {
    const failedTurn = failedTurnRef.current;
    const failed = messages.at(-1);
    if (
      abortRef.current ||
      retryingRef.current ||
      threadLoadingRef.current ||
      !failedTurn ||
      failed?.role !== "assistant" ||
      !failed.error ||
      failed.error.retryable === false ||
      messages.at(-2)?.role !== "user"
    ) {
      return;
    }
    // A failure the server reported committed nothing: resend straight away.
    // A transport failure may have reached the database, so check first.
    let stored: StoredTurn = { kind: "absent" };
    if (failed.error.uncertain) {
      retryingRef.current = true;
      // Owning a turn number means any Send, thread switch, or unmount during
      // the history check below invalidates this Retry.
      turnRef.current += 1;
      const op = turnRef.current;
      try {
        stored = await storedFailedTurn(
          threadId,
          withoutFailedTurn(messages),
          failedTurn.text,
        );
      } finally {
        retryingRef.current = false;
      }
      if (turnRef.current !== op) return;
    }
    if (stored.kind === "unknown") {
      setMessages((previous) =>
        previous.map((message) =>
          message === failed
            ? {
                ...message,
                error: {
                  ...failed.error!,
                  detail:
                    "Couldn't check whether this message was saved, so it wasn't resent. Retry again in a moment.",
                },
              }
            : message,
        ),
      );
      return;
    }
    if (stored.kind !== "absent") {
      failedTurnRef.current = null;
      removeSentImages({ getPendingImages, setPendingImages }, failedTurn.images);
      setInput((current) => (current === failedTurn.text ? "" : current));
      setMessages(
        stored.kind === "answered" ? stored.messages : markInterrupted(stored.messages),
      );
      return;
    }
    // Only put back images that are still in the composer if this fails too:
    // the user may have removed some and attached others since.
    const composerIds = new Set(pendingImagesRef.current.map((image) => image.id));
    await sendChatMessage({
      text: failedTurn.text,
      modelPref,
      onModelChanged,
      messages,
      threadId,
      setThreadId: adoptThreadId,
      setMessages,
      setInput,
      setLoading,
      setFinishing,
      setPreparingImages,
      pendingImages: failedTurn.images,
      restoreImages: failedTurn.images.filter((image) => composerIds.has(image.id)),
      getPendingImages,
      setPendingImages,
      inputRef,
      abortRef,
      turnRef,
      refreshThreads,
      refreshRouter,
      setBadApiKey,
      restoreModelConflictDraft,
      onTurnFailed: rememberFailedTurn,
      onContext: handleContext,
      retry: true,
    });
    settleTurn();
  }, [
    getPendingImages,
    handleContext,
    messages,
    modelPref,
    onModelChanged,
    refreshRouter,
    refreshThreads,
    rememberFailedTurn,
    restoreModelConflictDraft,
    setBadApiKey,
    setInput,
    setPendingImages,
    settleTurn,
    adoptThreadId,
    threadId,
  ]);

  // Send the next queued message once the reply before it has settled.
  const runQueued = useCallback(
    async (item: QueuedTurn) => {
      await sendChatMessage({
        text: item.text,
        modelPref,
        onModelChanged,
        messages,
        threadId,
        setThreadId: adoptThreadId,
        setMessages,
        setInput,
        setLoading,
        setFinishing,
        setPreparingImages,
        pendingImages: item.images,
        getPendingImages,
        setPendingImages,
        inputRef,
        abortRef,
        turnRef,
        refreshThreads,
        refreshRouter,
        setBadApiKey,
        restoreModelConflictDraft,
        onTurnFailed: rememberFailedTurn,
        onContext: handleContext,
        fromQueue: true,
      });
      settleTurn();
    },
    [
      adoptThreadId,
      getPendingImages,
      handleContext,
      messages,
      modelPref,
      onModelChanged,
      refreshRouter,
      refreshThreads,
      rememberFailedTurn,
      restoreModelConflictDraft,
      setBadApiKey,
      setInput,
      setPendingImages,
      settleTurn,
      threadId,
    ],
  );

  const nextQueued = queue.at(0);
  // Queued under another model: it waits for a yes (Resume) before asking.
  const queueNeedsModel = nextQueued !== undefined && nextQueued.modelPref !== modelPref;
  const queueReady =
    nextQueued !== undefined &&
    !queueHalted &&
    !queueNeedsModel &&
    !loading &&
    !finishing &&
    !preparingImages &&
    threadLoad === "idle";
  useEffect(() => {
    if (!queueReady || abortRef.current || retryingRef.current || threadLoadingRef.current) {
      return;
    }
    const [next, ...rest] = queueRef.current;
    if (!next) return;
    setQueue(rest);
    // Claims Stop's handle before its first await, so this runs once.
    void runQueued(next);
  }, [queueReady, runQueued, setQueue, settledTurns]);

  return {
    messages,
    input,
    setInput,
    loading,
    /** An image reply finished; its persisted attachments are loading. */
    finishing,
    preparingImages,
    pendingImages,
    savedDraftCount,
    restoreSavedDraft,
    /** Messages waiting for the running reply, oldest first. */
    queue,
    /** Why the queue is waiting on the reader, if it is. */
    queuePause: (queueNeedsModel ? "model" : queueHalted && queue.length > 0 ? "paused" : null) as
      | "model"
      | "paused"
      | null,
    removeQueued,
    resumeQueue,
    clearQueue,
    attachmentError,
    addImages,
    removeImage,
    inputRef,
    send,
    stop,
    retry,
    /** `loading`: fetching a just-selected thread; `error`: that fetch failed. */
    threadLoad,
    threadLoadFailure,
    retryThreadLoad,
    /** Context-window figure for the open thread; null hides the meter. */
    context,
    progress: activeMessage?.workLog ?? null,
    progressLabel: workPhaseLabel(
      activeMessage?.workLog,
      Boolean(activeMessage?.content),
    ),
  };
}
