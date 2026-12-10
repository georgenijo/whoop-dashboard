import "server-only";
import { evaluateCoachFailures, evaluateSyncStaleness } from "@/lib/alerts/failure-alerts";
import { hasColumn, hasTable, openWrite, safeQuery, type DB } from "./connection";

// route_logs rows are written through the shared process-wide write handle
// (#589). The schema bootstrap — including route_logs' user_id migration and the
// never-migrated-file edge case from #505 — now runs once per process per DB
// file inside openWrite(), so this hot path no longer needs its own
// connection or latch.

export type ChatLog = {
  id: number;
  /** Owning tenant. NULL only on legacy rows written before issue #494 that
   *  the single-user backfill in `openWrite()` could not claim (i.e. the DB
   *  already had more than one account). Those rows are unreadable by design
   *  — every read filters on `user_id = ?`. */
  user_id: number | null;
  started_at: string;
  prompt_preview: string;
  duration_ms: number;
  status: "ok" | "error" | "aborted";
  response_length: number;
  error_message: string | null;
  days_context: number | null;
  type: "cli" | "api" | null;
  source: "web" | "ios" | null;
  details?: string | null;
  thread_id: number | null;
};

/** `user_id` is a required field of the payload (not an optional trailing
 *  argument) so a caller that forgets to stamp the tenant fails typecheck
 *  instead of silently writing an orphaned, unreadable row. */
export function addChatLog(log: Omit<ChatLog, "id"> & { user_id: number }): void {
  const db = openWrite();
  if (!db) return;
  try {
    db.prepare(
      "INSERT INTO chat_logs (user_id, started_at, prompt_preview, duration_ms, status, response_length, error_message, days_context, type, source, details, thread_id) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)"
    ).run(
      log.user_id,
      log.started_at,
      log.prompt_preview,
      log.duration_ms,
      log.status,
      log.response_length,
      log.error_message,
      log.days_context,
      log.type,
      log.source,
      log.details ?? null,
      log.thread_id ?? null
    );
    // #444: cheap write-time failure detector; no-op unless COACH_FAILURE_ALERTS is set.
    evaluateCoachFailures(db, log.user_id);
  } finally {
    db.close();
  }
}

/** Tenant-scoped. `userId` is the first, required argument — omitting it is a
 *  type error rather than a silent cross-tenant read (issue #494). */
export function getChatLogs(userId: number, limit = 200): ChatLog[] {
  return (
    safeQuery((db) => {
      if (!hasTable(db, "chat_logs")) return [] as ChatLog[];
      // Fail closed: a DB whose schema migration hasn't run yet (read-only
      // handle, no write since deploy) has no user_id column and therefore no
      // way to tell tenants apart. Return nothing rather than everything.
      if (!hasColumn(db, "chat_logs", "user_id")) return [] as ChatLog[];
      const sourceSelect = hasColumn(db, "chat_logs", "source")
        ? "source"
        : "NULL AS source";
      const threadSelect = hasColumn(db, "chat_logs", "thread_id")
        ? "thread_id"
        : "NULL AS thread_id";
      return db
        .prepare(
          `SELECT id, user_id, started_at, prompt_preview, duration_ms, status, response_length, error_message, days_context, type, ${sourceSelect}, details, ${threadSelect} FROM chat_logs WHERE user_id = ? ORDER BY id DESC LIMIT ?`
        )
        .all(userId, limit) as ChatLog[];
    }) ?? []
  );
}

/** A failure that keeps a provider unusable until the user acts on it. */
export type ProviderTurnFailure = {
  reason: "quota" | "invalid_key";
  /** When the failed turn started (ISO 8601). */
  at: string;
};

/**
 * Why `provider`'s most recent Coach turn for this user failed, when that
 * failure is one the user has to fix (plan or credits out of usage, key
 * rejected). Nil when the latest turn succeeded, failed for a transient
 * reason, or there is none: the next successful turn clears it. Read-only and
 * tenant-scoped like `getChatLogs`.
 */
