import { chmodSync, existsSync, readFileSync, renameSync, writeFileSync } from "node:fs";

// Single-user store: one JSON file for the whole bridge. Whoever holds the
// pairing key owns every thread; the bridge does not separate users.

export interface ToolActivity {
  id: string;
  name: string;
  state: "running" | "complete";
  status: "ok" | "error" | null;
  duration_ms: number | null;
  rows: number | null;
  stage: string | null;
  stage_message: string | null;
  error: string | null;
}

export interface WorkLog {
  version: 1;
  status: "running" | "complete" | "error" | "aborted";
  duration_ms: number | null;
  notes: string[];
  tools: ToolActivity[];
}

export interface StoredMessage {
  id: number;
  role: "user" | "assistant";
  content: string;
  created_at: string;
  status: "complete" | "aborted";
  attachments: [];
  work_log: WorkLog | null;
  presentation_blocks: [];
}

export interface StoredThread {
  id: number;
  title: string | null;
  created_at: string;
  updated_at: string;
  /** Claude Agent SDK session id, used with `resume` so a thread keeps its context. */
  session_id: string | null;
  next_message_id: number;
  messages: StoredMessage[];
}

interface StoreFile {
  version: 1;
  next_thread_id: number;
  threads: StoredThread[];
}

export interface ThreadSummary {
  id: number;
  title: string | null;
  updated_at: string;
  message_count: number;
  last_preview: string | null;
}

export function deriveTitleFromText(firstUserText: string): string {
  const cleaned = firstUserText.replace(/\s+/g, " ").trim();
  if (cleaned.length <= 48) return cleaned;
  const slice = cleaned.slice(0, 48);
  const lastSpace = slice.lastIndexOf(" ");
  const base = lastSpace > 24 ? slice.slice(0, lastSpace) : slice;
  return `${base.replace(/[\s.,;:!?-]+$/, "")}…`;
}

export class ThreadStore {
  private readonly path: string | null;
  private data: StoreFile;

  /** `path` null keeps the store in memory (tests). */
  constructor(path: string | null) {
    this.path = path;
    this.data = { version: 1, next_thread_id: 1, threads: [] };
    if (path && existsSync(path)) {
      const parsed = JSON.parse(readFileSync(path, "utf8")) as StoreFile;
      if (parsed.version !== 1 || !Array.isArray(parsed.threads)) {
        throw new Error("threads.json has an unsupported format");
      }
      this.data = parsed;
    }
  }

  private save(): void {
    if (!this.path) return;
    const tmp = `${this.path}.${process.pid}.tmp`;
    writeFileSync(tmp, JSON.stringify(this.data), { mode: 0o600 });
    chmodSync(tmp, 0o600);
    renameSync(tmp, this.path);
  }

  createThread(now: Date = new Date()): StoredThread {
    const stamp = now.toISOString();
    const thread: StoredThread = {
      id: this.data.next_thread_id++,
      title: null,
      created_at: stamp,
      updated_at: stamp,
      session_id: null,
      next_message_id: 1,
      messages: [],
    };
    this.data.threads.push(thread);
    this.save();
    return thread;
  }

  getThread(id: number): StoredThread | null {
    return this.data.threads.find((thread) => thread.id === id) ?? null;
  }

  deleteThread(id: number): boolean {
    const before = this.data.threads.length;
    this.data.threads = this.data.threads.filter((thread) => thread.id !== id);
    if (this.data.threads.length === before) return false;
    this.save();
    return true;
  }

  listThreads(): ThreadSummary[] {
    return [...this.data.threads]
      .sort((a, b) => (a.updated_at < b.updated_at ? 1 : a.updated_at > b.updated_at ? -1 : b.id - a.id))
      .map((thread) => ({
        id: thread.id,
        title: thread.title,
        updated_at: thread.updated_at,
        message_count: thread.messages.length,
        last_preview: thread.messages.length > 0 ? thread.messages[thread.messages.length - 1].content : null,
      }));
  }

  appendMessage(
    thread: StoredThread,
    input: {
      role: "user" | "assistant";
      content: string;
      status?: "complete" | "aborted";
      work_log?: WorkLog | null;
    },
    now: Date = new Date(),
  ): StoredMessage {
    const stamp = now.toISOString();
    const message: StoredMessage = {
      id: thread.next_message_id++,
      role: input.role,
      content: input.content,
      created_at: stamp,
      status: input.status ?? "complete",
      attachments: [],
      work_log: input.work_log ?? null,
      presentation_blocks: [],
    };
    thread.messages.push(message);
    thread.updated_at = stamp;
    if (!thread.title && input.role === "user") {
      thread.title = deriveTitleFromText(input.content) || null;
    }
    this.save();
    return message;
  }

  setSessionId(thread: StoredThread, sessionId: string): void {
    if (thread.session_id === sessionId) return;
    thread.session_id = sessionId;
    this.save();
  }

  /** The `GET /api/threads/:id` thread object (the shape iOS decodes as ThreadInfo). */
  threadInfo(thread: StoredThread): Record<string, unknown> {
    return {
      id: thread.id,
      title: thread.title,
      created_at: thread.created_at,
      updated_at: thread.updated_at,
    };
  }
}
