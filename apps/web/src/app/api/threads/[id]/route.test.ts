// @vitest-environment node
//
// PATCH /api/threads/[id] renames a thread: authenticated, owner-only, and
// it must not reorder the list.
import path from "node:path";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import Database from "better-sqlite3";
import { afterAll, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";

vi.mock("server-only", () => ({}));

const authState = vi.hoisted(() => ({ userId: 1 as number | null }));
vi.mock("@/lib/auth", () => ({
  requireAuth: vi.fn(async () => {
    if (authState.userId == null) throw new Response("Unauthorized", { status: 401 });
    return { user: { id: authState.userId }, source: "ios" };
  }),
}));

const tmpRoot = mkdtempSync(path.join(tmpdir(), "thread-rename-route-"));
const dbFile = path.join(tmpRoot, "test.db");
process.env.WHOOP_DB_PATH = dbFile;
process.env.VAULT_KEY = Buffer.alloc(32, 9).toString("base64");
new Database(dbFile).close();

type Db = typeof import("@/lib/db");
let db: Db;
let PATCH: typeof import("./route").PATCH;
let threadId: number;

beforeAll(async () => {
  db = await import("@/lib/db");
  PATCH = (await import("./route")).PATCH;
  db.createChatThread(1, null);
  const raw = new Database(dbFile);
  raw.exec("INSERT OR IGNORE INTO users (id) VALUES (2)");
  raw.close();
});

afterAll(() => {
  rmSync(tmpRoot, { recursive: true, force: true });
});

beforeEach(() => {
  authState.userId = 1;
  threadId = db.createChatThread(1, "Sleep")!.id;
});

function rename(id: number | string, body: unknown, rawBody?: string) {
  return PATCH(
    new Request(`http://localhost/api/threads/${id}`, {
      method: "PATCH",
      headers: { "content-type": "application/json" },
      body: rawBody ?? JSON.stringify(body),
    }),
    { params: Promise.resolve({ id: String(id) }) }
  );
}

describe("PATCH /api/threads/[id]", () => {
  it("renames the owner's thread and returns it", async () => {
    const res = await rename(threadId, { title: "Marathon block" });
    expect(res.status).toBe(200);
    const body = await res.json();
    expect(body.thread).toMatchObject({ id: threadId, title: "Marathon block" });
    expect(db.getChatThreadById(1, threadId)?.title).toBe("Marathon block");
  });

  it("trims the title and collapses whitespace", async () => {
    const res = await rename(threadId, { title: "  Long \n run\t build  " });
    expect(res.status).toBe(200);
    expect(db.getChatThreadById(1, threadId)?.title).toBe("Long run build");
  });

  it("leaves updated_at alone, so a rename does not reorder the list", async () => {
    const raw = new Database(dbFile);
    raw
      .prepare("UPDATE chat_threads SET updated_at = '2026-01-02 03:04:05' WHERE id = ?")
      .run(threadId);
    raw.close();
    await rename(threadId, { title: "Renamed" });
    expect(db.getChatThreadById(1, threadId)?.updated_at).toBe("2026-01-02 03:04:05");
  });

  it("answers 404 for another account's thread and leaves it untouched", async () => {
    authState.userId = 2;
    const res = await rename(threadId, { title: "Mine now" });
    expect(res.status).toBe(404);
    expect(db.getChatThreadById(1, threadId)?.title).toBe("Sleep");
  });

  it("answers 404 for a thread that does not exist", async () => {
    expect((await rename(999_999, { title: "Nothing" })).status).toBe(404);
  });

  it("rejects an unauthenticated request", async () => {
    authState.userId = null;
    const res = await rename(threadId, { title: "Nope" });
    expect(res.status).toBe(401);
    expect(db.getChatThreadById(1, threadId)?.title).toBe("Sleep");
  });

  it.each([
    ["an empty title", { title: "" }],
    ["a title of only spaces", { title: "   " }],
    ["a title that is not a string", { title: 7 }],
    ["a missing title", {}],
    ["a title over the limit", { title: "x".repeat(121) }],
  ])("answers 400 for %s", async (_name, body) => {
    const res = await rename(threadId, body);
    expect(res.status).toBe(400);
    expect(db.getChatThreadById(1, threadId)?.title).toBe("Sleep");
  });

  it("accepts a title exactly at the limit", async () => {
    const title = "x".repeat(120);
    expect((await rename(threadId, { title })).status).toBe(200);
    expect(db.getChatThreadById(1, threadId)?.title).toBe(title);
  });

  it("keeps a person's title when the automatic title arrives after it", async () => {
    const fresh = db.createChatThread(1, null)!.id;
    // The turn is stored: the thread gets the title derived from the question.
    db.setChatThreadTitle(fresh, "How did I sleep?");
    expect(db.getChatThreadById(1, fresh)?.title).toBe("How did I sleep?");
    // The person renames it while the reply is still streaming.
    expect((await rename(fresh, { title: "Sleep debt" })).status).toBe(200);
    // The generated title lands afterwards, as does a late derived one.
    db.setChatThreadTitle(fresh, "Sleep quality review", "How did I sleep?");
    db.setChatThreadTitle(fresh, "How did I sleep?");
    expect(db.getChatThreadById(1, fresh)?.title).toBe("Sleep debt");
  });

  it("lets the generated title replace the derived one, and only that", async () => {
    const fresh = db.createChatThread(1, null)!.id;
    db.setChatThreadTitle(fresh, "How did I sleep?");
    db.setChatThreadTitle(fresh, "Something else", "Not the title");
    expect(db.getChatThreadById(1, fresh)?.title).toBe("How did I sleep?");
    db.setChatThreadTitle(fresh, "Sleep quality review", "How did I sleep?");
    expect(db.getChatThreadById(1, fresh)?.title).toBe("Sleep quality review");
  });

  it("answers 400 for a body that is not JSON, and for a bad id", async () => {
    expect((await rename(threadId, null, "{nope")).status).toBe(400);
    expect((await rename("abc", { title: "x" })).status).toBe(400);
  });
});