export function latestProviderTurnFailure(
  userId: number,
  provider: "anthropic" | "cursor",
): ProviderTurnFailure | null {
  return safeQuery((db) => {
    if (!hasTable(db, "chat_logs")) return null;
    if (!hasColumn(db, "chat_logs", "user_id") || !hasColumn(db, "chat_logs", "details")) return null;
    // Rows are written when a turn ends, so id order is completion order: a
    // slow turn on an old key can land after a quick one on its replacement.
    // The latest turn is the one that started last.
    const row = db
      .prepare(
        `SELECT started_at, status, json_extract(details, '$.error_class') AS error_class
           FROM chat_logs
          WHERE user_id = ? AND json_valid(details) AND json_extract(details, '$.provider') = ?
          ORDER BY started_at DESC, id DESC LIMIT 1`,
      )
      .get(userId, provider) as { started_at: string; status: string; error_class: string | null } | undefined;
    if (!row || row.status !== "error") return null;
    if (row.error_class !== "quota" && row.error_class !== "invalid_key") return null;
    // A turn that started before the key was last saved or removed failed on
    // a key the user no longer has.
    const keySetAt = providerKeySetAt(db, userId, provider);
    if (keySetAt && row.started_at < keySetAt) return null;
    return { reason: row.error_class, at: row.started_at };
  });
}

function providerKeySetAt(
  db: DB,
  userId: number,
  provider: "anthropic" | "cursor",
): string | null {
  const column = provider === "anthropic" ? "anthropic_key_set_at" : "cursor_key_set_at";
  if (!hasTable(db, "user_settings") || !hasColumn(db, "user_settings", column)) return null;
  const row = db.prepare(`SELECT ${column} AS set_at FROM user_settings WHERE user_id = ?`).get(userId) as
    | { set_at: string | null }
    | undefined;
  return row?.set_at ?? null;
}

export type ChatThreadInfo = {
  id: number;
  title: string | null;
  first_user_message: string | null;
};

export function getChatThreadInfo(threadIds: number[]): Map<number, ChatThreadInfo> {
  const result = new Map<number, ChatThreadInfo>();
  if (threadIds.length === 0) return result;
  const rows =
    safeQuery((db) => {
      if (!hasTable(db, "chat_threads")) return [] as ChatThreadInfo[];
      const placeholders = threadIds.map(() => "?").join(",");
      const hasMessages = hasTable(db, "chat_messages");
      const firstUserSelect = hasMessages
        ? `(SELECT content FROM chat_messages WHERE thread_id = t.id AND role = 'user' ORDER BY id ASC LIMIT 1) AS first_user_message`
        : `NULL AS first_user_message`;
      return db
        .prepare(
          `SELECT t.id, t.title, ${firstUserSelect} FROM chat_threads t WHERE t.id IN (${placeholders})`
        )
        .all(...threadIds) as ChatThreadInfo[];
    }) ?? [];
  for (const row of rows) {
    result.set(row.id, row);
  }
  return result;
}

/** Clears only the caller's rows. A user must not be able to wipe another
 *  tenant's chat history (or the un-owned legacy rows). */
export function clearChatLogs(userId: number): void {
  const db = openWrite();
  if (!db) return;
  try {
    db.prepare("DELETE FROM chat_logs WHERE user_id = ?").run(userId);
  } finally {
    db.close();
  }
}

/**
 * `sync_logs.source` value written by the #273 refresh-only keepalive route
 * (`apps/web/src/app/api/whoop/refresh/route.ts`). Shared as a constant so
 * the write site and the `getLastSuccessfulSyncAt` exclusion below can't
 * drift out of sync with each other.
 */
export const KEEPALIVE_SYNC_SOURCE = "keepalive";

export type SyncLog = {
  id: number;
  /** Owning tenant. NULL is legitimate here (unlike chat_logs): a webhook
   *  delivery that fails signature/JSON parsing, or arrives for a Whoop
   *  account we have no local mapping for, has no tenant to attribute. Such
   *  rows are invisible to every user's /logs and — deliberately — to every
   *  user's sync-cooldown gate. */
  user_id: number | null;
  started_at: string;
  duration_ms: number;
  status: "ok" | "error";
  recovery_count: number | null;
  sleep_count: number | null;
  workouts_count: number | null;
  error_message: string | null;
  source: string | null;
  details?: string | null;
  partial: boolean;
};

/** `user_id` is a required field of the payload — pass an explicit `null` only
 *  when the sync genuinely has no owner (unattributable webhook delivery). */
export function addSyncLog(log: Omit<SyncLog, "id">): void {
  const db = openWrite();
  if (!db) return;
  try {
    db.prepare(
      "INSERT INTO sync_logs (user_id, started_at, duration_ms, status, recovery_count, sleep_count, workouts_count, error_message, source, details, partial) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)"
    ).run(
      log.user_id,
      log.started_at,
      log.duration_ms,
      log.status,
      log.recovery_count,
      log.sleep_count,
      log.workouts_count,
      log.error_message,
      log.source,
      log.details ?? null,
      log.partial ? 1 : 0
    );
    // #444: the 30-min keepalive writes here per tenant, so this doubles as
    // the periodic tick for the no-successful-sync-in-36h check.
    evaluateSyncStaleness(db, log.user_id);
  } finally {
    db.close();
  }
}

/** Tenant-scoped. `userId` is the first, required argument (issue #494). */
export function getSyncLogs(userId: number, limit = 200): SyncLog[] {
  return (
    safeQuery((db) => {
      if (!hasTable(db, "sync_logs")) return [] as SyncLog[];
      // Fail closed — see getChatLogs.
      if (!hasColumn(db, "sync_logs", "user_id")) return [] as SyncLog[];
      const detailsSelect = hasColumn(db, "sync_logs", "details")
        ? "details"
        : "NULL AS details";
      const partialSelect = hasColumn(db, "sync_logs", "partial")
        ? "partial"
        : "0 AS partial";
      const rows = db
        .prepare(
          `SELECT id, user_id, started_at, duration_ms, status, recovery_count, sleep_count, workouts_count, error_message, source, ${detailsSelect}, ${partialSelect} FROM sync_logs WHERE user_id = ? ORDER BY id DESC LIMIT ?`
        )
        .all(userId, limit) as Array<Omit<SyncLog, "partial"> & { partial: number }>;
      return rows.map((r) => ({ ...r, partial: r.partial === 1 }));
    }) ?? []
  );
}

/**
 * Timestamp of `userId`'s most recent successful sync, or null.
 *
 * Per-user by construction (issue #494). This drives the sync-cooldown gate in
 * `/api/sync` and the coach's `trigger_whoop_sync` tool, so a global read did
 * two wrong things at once: it disclosed another tenant's last-sync time, and
 * it let one tenant's sync suppress everyone else's for the cooldown window.
 *
 * Missing `user_id` column ⇒ null, i.e. the gate opens and a sync is allowed.
 * That's the safe direction to fail: an extra sync costs an API call, whereas
 * falling back to a global row would resurrect the leak.
 *
 * Only completed data-sync runs count. Webhooks update individual resources,
 * keepalives only refresh tokens; neither should suppress the next full sync
 * or advance the connector's `last_sync_at`. A partial run still counts: the
 * health-data transaction committed and only post-commit metadata failed.
 * Legacy source-less runs still count when they have all three
 * endpoint counts. Zero counts are valid for a completed empty sync.
 */
export function getLastSuccessfulSyncAt(userId: number): Date | null {
  return safeQuery((db) => {
    if (!hasTable(db, "sync_logs")) return null;
    if (!hasColumn(db, "sync_logs", "user_id")) return null;
    const row = db
      .prepare(
        `SELECT started_at FROM sync_logs
         WHERE status = 'ok' AND user_id = ?
           AND (source IS NULL OR source NOT IN ('webhook', ?))
           AND recovery_count IS NOT NULL
           AND sleep_count IS NOT NULL
           AND workouts_count IS NOT NULL
         ORDER BY id DESC LIMIT 1`
      )
      .get(userId, KEEPALIVE_SYNC_SOURCE) as { started_at: string } | undefined;
    return row ? new Date(row.started_at) : null;
  });
}

/** Latest successful Garmin pull for this tenant. Every pull, whatever
 * started it (Sync now, Coach, the keepalive tick), logs `source = 'garmin'`. */
export function getLastSuccessfulGarminSyncAt(userId: number): Date | null {
  return safeQuery((db) => {
    if (!hasTable(db, "sync_logs") || !hasColumn(db, "sync_logs", "user_id")) return null;
    const row = db
      .prepare(
        `SELECT started_at FROM sync_logs
         WHERE status = 'ok' AND user_id = ? AND source = 'garmin'
         ORDER BY id DESC LIMIT 1`
      )
      .get(userId) as { started_at: string } | undefined;
    return row ? new Date(row.started_at) : null;
  });
}

/** Latest successfully handled Whoop resource webhook for this tenant.
 * Kept separate from full-sync freshness: a recovery event does not prove
 * that cycles, sleeps, and workouts have all been refreshed. */
export function getLastSuccessfulResourceEventAt(userId: number): Date | null {
  return safeQuery((db) => {
    if (!hasTable(db, "sync_logs") || !hasColumn(db, "sync_logs", "user_id")) return null;
    const row = db
      .prepare(
        `SELECT started_at FROM sync_logs
         WHERE status = 'ok' AND user_id = ? AND source = 'webhook'
           AND CASE WHEN json_valid(details)
             THEN json_extract(details, '$.note') IS NULL
             ELSE 0 END
         ORDER BY id DESC LIMIT 1`
      )
      .get(userId) as { started_at: string } | undefined;
    return row ? new Date(row.started_at) : null;
  });
}

export type RouteLog = {
  id: number;
  /** Owning tenant. Nullable because rows written before the #499 migration
   *  pre-date this column and can't be given a NOT NULL value at ALTER time
   *  (issue #499, same shape as chat_logs/sync_logs — see #494). Reads
   *  filter strictly on `user_id = ?`, so a NULL row is invisible to every
   *  tenant rather than being backfilled onto whoever happens to be user 1. */
  user_id: number | null;
  started_at: string;
  route: string;
  duration_ms: number;
  status: number;
  details?: string | null;
  /** Bytes in the response body. Currently always NULL — Next.js 16's
   *  `after()` callback fires post-response with no handle on the rendered
   *  HTML size. */
  response_bytes?: number | null;
  render_ms?: number | null;
};

/** `user_id` is a required field of the payload (not an optional trailing
 *  argument) — pass an explicit `null` only when there is genuinely no
 *  authenticated user for this request (issue #499, same shape as
 *  addSyncLog). */
export function addRouteLog(log: Omit<RouteLog, "id">): void {
  const db = openWrite();
  if (!db) return;
  try {
    db.prepare(
      "INSERT INTO route_logs (user_id, started_at, route, duration_ms, status, details, response_bytes, render_ms) VALUES (?, ?, ?, ?, ?, ?, ?, ?)"
    ).run(
      log.user_id,
      log.started_at,
      log.route,
      log.duration_ms,
      log.status,
      log.details ?? null,
      log.response_bytes ?? null,
      log.render_ms ?? null,
    );
  } finally {
    db.close();
  }
}

/** Tenant-scoped. `userId` is the first, required argument — omitting it is a
 *  type error rather than a silent cross-tenant read (issue #499, mirrors
 *  getChatLogs/getSyncLogs from #494). */
export function getRouteLogs(userId: number, limit = 200): RouteLog[] {
  return (
    safeQuery((db) => {
      if (!hasTable(db, "route_logs")) return [] as RouteLog[];
      // Fail closed: a DB whose schema migration hasn't run yet (read-only
      // handle, no write since deploy) has no user_id column and therefore no
      // way to tell tenants apart. Return nothing rather than everything.
      if (!hasColumn(db, "route_logs", "user_id")) return [] as RouteLog[];
      const detailsSelect = hasColumn(db, "route_logs", "details")
        ? "details"
        : "NULL AS details";
      const responseBytesSelect = hasColumn(db, "route_logs", "response_bytes")
        ? "response_bytes"
        : "NULL AS response_bytes";
      const renderMsSelect = hasColumn(db, "route_logs", "render_ms")
        ? "render_ms"
        : "NULL AS render_ms";
      return db
        .prepare(
          `SELECT id, user_id, started_at, route, duration_ms, status, ${detailsSelect}, ${responseBytesSelect}, ${renderMsSelect} FROM route_logs WHERE user_id = ? ORDER BY started_at DESC, id DESC LIMIT ?`
        )
        .all(userId, limit) as RouteLog[];
    }) ?? []
  );
}
