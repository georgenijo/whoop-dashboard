import "server-only";
import { statSync } from "node:fs";
import path from "node:path";
import Database, { type Database as DB } from "better-sqlite3";
import { MAX_SYSTEM_PROMPT_LENGTH } from "@/lib/coach/prompts";
import { recalculateStoredGarminScores } from "@/lib/garmin/daily-store";

export type { DB };

export function dbPath(): string {
  if (process.env.WHOOP_DB_PATH) return process.env.WHOOP_DB_PATH;
  // shared/whoop_data.db at repo root (matches streamlit/whoop/db.py).
  return path.resolve(process.cwd(), "..", "..", "shared", "whoop_data.db");
}

// ---------------------------------------------------------------------------
// Issue #589 — connection reuse + migrate-once.
//
// Before this, every openWrite() call opened a brand-new connection and
// re-ran the whole schema bootstrap (~20 CREATE TABLE IF NOT EXISTS, ~15
// PRAGMA table_info checks, INSERT OR IGNORE INTO users, ...), and every
// open() call opened a brand-new read-only connection. One Overview render
// made ~39 opens.
//
// Now the process holds at most ONE read-write handle and ONE read-only handle
// (for the DB file currently named by WHOOP_DB_PATH), and the schema
// bootstrap runs once per DB file. Both are handed out through openWrite() /
// open() exactly as before, so the ~60 existing call sites keep working
// unchanged, including their `finally { db.close() }`: close() on a shared
// handle is a deliberate no-op (see adopt()). Use closeConnections() to really
// close them.
//
// Rules this relies on:
//   - better-sqlite3 is synchronous, so two callers can never interleave
//     statements on the shared handle. Nobody may hold a transaction open
//     across an `await` (nothing does; transactions are db.transaction()).
//   - A caller that nests openWrite() inside its own transaction now gets the
//     same handle (and so joins that transaction) instead of a second
//     connection that would fail with SQLITE_BUSY against the first's lock.
// ---------------------------------------------------------------------------

/** How long a statement waits on another connection's lock before failing. */
export const BUSY_TIMEOUT_MS = 5000;

type Slot = {
  path: string;
  /** dev:ino:birthtime of the file the handles were opened on. */
  identity: string;
  write: DB | null;
  read: DB | null;
};

type Pool = {
  slot: Slot | null;
  /** DB path -> identity of the file whose schema bootstrap already ran. */
  migrated: Map<string, string>;
  closeAll: () => void;
};

// Held on globalThis (not a module-level variable) so every copy of this
// module — separately bundled route entries, dev HMR reloads, vi.resetModules
// — shares one pool instead of each leaking its own pair of connections.
const POOL_KEY = Symbol.for("whoop-dashboard.db.connection-pool");
const REAL_CLOSE = Symbol.for("whoop-dashboard.db.real-close");

function pool(): Pool {
  const g = globalThis as unknown as Record<symbol, Pool | undefined>;
  const existing = g[POOL_KEY];
  if (existing) return existing;
  const created: Pool = {
    slot: null,
    migrated: new Map(),
    closeAll() {
      closeSlot(created.slot);
      created.slot = null;
      created.migrated.clear();
    },
  };
  g[POOL_KEY] = created;
  return created;
}

/** Make `db.close()` a no-op so the legacy `finally { db.close() }` at every
 *  call site cannot tear down the shared handle. The real close is kept under
 *  a symbol and used only by the pool. */
function adopt(db: DB): DB {
  const realClose = db.close.bind(db);
  (db as unknown as Record<symbol, () => void>)[REAL_CLOSE] = () => {
    realClose();
  };
  db.close = () => db;
  return db;
}

function release(db: DB | null): void {
  if (!db) return;
  try {
    (db as unknown as Record<symbol, (() => void) | undefined>)[REAL_CLOSE]?.();
  } catch {
    // Already closed.
  }
}

function closeSlot(slot: Slot | null): void {
  if (!slot) return;
  release(slot.write);
  release(slot.read);
  slot.write = null;
  slot.read = null;
}

function fileIdentity(p: string): string | null {
  try {
    const s = statSync(p);
    return `${s.dev}:${s.ino}:${s.birthtimeMs}`;
  } catch {
    return null;
  }
}

/**
 * The handle slot for the DB file WHOOP_DB_PATH currently points at, or null
 * if that file doesn't exist. Keyed on path AND file identity, so tests that
 * switch WHOOP_DB_PATH between files (or delete and recreate a file at the
 * same path) never see a handle or a "migrated" flag from the previous file.
 * Switching files closes the previous file's handles, so at most one pair is
 * ever open and nothing keeps a deleted temp DB alive.
 */
function currentSlot(): Slot | null {
  const p = dbPath();
  const identity = fileIdentity(p);
  const state = pool();
  if (identity === null) {
    if (state.slot?.path === p) {
      closeSlot(state.slot);
      state.slot = null;
    }
    state.migrated.delete(p);
    return null;
  }
  const current = state.slot;
  if (current && current.path === p && current.identity === identity) return current;
  closeSlot(current);
  const next: Slot = { path: p, identity, write: null, read: null };
  state.slot = next;
  return next;
}

/** Really close the shared handles and forget which DB files were migrated
 *  (the next openWrite() re-runs the bootstrap). For tests and shutdown. */
export function closeConnections(): void {
  pool().closeAll();
}

/**
 * The shared read-write handle. Runs the schema bootstrap/migration the first
 * time it is called for a given DB file, never again for that file. Returns
 * null if the file doesn't exist or the bootstrap fails (logged).
 */
export function openWrite(): DB | null {
  const slot = currentSlot();
  if (!slot) return null;
  let db = slot.write;
  if (!db) {
    try {
      db = adopt(new Database(slot.path, { fileMustExist: true, timeout: BUSY_TIMEOUT_MS }));
      slot.write = db;
      db.pragma("foreign_keys = ON");
      db.pragma("journal_mode = WAL");
    } catch (err) {
      console.error("[openWrite] failed to open database:", err);
      release(db);
      slot.write = null;
      return null;
    }
  }
  const state = pool();
  if (state.migrated.get(slot.path) !== slot.identity) {
    try {
      migrateSchema(db);
      state.migrated.set(slot.path, slot.identity);
    } catch {
      // migrateSchema already logged. Drop the handle so the next call starts
      // from a clean connection and retries the bootstrap.
      release(db);
      slot.write = null;
      return null;
    }
  }
  return db;
}

/**
 * Schema bootstrap + every lazy migration. Run once per DB file by
 * openWrite(); call it directly only from tests.
 */
/** Trigger body that bumps a tenant's PR-stats change counter; `$ROW` is NEW or OLD. */
const PR_STATS_BUMP_SQL = `INSERT INTO app_settings (key, value) VALUES ('pr_stats_version:' || $ROW.user_id, '1')
            ON CONFLICT(key) DO UPDATE SET value = CAST(COALESCE(value, '0') AS INTEGER) + 1;`;

function migrateSchema(db: DB): void {
  try {
    db.exec(`
      -- KEEP IN SYNC WITH streamlit/whoop/db.py:22-101 (Python init_db schema)
      CREATE TABLE IF NOT EXISTS recovery (
        date TEXT PRIMARY KEY,
        recovery_score REAL,
        hrv REAL,
        rhr REAL,
        spo2 REAL,
        skin_temp REAL,
        raw JSON
      );
      CREATE TABLE IF NOT EXISTS cycles (
        date TEXT PRIMARY KEY,
        strain REAL,
        kilojoule REAL,
        avg_hr INTEGER,
        max_hr INTEGER,
        raw JSON
      );
      CREATE TABLE IF NOT EXISTS sleep (
        date TEXT PRIMARY KEY,
        in_bed_ms INTEGER,
        light_ms INTEGER,
        deep_ms INTEGER,
        rem_ms INTEGER,
        awake_ms INTEGER,
        sleep_need_ms INTEGER,
        performance REAL,
        efficiency REAL,
        consistency REAL,
        respiratory_rate REAL,
        disturbances INTEGER,
        cycles INTEGER,
        nap BOOLEAN,
        need_from_baseline_ms INTEGER,
        need_from_debt_ms INTEGER,
        need_from_strain_ms INTEGER,
        need_from_nap_ms INTEGER,
        raw JSON
      );
      CREATE TABLE IF NOT EXISTS workouts (
        id TEXT PRIMARY KEY,
        date TEXT,
        sport TEXT,
        duration_sec REAL,
        avg_hr INTEGER,
        max_hr INTEGER,
        strain REAL,
        kilojoule REAL,
        distance_m REAL,
        zone_0_ms INTEGER,
        zone_1_ms INTEGER,
        zone_2_ms INTEGER,
        zone_3_ms INTEGER,
        zone_4_ms INTEGER,
        zone_5_ms INTEGER,
        raw JSON
      );
      CREATE TABLE IF NOT EXISTS body_measurements (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        user_id INTEGER NOT NULL REFERENCES users(id) DEFAULT 1,
        height_meter REAL,
        weight_kilogram REAL,
        max_heart_rate INTEGER,
        measured_at TEXT NOT NULL,
        raw JSON
      );
      CREATE INDEX IF NOT EXISTS idx_body_measurements_user_measured
        ON body_measurements(user_id, measured_at DESC);
      CREATE TABLE IF NOT EXISTS daily_summary (
        date TEXT PRIMARY KEY,
        recovery_score INTEGER,
        hrv_ms REAL,
        resting_hr INTEGER,
        sleep_hours REAL,
        sleep_efficiency REAL,
        sleep_performance INTEGER,
        day_strain REAL,
        max_hr INTEGER,
        avg_hr INTEGER,
        kilojoules REAL,
        workouts_count INTEGER,
        computed_at TEXT NOT NULL DEFAULT (datetime('now'))
      );
      CREATE INDEX IF NOT EXISTS idx_daily_summary_date ON daily_summary(date DESC);
      CREATE TABLE IF NOT EXISTS chat_threads (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        user_id INTEGER NOT NULL REFERENCES users(id),
        title TEXT,
        created_at TEXT NOT NULL DEFAULT (datetime('now')),
        updated_at TEXT NOT NULL DEFAULT (datetime('now'))
      );
      CREATE INDEX IF NOT EXISTS idx_chat_threads_user ON chat_threads(user_id, updated_at DESC);
      CREATE TABLE IF NOT EXISTS chat_messages (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        thread_id INTEGER REFERENCES chat_threads(id),
        role TEXT NOT NULL,
        content TEXT NOT NULL,
        blocks TEXT,
        work_log TEXT,
        presentation_blocks TEXT,
        created_at TEXT NOT NULL,
        status TEXT DEFAULT 'complete',
        model TEXT
      );
      CREATE INDEX IF NOT EXISTS idx_chat_messages_id ON chat_messages(id);
      CREATE TABLE IF NOT EXISTS chat_attachments (
        id TEXT PRIMARY KEY,
        thread_id INTEGER NOT NULL REFERENCES chat_threads(id) ON DELETE CASCADE,
        user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
        mime_type TEXT NOT NULL,
        width INTEGER NOT NULL,
        height INTEGER NOT NULL,
        size_bytes INTEGER NOT NULL,
        sha256 TEXT NOT NULL,
        ciphertext BLOB NOT NULL,
        key_version INTEGER NOT NULL,
        created_at TEXT NOT NULL DEFAULT (datetime('now'))
      );
      CREATE INDEX IF NOT EXISTS idx_chat_attachments_user_thread
        ON chat_attachments(user_id, thread_id);
      CREATE TABLE IF NOT EXISTS chat_message_attachments (
        message_id INTEGER NOT NULL REFERENCES chat_messages(id) ON DELETE CASCADE,
        attachment_id TEXT NOT NULL REFERENCES chat_attachments(id) ON DELETE CASCADE,
        ordinal INTEGER NOT NULL,
        PRIMARY KEY (message_id, attachment_id),
        UNIQUE (message_id, ordinal)
      );
      CREATE TABLE IF NOT EXISTS chat_logs (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        started_at TEXT NOT NULL,
        prompt_preview TEXT NOT NULL,
        duration_ms INTEGER NOT NULL,
        status TEXT NOT NULL,
        response_length INTEGER NOT NULL,
        error_message TEXT,
        days_context INTEGER,
        type TEXT,
        source TEXT,
        details TEXT,
        thread_id INTEGER REFERENCES chat_threads(id),
        user_id INTEGER REFERENCES users(id)
      );
      -- idx_chat_logs_user is created AFTER the lazy ALTER below, not here:
      -- on a pre-#494 DB the CREATE TABLE above is a no-op, so indexing
      -- user_id at this point would reference a column that doesn't exist yet.
      CREATE INDEX IF NOT EXISTS idx_chat_logs_started ON chat_logs(started_at DESC);
      -- Issue #421 — Coach-authored, recovery-tuned workout plans. Tenant data
      -- (user_id scoped) but NOT a Phase-D domain table (no composite-PK
      -- rebuild, no scoped.test.ts DOMAIN_TABLES guard). All reads still route
      -- through forUser(userId) with a trailing user_id placeholder; writes
      -- stamp user_id. plan_json holds the PlanStructure JSON, recovery_context
      -- an optional JSON snapshot.
      CREATE TABLE IF NOT EXISTS workout_plans (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        user_id INTEGER NOT NULL,
        title TEXT NOT NULL,
        tag TEXT,
        description TEXT,
        created_by TEXT NOT NULL DEFAULT 'coach',
        is_active INTEGER NOT NULL DEFAULT 0,
        plan_json TEXT NOT NULL,
        recovery_context TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      );
      CREATE INDEX IF NOT EXISTS idx_workout_plans_user ON workout_plans(user_id, updated_at DESC);
      CREATE TABLE IF NOT EXISTS app_settings (
        key TEXT PRIMARY KEY,
        value TEXT
      );
      CREATE TABLE IF NOT EXISTS insights (
        date TEXT PRIMARY KEY,
        insight TEXT,
        created_at TEXT
      );
      CREATE TABLE IF NOT EXISTS sync_logs (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        started_at TEXT NOT NULL,
        duration_ms INTEGER NOT NULL,
        status TEXT NOT NULL,
        recovery_count INTEGER,
        sleep_count INTEGER,
        workouts_count INTEGER,
        error_message TEXT,
        source TEXT,
        details TEXT,
        partial INTEGER NOT NULL DEFAULT 0,
        user_id INTEGER REFERENCES users(id)
      );
      -- idx_sync_logs_user: created after the lazy ALTER, same reason as above.
      CREATE INDEX IF NOT EXISTS idx_sync_logs_started ON sync_logs(started_at DESC);
      -- route_logs itself is bootstrapped and migrated by
      -- migrateRouteLogsSchema() below (issue #505), not inline here — it's
      -- the one table whose migration needs to run from two different
      -- connections (see that function's doc comment), so it's the one
      -- table pulled out of this shared schema string.
      CREATE TABLE IF NOT EXISTS users (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        apple_sub TEXT UNIQUE,
        email TEXT,
        name TEXT,
        timezone TEXT,
        created_at TEXT NOT NULL DEFAULT (datetime('now'))
      );
      CREATE TABLE IF NOT EXISTS sessions (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        user_id INTEGER NOT NULL REFERENCES users(id),
        token TEXT UNIQUE NOT NULL,
        expires_at TEXT NOT NULL,
        created_at TEXT NOT NULL DEFAULT (datetime('now'))
      );
      CREATE INDEX IF NOT EXISTS idx_sessions_token ON sessions(token);
      -- KEEP IN SYNC WITH streamlit/whoop/integrations.py (Python helpers).
      -- access_token and refresh_token are encrypted with VAULT_KEY via NaCl
      -- secretbox; key_version pairs the row with the key used to encrypt.
      -- Column name is "scopes" (plural); public-API callers see "scope"
      -- (singular) to match the Whoop OAuth response shape.
      CREATE TABLE IF NOT EXISTS integrations (
        user_id INTEGER NOT NULL REFERENCES users(id),
        provider TEXT NOT NULL,
        access_token TEXT NOT NULL,
        refresh_token TEXT NOT NULL,
        expires_at TEXT NOT NULL,
        scopes TEXT,
        token_type TEXT,
        raw TEXT,
        key_version INTEGER NOT NULL DEFAULT 1,
        needs_reauth INTEGER NOT NULL DEFAULT 0,
        updated_at TEXT NOT NULL,
        PRIMARY KEY (user_id, provider)
      );
      -- Per-provider lookup for the Phase C sync orchestrator (iterate every
      -- user with a Whoop integration, schedule a refresh).
      CREATE INDEX IF NOT EXISTS idx_integrations_provider ON integrations(provider);
      -- Per-user app preferences. Single typed row per user. Provider keys
      -- are encrypted via NaCl secretbox (same key/key_version scheme as
      -- integrations); NULL means "use server fallback". Other columns are
      -- plaintext and nullable until the user sets a preference.
      CREATE TABLE IF NOT EXISTS user_settings (
        user_id INTEGER PRIMARY KEY REFERENCES users(id),
        anthropic_key TEXT,
        anthropic_key_version INTEGER,
        cursor_key TEXT,
        cursor_key_version INTEGER,
        model_pref TEXT,
        coach_effort TEXT,
        cursor_model_params TEXT,
        timezone TEXT,
        monthly_token_cap INTEGER,
        coach_goals TEXT,
        onboarded_at TEXT,
        tz TEXT,
        system_prompt TEXT,
        distance_unit TEXT,
        primary_device TEXT,
        updated_at TEXT NOT NULL,
        -- When each provider key was last saved or removed. A Coach turn that
        -- failed on an earlier key no longer describes the current one.
        anthropic_key_set_at TEXT,
        cursor_key_set_at TEXT,
        -- The user's own ChatGPT plan connection (OAuth registration + grant)
        -- and an in-progress sign-in, each encrypted JSON. See
        -- lib/coach/chatgpt-connections.ts.
        chatgpt_connection TEXT,
        chatgpt_connection_version INTEGER,
        chatgpt_pending TEXT
      );
      -- APNs device tokens for push notifications. Composite PK on
      -- (user_id, token); UNIQUE INDEX on token alone so a token reappearing
      -- under a different user_id (device handed off) is detectable as a
      -- conflict and resolved via INSERT … ON CONFLICT(token) DO UPDATE.
      CREATE TABLE IF NOT EXISTS device_tokens (
        user_id INTEGER NOT NULL REFERENCES users(id),
        token TEXT NOT NULL,
        platform TEXT NOT NULL,
        env TEXT NOT NULL,
        app_version TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        PRIMARY KEY (user_id, token)
      );
      CREATE UNIQUE INDEX IF NOT EXISTS idx_device_tokens_token ON device_tokens(token);
      -- Sustained-failure incidents (#444). One row per (user, trigger kind);
      -- status flips open -> resolved and back, which debounces alerts to one
      -- per incident. Written only when COACH_FAILURE_ALERTS is log|push.
      CREATE TABLE IF NOT EXISTS failure_incidents (
        user_id INTEGER NOT NULL,
        kind TEXT NOT NULL,
        status TEXT NOT NULL,
        cause TEXT,
        opened_at TEXT,
        resolved_at TEXT,
        notified_at TEXT,
        delivery TEXT,
        PRIMARY KEY (user_id, kind)
      );
      -- Dead-letter queue for Whoop webhook deliveries. Every signature-valid
      -- event lands here pending; handler outcome moves it to succeeded /
      -- failed / discarded. Failed rows can be replayed via
      -- /api/admin/webhook/replay so a transient handler bug isn't a silent
      -- data loss past Whoop's 5x retry window.
      CREATE TABLE IF NOT EXISTS webhook_events (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        received_at TEXT NOT NULL,
        event_type TEXT NOT NULL,
        resource_id TEXT NOT NULL,
        trace_id TEXT,
        payload TEXT NOT NULL,
        attempts INTEGER NOT NULL DEFAULT 0,
        last_attempt_at TEXT,
        last_error TEXT,
        status TEXT NOT NULL DEFAULT 'pending'
      );
      CREATE INDEX IF NOT EXISTS idx_webhook_events_status ON webhook_events(status);
      CREATE INDEX IF NOT EXISTS idx_webhook_events_received_at ON webhook_events(received_at);
      -- Issue #388 — unified logs view storage.
      --  server_logs: warn+ events from the backend logger module. INFO stays
      --  in journald (volume control). Use module + trace_id to correlate.
      --  client_logs: errors, pageviews, key clicks, lifecycle from web + iOS.
      --  source='web'|'ios' distinguishes; kind='error'|'pageview'|'click'|
      --  'lifecycle'|'event' is the routable type. Both feed the unified
      --  /logs timeline.
      CREATE TABLE IF NOT EXISTS server_logs (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        created_at TEXT NOT NULL,
        level TEXT NOT NULL,
        module TEXT NOT NULL,
        message TEXT NOT NULL,
        details TEXT,
        user_id INTEGER,
        trace_id TEXT
      );
      CREATE INDEX IF NOT EXISTS idx_server_logs_created ON server_logs(created_at DESC);
      CREATE INDEX IF NOT EXISTS idx_server_logs_level ON server_logs(level);
      CREATE INDEX IF NOT EXISTS idx_server_logs_module ON server_logs(module);
      CREATE TABLE IF NOT EXISTS client_logs (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        created_at TEXT NOT NULL,
        source TEXT NOT NULL,
        level TEXT NOT NULL,
        kind TEXT NOT NULL,
        message TEXT NOT NULL,
        details TEXT,
        user_id INTEGER NOT NULL REFERENCES users(id),
        user_agent TEXT,
        app_version TEXT
      );
      CREATE INDEX IF NOT EXISTS idx_client_logs_created ON client_logs(created_at DESC);
      CREATE INDEX IF NOT EXISTS idx_client_logs_source ON client_logs(source);
      CREATE INDEX IF NOT EXISTS idx_client_logs_kind ON client_logs(kind);
      CREATE INDEX IF NOT EXISTS idx_client_logs_user_created
        ON client_logs(user_id, created_at DESC);
      CREATE TABLE IF NOT EXISTS perf_metrics (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        created_at TEXT NOT NULL,
        source TEXT NOT NULL,
        metric TEXT NOT NULL,
        value REAL NOT NULL,
        rating TEXT,
        path TEXT,
        navigation_type TEXT,
        user_id INTEGER NOT NULL REFERENCES users(id),
        user_agent TEXT,
        app_version TEXT
      );
      CREATE INDEX IF NOT EXISTS idx_perf_metrics_created ON perf_metrics(created_at DESC);
      CREATE INDEX IF NOT EXISTS idx_perf_metrics_metric ON perf_metrics(metric);
      CREATE INDEX IF NOT EXISTS idx_perf_metrics_user_created
        ON perf_metrics(user_id, created_at DESC);
    `);
    db.prepare("INSERT OR IGNORE INTO users (id) VALUES (1)").run();
    const cols = db.prepare("PRAGMA table_info(chat_logs)").all() as { name: string }[];
    if (!cols.some((c) => c.name === "type")) {
      db.exec("ALTER TABLE chat_logs ADD COLUMN type TEXT");
    }
    if (!cols.some((c) => c.name === "details")) {
      db.exec("ALTER TABLE chat_logs ADD COLUMN details TEXT");
    }
    if (!cols.some((c) => c.name === "source")) {
      db.exec("ALTER TABLE chat_logs ADD COLUMN source TEXT");
    }
    if (!cols.some((c) => c.name === "thread_id")) {
      db.exec("ALTER TABLE chat_logs ADD COLUMN thread_id INTEGER REFERENCES chat_threads(id)");
    }
    db.exec("CREATE INDEX IF NOT EXISTS idx_chat_logs_thread ON chat_logs(thread_id, id DESC)");
    const syncCols = db.prepare("PRAGMA table_info(sync_logs)").all() as { name: string }[];
    if (!syncCols.some((c) => c.name === "details")) {
      db.exec("ALTER TABLE sync_logs ADD COLUMN details TEXT");
    }
    if (!syncCols.some((c) => c.name === "partial")) {
      db.exec("ALTER TABLE sync_logs ADD COLUMN partial INTEGER NOT NULL DEFAULT 0");
    }
    // Issue #494 — tenant-scope chat_logs / sync_logs / journal.
    //
    // Nullable INTEGER: existing rows pre-date the column and cannot be given
    // a NOT NULL value at ALTER time. A REFERENCES clause is legal here only
    // because the default is NULL (SQLite rejects ADD COLUMN with REFERENCES +
    // non-NULL DEFAULT while foreign_keys=ON — see the workouts ALTER below).
    //
    // Reads filter on `user_id = ?`, so a NULL row is invisible to every
    // tenant — the secure default.
    if (!cols.some((c) => c.name === "user_id")) {
      addUserIdColumnAndClaimLegacyRows(db, "chat_logs");
    }
    db.exec("CREATE INDEX IF NOT EXISTS idx_chat_logs_user ON chat_logs(user_id, id DESC)");
    if (!syncCols.some((c) => c.name === "user_id")) {
      addUserIdColumnAndClaimLegacyRows(db, "sync_logs");
    }
    db.exec("CREATE INDEX IF NOT EXISTS idx_sync_logs_user ON sync_logs(user_id, id DESC)");
    // `journal` is NOT created by this app — it's an optional, externally
    // populated table that does not exist in the current production DB. We
    // deliberately do not CREATE it here: inventing a schema for a table we
    // never write would guess at columns the real producer owns, and
    // getJournalRange() already degrades to [] when the table is absent. So
    // the ALTER is gated on the table existing; the moment it does, it gets
    // scoped like everything else.
    if (hasTable(db, "journal")) {
      if (!hasColumn(db, "journal", "user_id")) {
        addUserIdColumnAndClaimLegacyRows(db, "journal");
      }
      if (hasColumn(db, "journal", "date")) {
        db.exec(
          "CREATE INDEX IF NOT EXISTS idx_journal_user_date ON journal(user_id, date)"
        );
      }
    }
    // route_logs — issue #505: bootstrap + every lazy ALTER for this table
    // live in one place (migrateRouteLogsSchema).
    migrateRouteLogsSchema(db);
    const insightCols = db.prepare("PRAGMA table_info(insights)").all() as { name: string }[];
    if (!insightCols.some((c) => c.name === "created_at")) {
      db.exec("ALTER TABLE insights ADD COLUMN created_at TEXT");
    }
    // #588: rebuild the legacy date-only key once, preserving its sole owner.
    if (!insightCols.some((c) => c.name === "user_id")) {
      db.transaction(() => {
        const identityWhere = hasColumn(db!, "users", "apple_sub")
          ? "apple_sub IS NOT NULL OR email IS NOT NULL"
          : "email IS NOT NULL";
        const realUsers = db!.prepare(`SELECT id FROM users WHERE ${identityWhere}`).all() as { id: number }[];
        const allUsers = db!.prepare("SELECT id FROM users").all() as { id: number }[];
        const owner = realUsers.length === 1 ? realUsers[0].id
          : allUsers.length === 1 ? allUsers[0].id : null;
        // An ambiguous legacy owner stays NULL and invisible to every tenant.
        db!.exec(`
          CREATE TABLE insights_scoped (
            user_id INTEGER REFERENCES users(id),
            date TEXT NOT NULL,
            insight TEXT,
            created_at TEXT,
            PRIMARY KEY (user_id, date)
          );
        `);
        db!.prepare(`INSERT INTO insights_scoped (user_id, date, insight, created_at)
          SELECT ?, date, insight, created_at FROM insights`).run(owner);
        db!.exec("DROP TABLE insights; ALTER TABLE insights_scoped RENAME TO insights");
      }).immediate();
    }
    // Unit the brief was written in ("km" | "mi"); NULL = legacy, read as km.
    // Re-read the columns: the rebuild above may have replaced the table.
    const insightColsNow = db.prepare("PRAGMA table_info(insights)").all() as { name: string }[];
    if (!insightColsNow.some((c) => c.name === "distance_unit")) {
      db.exec("ALTER TABLE insights ADD COLUMN distance_unit TEXT");
    }
    db.exec(`
      CREATE TABLE IF NOT EXISTS ai_generation_state (
        user_id INTEGER NOT NULL REFERENCES users(id),
        kind TEXT NOT NULL,
        last_failed_at TEXT NOT NULL,
        error_class TEXT NOT NULL,
        failure_count INTEGER NOT NULL,
        key_hash TEXT,
        PRIMARY KEY (user_id, kind)
      );
      -- Issue #525: last-known health of server-side credentials (today only
      -- the shared CURSOR_API_KEY), written by the keepalive-driven probe in
      -- lib/coach/shared-key-probe.ts. One row per credential name. Holds
      -- status + timestamps only — never key material or a key fingerprint.
      CREATE TABLE IF NOT EXISTS credential_health (
        credential TEXT PRIMARY KEY,
        status TEXT NOT NULL,
        last_checked TEXT NOT NULL,
        last_ok TEXT,
        consecutive_invalid INTEGER NOT NULL DEFAULT 0,
        incident_open INTEGER NOT NULL DEFAULT 0,
        detail TEXT
      );
      -- UNUSED since the Environment page was removed (kept: the production
      -- schema is additive-only and never dropped). Cached daily weather,
      -- daylight and air quality from Open-Meteo (keyless public API). Keyed by
      -- LOCATION, not user: it is public
      -- data about a place, and joins to a user's Whoop rows by date at read
      -- time. weather_source is 'archive' (final) or 'forecast' (recent,
      -- replaced by archive values once available). aq_fetched_at is set
      -- whenever air quality was asked for that date, even if it came back
      -- null, and archive_checked_at whenever the archive was asked, so old
      -- dates with no coverage are not re-asked forever. Upserts never let a
      -- null replace a value already cached.
      CREATE TABLE IF NOT EXISTS environment_daily (
        location_key TEXT NOT NULL,
        date TEXT NOT NULL,
        temp_min_c REAL,
        temp_max_c REAL,
        precip_mm REAL,
        sunrise TEXT,
        sunset TEXT,
        daylight_h REAL,
        weather_source TEXT,
        weather_fetched_at TEXT,
        archive_checked_at TEXT,
        pm25_mean REAL,
        us_aqi_max REAL,
        aq_fetched_at TEXT,
        PRIMARY KEY (location_key, date)
      );
    `);
    // environment_daily gained archive_checked_at after the table was first
    // created on dev databases; CREATE TABLE IF NOT EXISTS won't add it.
    if (!hasColumn(db, "environment_daily", "archive_checked_at")) {
      db.exec("ALTER TABLE environment_daily ADD COLUMN archive_checked_at TEXT");
    }
    const chatCols = db.prepare("PRAGMA table_info(chat_messages)").all() as {
      name: string;
    }[];
    if (!chatCols.some((c) => c.name === "blocks")) {
      db.exec("ALTER TABLE chat_messages ADD COLUMN blocks TEXT");
    }
    if (!chatCols.some((c) => c.name === "thread_id")) {
      db.exec("ALTER TABLE chat_messages ADD COLUMN thread_id INTEGER REFERENCES chat_threads(id)");
    }
    if (!chatCols.some((c) => c.name === "status")) {
      db.exec("ALTER TABLE chat_messages ADD COLUMN status TEXT DEFAULT 'complete'");
    }
    if (!chatCols.some((c) => c.name === "work_log")) {
      db.exec("ALTER TABLE chat_messages ADD COLUMN work_log TEXT");
    }
    if (!chatCols.some((c) => c.name === "presentation_blocks")) {
      db.exec("ALTER TABLE chat_messages ADD COLUMN presentation_blocks TEXT");
    }
    // The "<provider>:<model>" that wrote an assistant row, so clients can
    // mark where a conversation moved to another model. NULL on rows from
    // before the column, and on user rows.
    if (!chatCols.some((c) => c.name === "model")) {
      db.exec("ALTER TABLE chat_messages ADD COLUMN model TEXT");
    }
    db.exec("CREATE INDEX IF NOT EXISTS idx_chat_messages_thread ON chat_messages(thread_id, id)");
    // Issue #608 — context-window meter. Prompt size (input + cache read +
    // cache creation tokens) of the LAST model call in the thread's latest
    // turn. Nullable: threads that predate the column, or have never had a
    // reply, have no figure and show no meter (not "0").
    // context_approximate = 1 when the provider only reports a per-turn
    // cumulative snapshot (Cursor), so the UI marks it "~".
    const threadCols = db.prepare("PRAGMA table_info(chat_threads)").all() as { name: string }[];
    if (!threadCols.some((c) => c.name === "context_tokens")) {
      db.exec("ALTER TABLE chat_threads ADD COLUMN context_tokens INTEGER");
    }
    if (!threadCols.some((c) => c.name === "context_approximate")) {
      db.exec("ALTER TABLE chat_threads ADD COLUMN context_approximate INTEGER NOT NULL DEFAULT 0");
    }
    const sleepCols = db.prepare("PRAGMA table_info(sleep)").all() as { name: string }[];
    const sleepNeedColumns = [
      "need_from_baseline_ms",
      "need_from_debt_ms",
      "need_from_strain_ms",
      "need_from_nap_ms",
    ];
    let addedSleepNeedColumn = false;
    for (const col of sleepNeedColumns) {
      if (!sleepCols.some((c) => c.name === col)) {
        db.exec(`ALTER TABLE sleep ADD COLUMN ${col} INTEGER`);
        addedSleepNeedColumn = true;
      }
    }
    if (addedSleepNeedColumn) {
      db.exec(`
        UPDATE sleep SET
          need_from_baseline_ms = COALESCE(need_from_baseline_ms, json_extract(raw, '$.score.sleep_needed.baseline_milli')),
          need_from_debt_ms = COALESCE(need_from_debt_ms, json_extract(raw, '$.score.sleep_needed.need_from_sleep_debt_milli')),
          need_from_strain_ms = COALESCE(need_from_strain_ms, json_extract(raw, '$.score.sleep_needed.need_from_recent_strain_milli')),
          need_from_nap_ms = COALESCE(need_from_nap_ms, json_extract(raw, '$.score.sleep_needed.need_from_recent_nap_milli'))
        WHERE raw IS NOT NULL
          AND (need_from_baseline_ms IS NULL OR need_from_debt_ms IS NULL OR need_from_strain_ms IS NULL OR need_from_nap_ms IS NULL)
      `);
    }
    for (const col of ["start_local", "end_local"]) {
      if (!sleepCols.some((c) => c.name === col)) {
        db.exec(`ALTER TABLE sleep ADD COLUMN ${col} TEXT`);
      }
    }
    const userCols = db.prepare("PRAGMA table_info(users)").all() as { name: string }[];
    if (!userCols.some((c) => c.name === "apple_sub")) {
      db.exec("ALTER TABLE users ADD COLUMN apple_sub TEXT");
      db.exec("CREATE UNIQUE INDEX IF NOT EXISTS idx_users_apple_sub ON users(apple_sub)");
    }
    if (!userCols.some((c) => c.name === "timezone")) {
      db.exec("ALTER TABLE users ADD COLUMN timezone TEXT");
    }
    // Case-insensitive uniqueness on email — guards against duplicate user rows
    // across SIWA merges and (future) Google sign-in.
    db.exec(
      "CREATE UNIQUE INDEX IF NOT EXISTS users_email_unique ON users(LOWER(email)) WHERE email IS NOT NULL"
    );
    // Lazy ALTER for older `integrations` rows that pre-dated key_version.
    const integrationCols = db
      .prepare("PRAGMA table_info(integrations)")
      .all() as { name: string }[];
    if (
      integrationCols.length > 0 &&
      !integrationCols.some((c) => c.name === "key_version")
    ) {
      db.exec(
        "ALTER TABLE integrations ADD COLUMN key_version INTEGER NOT NULL DEFAULT 1"
      );
    }
    if (
      integrationCols.length > 0 &&
      !integrationCols.some((c) => c.name === "needs_reauth")
    ) {
      db.exec(
        "ALTER TABLE integrations ADD COLUMN needs_reauth INTEGER NOT NULL DEFAULT 0"
      );
    }
    // Phase D — provider_user_id maps a remote provider's user id (e.g.
    // Whoop's `evt.user_id` in webhook payloads) → our local user_id, so
    // webhook events arrive at the right tenant. Populated in the OAuth
    // callback and lazy-backfilled from `runWhoopSync`. NULL until the first
    // profile fetch succeeds.
    if (
      integrationCols.length > 0 &&
      !integrationCols.some((c) => c.name === "provider_user_id")
    ) {
      db.exec("ALTER TABLE integrations ADD COLUMN provider_user_id TEXT");
    }
    db.exec(
      "CREATE INDEX IF NOT EXISTS idx_integrations_provider_user ON integrations(provider, provider_user_id)"
    );

    // Phase E.1 — welcome wizard. Three plaintext columns on user_settings:
    //   - coach_goals: JSON-encoded `string[]` of canonical goal IDs
    //   - onboarded_at: ISO 8601 set-once stamp; gates the /welcome redirect
    //   - tz: IANA timezone, captured write-once during the wizard
    // Fresh DBs get these via the bootstrap CREATE above. The ALTERs below
    // exist for existing prod DBs that pre-date Phase E.1; each is gated by a
    // PRAGMA check so a re-run doesn't crash boot.
    const userSettingsCols = db
      .prepare("PRAGMA table_info(user_settings)")
      .all() as { name: string }[];
    if (!userSettingsCols.some((c) => c.name === "coach_goals")) {
      db.exec("ALTER TABLE user_settings ADD COLUMN coach_goals TEXT");
    }
    if (!userSettingsCols.some((c) => c.name === "onboarded_at")) {
      db.exec("ALTER TABLE user_settings ADD COLUMN onboarded_at TEXT");
    }
    if (!userSettingsCols.some((c) => c.name === "tz")) {
      db.exec("ALTER TABLE user_settings ADD COLUMN tz TEXT");
    }
    // Cursor BYOK — encrypted exactly like anthropic_key. Existing rows remain
    // NULL and continue to use the shared CURSOR_API_KEY fallback.
    if (!userSettingsCols.some((c) => c.name === "cursor_key")) {
      db.exec("ALTER TABLE user_settings ADD COLUMN cursor_key TEXT");
    }
    if (!userSettingsCols.some((c) => c.name === "cursor_key_version")) {
      db.exec("ALTER TABLE user_settings ADD COLUMN cursor_key_version INTEGER");
    }
    if (!userSettingsCols.some((c) => c.name === "coach_effort")) {
      db.exec("ALTER TABLE user_settings ADD COLUMN coach_effort TEXT");
    }
    if (!userSettingsCols.some((c) => c.name === "cursor_model_params")) {
      db.exec("ALTER TABLE user_settings ADD COLUMN cursor_model_params TEXT");
    }
    // Coach distance unit ("km" | "mi"); NULL = default (km).
    if (!userSettingsCols.some((c) => c.name === "distance_unit")) {
      db.exec("ALTER TABLE user_settings ADD COLUMN distance_unit TEXT");
    }
    // Main device ("whoop" | "oura" | "apple_health" | "garmin") that supplies the
    // user's daily metrics; NULL = not chosen (readers infer it, see
    // lib/db/daily-source.ts). Additive and replay-safe.
    if (!userSettingsCols.some((c) => c.name === "primary_device")) {
      db.exec("ALTER TABLE user_settings ADD COLUMN primary_device TEXT");
    }
    // When each provider key was last saved or removed; NULL on rows from
    // before this column (every logged failure then still counts).
    if (!userSettingsCols.some((c) => c.name === "anthropic_key_set_at")) {
      db.exec("ALTER TABLE user_settings ADD COLUMN anthropic_key_set_at TEXT");
    }
    if (!userSettingsCols.some((c) => c.name === "cursor_key_set_at")) {
      db.exec("ALTER TABLE user_settings ADD COLUMN cursor_key_set_at TEXT");
    }
    // Per-user ChatGPT plan connection, encrypted like the provider keys.
    // NULL means the user has not connected ChatGPT from the app.
    if (!userSettingsCols.some((c) => c.name === "chatgpt_connection")) {
      db.exec("ALTER TABLE user_settings ADD COLUMN chatgpt_connection TEXT");
    }
    if (!userSettingsCols.some((c) => c.name === "chatgpt_connection_version")) {
      db.exec("ALTER TABLE user_settings ADD COLUMN chatgpt_connection_version INTEGER");
    }
    if (!userSettingsCols.some((c) => c.name === "chatgpt_pending")) {
      db.exec("ALTER TABLE user_settings ADD COLUMN chatgpt_pending TEXT");
    }
    // Issue #493 — system_prompt moves from a single app-global app_settings
    // row (writable by ANY authenticated user, for every user) to a per-user
    // column here. NULL means "no per-user override" — no fallback: readers
    // simply add nothing beyond DEFAULT_SYSTEM_PROMPT for that user.
    if (!userSettingsCols.some((c) => c.name === "system_prompt")) {
      db.exec("ALTER TABLE user_settings ADD COLUMN system_prompt TEXT");
    }
    // Issue #493 follow-up (fable review) — one-time migration off the
    // legacy app-global system_prompt row. Runs once per DB file per process
    // (see openWrite()). app_settings is keyed on `key TEXT PRIMARY KEY`, so
    // this is a single indexed point lookup, not a table scan — and once the
    // row is deleted below, every later process short-circuits here.
    if (hasTable(db, "app_settings") && hasTable(db, "user_settings")) {
      const legacyPrompt = db
        .prepare("SELECT value FROM app_settings WHERE key = 'system_prompt'")
        .get() as { value: string | null } | undefined;
      if (legacyPrompt?.value) {
        // Cap defensively at migration time too — the legacy row predates
        // MAX_SYSTEM_PROMPT_LENGTH and was never validated on write.
        const value = legacyPrompt.value.slice(0, MAX_SYSTEM_PROMPT_LENGTH);
        // Transactional: copy-to-every-user then delete must be atomic. A
        // crash between the two must not be able to delete the global row
        // without every user having already received it — that would
        // silently and irrecoverably erase the owner's configured prompt.
        // Only users who currently have NULL system_prompt are touched
        // (the WHERE on the UPSERT's DO UPDATE), so anyone who already set
        // their own per-user value keeps it.
        //
        // `dbHandle` is a `const` alias of `db` (itself a `let`, reassigned
        // once at handle-open time): TypeScript only preserves non-null
        // narrowing into a closure for a `const` binding, so `db.transaction`
        // below is captured through this alias rather than `db` directly.
        const dbHandle = db;
        const migrateLegacySystemPrompt = dbHandle.transaction((promptValue: string) => {
          const users = dbHandle.prepare("SELECT id FROM users").all() as { id: number }[];
          const now = new Date().toISOString();
          const upsert = dbHandle.prepare(`
            INSERT INTO user_settings (user_id, system_prompt, updated_at)
            VALUES (?, ?, ?)
            ON CONFLICT(user_id) DO UPDATE SET
              system_prompt = excluded.system_prompt,
              updated_at = excluded.updated_at
            WHERE user_settings.system_prompt IS NULL
          `);
          for (const user of users) {
            upsert.run(user.id, promptValue, now);
          }
          dbHandle.prepare("DELETE FROM app_settings WHERE key = 'system_prompt'").run();
        });
        migrateLegacySystemPrompt(value);
      }
    }

    // Phase D — data isolation. Add `user_id` to the five domain tables so
    // every read / write is tenant-scoped. For recovery / cycles / sleep /
    // daily_summary the PK changes from `date` to composite `(user_id,
    // date)` — SQLite can't ALTER a PK, so each is a table rebuild gated by
    // a "no user_id column" check.
    rebuildDomainTablesForUserId(db);
    rebuildSleepForSleepId(db);

    // Issue #425 — HealthKit workout enrichment. Three columns on `workouts`:
    //   - source:      'whoop' (default, every existing/synced row) or
    //                  'healthkit' (a row inserted from an HK-only workout with
    //                  no Whoop parent). DEFAULT keeps Whoop sync inserts (which
    //                  don't set source) stamped 'whoop' automatically.
    //   - hr_series:   downsampled per-second HR stream JSON, or NULL when the
    //                  workout has no stream. See docs/design/healthkit-workouts.
    //   - external_id: HealthKit workout UUID — linkage + idempotency key so a
    //                  replayed ingest payload no-ops instead of duplicating.
    // Fresh DBs get these here too (the workouts CREATE above predates them).
    // Each ALTER is gated by a PRAGMA check so re-running boot is safe.
    const workoutCols = db
      .prepare("PRAGMA table_info(workouts)")
      .all() as { name: string }[];
    if (!workoutCols.some((c) => c.name === "source")) {
      db.exec("ALTER TABLE workouts ADD COLUMN source TEXT DEFAULT 'whoop'");
      // Belt-and-suspenders: ADD COLUMN ... DEFAULT backfills existing rows to
      // the default, but enforce it explicitly for any pre-existing NULLs.
      db.exec("UPDATE workouts SET source = 'whoop' WHERE source IS NULL");
    }
    if (!workoutCols.some((c) => c.name === "hr_series")) {
      db.exec("ALTER TABLE workouts ADD COLUMN hr_series JSON");
    }
    if (!workoutCols.some((c) => c.name === "external_id")) {
      db.exec("ALTER TABLE workouts ADD COLUMN external_id TEXT");
    }
    db.exec(
      "CREATE INDEX IF NOT EXISTS idx_workouts_external ON workouts(user_id, external_id)"
    );

    // Garmin Personal API activities. Kept in their own table (never in
    // `workouts`) because the Whoop sync re-upserts workouts with INSERT OR
    // REPLACE every run and would wipe anything written onto that row. The
    // `workout_id` link lives here, so it survives; the Garmin sport/distance
    // overlay is re-applied after every Whoop write (lib/garmin/store.ts).
    //   workout_id: the `workouts.id` this activity is merged into, or a
    //               `garmin:<activity_id>` row for a Garmin-only activity.
    db.exec(`
      CREATE TABLE IF NOT EXISTS garmin_activities (
        user_id INTEGER NOT NULL REFERENCES users(id),
        activity_id TEXT NOT NULL,
        start_utc TEXT NOT NULL,
        duration_sec REAL NOT NULL,
        type_key TEXT,
        sport TEXT,
        name TEXT,
        distance_m REAL,
        avg_hr REAL,
        max_hr REAL,
        avg_speed_mps REAL,
        avg_cadence_spm REAL,
        elevation_gain_m REAL,
        calories REAL,
        hr_zones JSON,
        workout_id TEXT,
        raw JSON,
        synced_at TEXT NOT NULL,
        PRIMARY KEY (user_id, activity_id)
      );
    `);
    db.exec(
      "CREATE INDEX IF NOT EXISTS idx_garmin_activities_user_start ON garmin_activities(user_id, start_utc)"
    );
    db.exec(
      "CREATE INDEX IF NOT EXISTS idx_garmin_activities_workout ON garmin_activities(user_id, workout_id)"
    );

    // Garmin original activity files and the streams derived from them. Both
    // live outside `workouts` for the same reason as garmin_activities (the
    // Whoop sync's INSERT OR REPLACE would wipe them) and are keyed by the
    // Garmin activity, not the workout row, so they follow the link.
    //   garmin_activity_files:   the zip/FIT exactly as downloaded, so nothing
    //                            is lost and streams can be re-derived offline.
    //   garmin_activity_streams: chart-ready series, simplified route + bbox
    //                            and laps. `status` 'ok' | 'no_file' |
    //                            'parse_error' (a tombstone, so a dead activity
    //                            is not retried every tick); an older
    //                            `parser_version` is re-derived from the file.
    db.exec(`
      CREATE TABLE IF NOT EXISTS garmin_activity_files (
        user_id INTEGER NOT NULL REFERENCES users(id),
        activity_id TEXT NOT NULL,
        format TEXT NOT NULL,
        bytes BLOB NOT NULL,
        sha256 TEXT NOT NULL,
        size_bytes INTEGER NOT NULL,
        fetched_at TEXT NOT NULL,
        PRIMARY KEY (user_id, activity_id)
      );
    `);
    db.exec(`
      CREATE TABLE IF NOT EXISTS garmin_activity_streams (
        user_id INTEGER NOT NULL REFERENCES users(id),
        activity_id TEXT NOT NULL,
        parser_version INTEGER NOT NULL,
        status TEXT NOT NULL,
        error TEXT,
        record_count INTEGER,
        series JSON,
        route JSON,
        laps JSON,
        parsed_at TEXT NOT NULL,
        session JSON,
        PRIMARY KEY (user_id, activity_id)
      );
    `);
    // `session`: feel / RPE from the FIT session message ({feel, rpe}), added
    // after the table first shipped — databases that already have it replay this.
    const streamCols = db
      .prepare("PRAGMA table_info(garmin_activity_streams)")
      .all() as { name: string }[];
    if (!streamCols.some((c) => c.name === "session")) {
      db.exec("ALTER TABLE garmin_activity_streams ADD COLUMN session JSON");
    }

    // Garmin's daily VO2 max estimate (metrics-service maxmet/daily), one row
    // per calendar day and sport. `value_precise` carries the extra decimal
    // Garmin reports alongside the rounded `value`.
    db.exec(`
      CREATE TABLE IF NOT EXISTS garmin_vo2max (
        user_id INTEGER NOT NULL REFERENCES users(id),
        calendar_date TEXT NOT NULL,
        sport TEXT NOT NULL,
        value_precise REAL,
        value REAL,
        synced_at TEXT NOT NULL,
        PRIMARY KEY (user_id, calendar_date, sport)
      );
    `);

    // Structured workouts the Coach scheduled to the user's Garmin watch via
    // Garmin Connect (lib/garmin/workout-delivery.ts). One row per
    // (user, date, name), which is what makes a retried tool call idempotent.
    // `workout_json` is the normalised StructuredWorkout (SI units);
    // `delivery_state` is pending | created | scheduled | sent | failed, and the
    // Garmin ids are kept even when a later step failed, so a retry resumes
    // instead of duplicating. `plan_id` points at workout_plans without an FK
    // (a plan can be removed without touching the calendar).
    db.exec(`
      CREATE TABLE IF NOT EXISTS scheduled_workouts (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        user_id INTEGER NOT NULL REFERENCES users(id),
        plan_id INTEGER,
        date TEXT NOT NULL,
        name TEXT NOT NULL,
        sport TEXT NOT NULL,
        workout_json TEXT NOT NULL,
        content_hash TEXT NOT NULL,
        garmin_workout_id TEXT,
        garmin_schedule_id TEXT,
        delivery_state TEXT NOT NULL DEFAULT 'pending',
        last_error TEXT,
        send_attempts INTEGER NOT NULL DEFAULT 0,
        last_attempt_at TEXT,
        sent_at TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        UNIQUE (user_id, date, name)
      );
      CREATE INDEX IF NOT EXISTS idx_scheduled_workouts_user_date
        ON scheduled_workouts(user_id, date);
    `);

    // Apple Health daily steps — separate from Whoop daily_summary so Whoop
    // recomputes never clobber HealthKit-only metrics.
    db.exec(`
      CREATE TABLE IF NOT EXISTS daily_steps (
        user_id INTEGER NOT NULL REFERENCES users(id),
        date TEXT NOT NULL,
        steps INTEGER NOT NULL,
        source TEXT NOT NULL DEFAULT 'apple_health',
        updated_at TEXT NOT NULL DEFAULT (datetime('now')),
        PRIMARY KEY (user_id, date)
      )
    `);
    db.exec(
      "CREATE INDEX IF NOT EXISTS idx_daily_steps_date ON daily_steps(date DESC)"
    );
    // Apple Health walking + running distance for the day, in meters. Null
    // on rows sent by builds that predate it.
    {
      const stepCols = db.prepare("PRAGMA table_info(daily_steps)").all() as { name: string }[];
      if (!stepCols.some((c) => c.name === "distance_m")) {
        db.exec("ALTER TABLE daily_steps ADD COLUMN distance_m REAL");
      }
    }

    // Apple Health (Apple Watch) daily metrics, for users whose main device is
    // Apple Health. Same column shapes as the Whoop `recovery`, `cycles`,
    // `sleep` and `daily_summary` tables so `forDaily()` can serve the existing
    // daily readers by renaming the table, not rewriting each reader. They are
    // separate tables (not rows in the Whoop ones) so a Whoop sync never
    // touches Apple data and vice versa. Apple has no recovery, strain or sleep
    // score: Coach calculates its own into those columns
    // (lib/scores/coach-scores.ts). `hrv` holds Apple's SDNN, not Whoop's RMSSD.
    // `date` is the user's local calendar day; sleep is filed on the wake day.
    db.exec(`
      CREATE TABLE IF NOT EXISTS apple_recovery (
        user_id INTEGER NOT NULL REFERENCES users(id),
        date TEXT NOT NULL,
        recovery_score REAL,
        hrv REAL,
        rhr REAL,
        spo2 REAL,
        skin_temp REAL,
        raw JSON,
        PRIMARY KEY (user_id, date)
      );
      CREATE TABLE IF NOT EXISTS apple_cycles (
        user_id INTEGER NOT NULL REFERENCES users(id),
        date TEXT NOT NULL,
        strain REAL,
        kilojoule REAL,
        avg_hr INTEGER,
        max_hr INTEGER,
        raw JSON,
        PRIMARY KEY (user_id, date)
      );
      CREATE TABLE IF NOT EXISTS apple_sleep (
        user_id INTEGER NOT NULL REFERENCES users(id),
        sleep_id TEXT NOT NULL,
        date TEXT NOT NULL,
        in_bed_ms INTEGER,
        light_ms INTEGER,
        deep_ms INTEGER,
        rem_ms INTEGER,
        awake_ms INTEGER,
        sleep_need_ms INTEGER,
        performance REAL,
        efficiency REAL,
        consistency REAL,
        respiratory_rate REAL,
        disturbances INTEGER,
        cycles INTEGER,
        nap BOOLEAN,
        need_from_baseline_ms INTEGER,
        need_from_debt_ms INTEGER,
        need_from_strain_ms INTEGER,
        need_from_nap_ms INTEGER,
        start_local TEXT,
        end_local TEXT,
        raw JSON,
        PRIMARY KEY (user_id, sleep_id)
      );
      CREATE INDEX IF NOT EXISTS idx_apple_sleep_user_date ON apple_sleep(user_id, date DESC);
      CREATE TABLE IF NOT EXISTS apple_daily_summary (
        user_id INTEGER NOT NULL REFERENCES users(id),
        date TEXT NOT NULL,
        recovery_score INTEGER,
        hrv_ms REAL,
        resting_hr INTEGER,
        sleep_hours REAL,
        sleep_efficiency REAL,
        sleep_performance INTEGER,
        day_strain REAL,
        max_hr INTEGER,
        avg_hr INTEGER,
        kilojoules REAL,
        workouts_count INTEGER,
        computed_at TEXT NOT NULL DEFAULT (datetime('now')),
        PRIMARY KEY (user_id, date)
      );
    `);

    // Garmin daily wellness for users whose main device is Garmin. Same column
    // shapes as the Whoop and Apple Health tables, so `forDaily()` serves the
    // existing readers by renaming the table. Separate tables so a Whoop or
    // Apple sync never touches Garmin data and vice versa. `hrv` is Garmin's
    // overnight average (RMSSD). Garmin has no recovery, strain or sleep
    // performance of Whoop's kind: Coach calculates its own into those columns
    // (lib/scores/coach-scores.ts), and Garmin's Body Battery at wake, Sleep
    // Score and sleep need stay in `raw`. `date` is the wake day for sleep and
    // recovery.
    db.exec(`
      CREATE TABLE IF NOT EXISTS garmin_recovery (
        user_id INTEGER NOT NULL REFERENCES users(id),
        date TEXT NOT NULL,
        recovery_score REAL,
        hrv REAL,
        rhr REAL,
        spo2 REAL,
        skin_temp REAL,
        raw JSON,
        PRIMARY KEY (user_id, date)
      );
      CREATE TABLE IF NOT EXISTS garmin_cycles (
        user_id INTEGER NOT NULL REFERENCES users(id),
        date TEXT NOT NULL,
        strain REAL,
        kilojoule REAL,
        avg_hr INTEGER,
        max_hr INTEGER,
        raw JSON,
        PRIMARY KEY (user_id, date)
      );
      CREATE TABLE IF NOT EXISTS garmin_sleep (
        user_id INTEGER NOT NULL REFERENCES users(id),
        sleep_id TEXT NOT NULL,
        date TEXT NOT NULL,
        in_bed_ms INTEGER,
        light_ms INTEGER,
        deep_ms INTEGER,
        rem_ms INTEGER,
        awake_ms INTEGER,
        sleep_need_ms INTEGER,
        performance REAL,
        efficiency REAL,
        consistency REAL,
        respiratory_rate REAL,
        disturbances INTEGER,
        cycles INTEGER,
        nap BOOLEAN,
        need_from_baseline_ms INTEGER,
        need_from_debt_ms INTEGER,
        need_from_strain_ms INTEGER,
        need_from_nap_ms INTEGER,
        start_local TEXT,
        end_local TEXT,
        raw JSON,
        PRIMARY KEY (user_id, sleep_id)
      );
      CREATE INDEX IF NOT EXISTS idx_garmin_sleep_user_date ON garmin_sleep(user_id, date DESC);
      CREATE TABLE IF NOT EXISTS garmin_daily_summary (
        user_id INTEGER NOT NULL REFERENCES users(id),
        date TEXT NOT NULL,
        recovery_score INTEGER,
        hrv_ms REAL,
        resting_hr INTEGER,
        sleep_hours REAL,
        sleep_efficiency REAL,
        sleep_performance INTEGER,
        day_strain REAL,
        max_hr INTEGER,
        avg_hr INTEGER,
        kilojoules REAL,
        workouts_count INTEGER,
        computed_at TEXT NOT NULL DEFAULT (datetime('now')),
        PRIMARY KEY (user_id, date)
      );
    `);

    // WHOOP steps are totals for physiological cycles, not calendar days.
    // A user may have multiple cycles with the same local display date, so
    // the stable WHOOP cycle ID (with tenant ID) is the primary key.
    db.exec(`
      CREATE TABLE IF NOT EXISTS whoop_cycle_steps (
        user_id INTEGER NOT NULL REFERENCES users(id),
        cycle_id INTEGER NOT NULL,
        date TEXT NOT NULL,
        cycle_start TEXT NOT NULL,
        cycle_end TEXT,
        score_state TEXT,
        step_count INTEGER CHECK (step_count IS NULL OR step_count >= 0),
        upstream_updated_at TEXT,
        fetched_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
        PRIMARY KEY (user_id, cycle_id)
      );
      CREATE INDEX IF NOT EXISTS idx_whoop_cycle_steps_user_date
        ON whoop_cycle_steps(user_id, date DESC, cycle_start DESC);
    `);

    // Fuel (food logging, Coach Lab first; docs/design/food-logging/). A
    // profile per person from the first-run questions, the food they log,
    // and each estimate Claude made from a photo or a sentence. An estimate
    // is kept so Coach can show it, wait for the person to say yes, and log
    // exactly what it showed (log_food refuses an estimate from the same
    // turn). Photos are never stored here. Enum columns are validated in
    // lib/db/fuel.ts and the routes, like the rest of the schema.
    db.exec(`
      CREATE TABLE IF NOT EXISTS fuel_profiles (
        user_id INTEGER PRIMARY KEY REFERENCES users(id),
        goal TEXT NOT NULL,
        weight_kg REAL,
        training_for TEXT,
        base_kcal INTEGER NOT NULL,
        base_source TEXT,
        protein_g INTEGER NOT NULL,
        fat_g INTEGER NOT NULL,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      );
      CREATE TABLE IF NOT EXISTS fuel_estimates (
        id TEXT PRIMARY KEY,
        user_id INTEGER NOT NULL REFERENCES users(id),
        origin TEXT NOT NULL,
        thread_id INTEGER,
        turn_id TEXT,
        date TEXT,
        meal TEXT,
        eaten_at TEXT,
        place TEXT,
        note TEXT,
        items_json TEXT NOT NULL,
        created_at TEXT NOT NULL,
        logged_at TEXT
      );
      CREATE INDEX IF NOT EXISTS idx_fuel_estimates_user
        ON fuel_estimates(user_id, created_at DESC);
      CREATE TABLE IF NOT EXISTS food_entries (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        user_id INTEGER NOT NULL REFERENCES users(id),
        date TEXT NOT NULL,
        eaten_at TEXT,
        meal TEXT NOT NULL,
        name TEXT NOT NULL,
        quantity REAL NOT NULL DEFAULT 1,
        unit TEXT,
        kcal REAL NOT NULL,
        protein_g REAL NOT NULL,
        carbs_g REAL NOT NULL,
        fat_g REAL NOT NULL,
        source TEXT NOT NULL,
        source_title TEXT,
        source_url TEXT,
        confidence TEXT,
        place TEXT,
        estimate_id TEXT,
        origin TEXT NOT NULL DEFAULT 'sheet',
        created_at TEXT NOT NULL
      );
      CREATE INDEX IF NOT EXISTS idx_food_entries_user_date
        ON food_entries(user_id, date, eaten_at);
    `);

    // Garmin days stored before Coach calculated Garmin's scores carry Body
    // Battery at wake as `recovery_score` and Garmin's Sleep Score as
    // `performance`. Recalculate every stored Garmin day once, so a history
    // never mixes the two kinds of number. This rewrites data, not the schema:
    // a failure is logged and tried again by the next process, and never stops
    // the database from opening.
    if (!db.prepare("SELECT 1 FROM app_settings WHERE key = 'garmin_coach_scores'").get()) {
      try {
        recalculateStoredGarminScores(db);
        db.exec("INSERT OR IGNORE INTO app_settings (key, value) VALUES ('garmin_coach_scores', '1')");
      } catch (err) {
        console.error("[openWrite] Garmin score recalculation failed:", err);
      }
    }

    // Per-tenant change counter for the PR-stats cache (issue #591). PR stats
    // are derived from the recovery and sleep tables only, and any insert,
    // edit or delete of one of a tenant's rows there - from sync, webhook,
    // backfill, HealthKit ingest or a manual repair - bumps that tenant's
    // `pr_stats_version:<user_id>` counter in app_settings, so a cached result
    // can never outlive the rows it came from. Triggers (not write-path hooks)
    // so no writer can forget to invalidate. The counter lives in the generic
    // app_settings key/value table on purpose: a new table with a user_id
    // column would need its own account-merge strategy (auth.ts).
    // `pr_stats_triggers` marks that the triggers exist; readers refuse to
    // cache without it. KEEP THIS LAST: the table rebuilds above DROP/RENAME
    // recovery and sleep, which would silently take their triggers with them.
    // The Apple Health and Garmin daily tables feed the same stats (for users whose main
    // device is Apple Health or Garmin), so they bump the same per-tenant counter.
    for (const table of ["recovery", "sleep", "apple_recovery", "apple_sleep", "garmin_recovery", "garmin_sleep"]) {
      for (const [event, ref] of [["INSERT", "NEW"], ["UPDATE", "NEW"], ["DELETE", "OLD"]] as const) {
        db.exec(`
          CREATE TRIGGER IF NOT EXISTS trg_pr_stats_version_${table}_${event.toLowerCase()}
          AFTER ${event} ON ${table}
          BEGIN
            ${PR_STATS_BUMP_SQL.replaceAll("$ROW", ref)}
          END;
        `);
      }
      // An UPDATE that moves a row to another tenant changes both tenants: the
      // trigger above bumps the new owner, this one bumps the old one.
      db.exec(`
        CREATE TRIGGER IF NOT EXISTS trg_pr_stats_version_${table}_update_old
        AFTER UPDATE OF user_id ON ${table} WHEN OLD.user_id IS NOT NEW.user_id
        BEGIN
          ${PR_STATS_BUMP_SQL.replaceAll("$ROW", "OLD")}
        END;
      `);
    }
    db.exec(
      "INSERT OR IGNORE INTO app_settings (key, value) VALUES ('pr_stats_triggers', '1')",
    );

  } catch (err) {
    // Surfacing the error is critical: silent null returns hide schema
    // migration bugs (e.g. ALTER ADD COLUMN with FK + non-NULL DEFAULT
    // under foreign_keys=ON). Log to stderr; openWrite() still returns null
    // and callers can decide what to do.
    console.error("[openWrite] migration failed:", err);
    throw err;
  }
}

/**
 * The shared read-only handle. Returns null if the file doesn't exist yet.
 * Does NOT run the schema bootstrap: a table may not exist yet on a DB that
 * openWrite() has never touched, so callers either guard with hasTable() or
 * use openRead()/safeReadQuery().
 */
export function open(): DB | null {
  const slot = currentSlot();
  if (!slot) return null;
  if (slot.read) return slot.read;
  try {
    // No `foreign_keys = ON` here — SQLite ignores FK pragmas on read-only
    // handles, so it would just be cargo-culted noise.
    slot.read = adopt(
      new Database(slot.path, { readonly: true, fileMustExist: true, timeout: BUSY_TIMEOUT_MS }),
    );
    return slot.read;
  } catch {
    return null;
  }
}

/**
 * The shared read-only handle, with the schema guaranteed to be migrated.
 * For pure reads of tables that openWrite() owns (users, sessions,
 * user_settings, chat_*): the one-time bootstrap runs on first use (it needs
 * the write handle exactly once per DB file), and after that the read itself
 * runs on the read-only connection and never takes SQLite's write lock.
 */
export function openRead(): DB | null {
  return openWrite() ? open() : null;
}

const STATEMENT_CACHE_LIMIT = 256;
const statementCaches = new WeakMap<DB, Map<string, Database.Statement>>();

/** db.prepare() with a per-handle cache. Only for handles from open() /
 *  openWrite(); the cache dies with the handle. Bounded so dynamically built
 *  SQL can't grow it without limit. */
export function prepareCached(db: DB, sql: string): Database.Statement {
  let cache = statementCaches.get(db);
  if (!cache) {
    cache = new Map();
    statementCaches.set(db, cache);
  }
  let stmt = cache.get(sql);
  if (!stmt) {
    if (cache.size >= STATEMENT_CACHE_LIMIT) cache.clear();
    stmt = db.prepare(sql);
    cache.set(sql, stmt);
  }
  return stmt;
}

export function hasTable(db: DB, name: string): boolean {
  const row = db
    .prepare("SELECT name FROM sqlite_master WHERE type='table' AND name=?")
    .get(name) as { name: string } | undefined;
  return !!row;
}

export function hasColumn(db: DB, table: string, column: string): boolean {
  const rows = db.prepare(`PRAGMA table_info(${table})`).all() as { name: string }[];
  return rows.some((row) => row.name === column);
}

export function dateRangeClause(startDate: string, endDate: string): {
  clause: string;
  params: [string, string];
} {
  return {
    clause: "date >= ? AND date <= ?",
    params: [startDate, endDate],
  };
}

/**
 * Sanitize a `days` LIMIT value so it can be safely inlined as a SQL literal.
 * Inlining lets `user_id = ?` remain the trailing placeholder — the wrapper's
 * binding convention. Defaults to 30 on invalid input; capped at 3650 (~10y)
 * to keep degenerate inputs from melting the DB.
 */
export function safeDays(days: number): number {
  if (!Number.isFinite(days)) return 30;
  const n = Math.floor(days);
  if (n <= 0) return 30;
  return Math.min(n, 3650);
}

/** Most points a SQL-downsampled trend returns (see `sampledTrendSql`). */
export const TREND_MAX_POINTS = 365;

/**
 * Downsample a newest-first trend in SQL instead of shipping every row to JS.
 *
 * `inner` is the caller's own "newest first, LIMIT n" SELECT (it keeps its
 * `user_id = ?` placeholder as the only `?`, so the forUser() binding
 * convention still holds). Rows are numbered newest-first and every
 * `ceil(n / maxPoints)`-th row is kept. The two newest rows are always kept so
 * "latest" and "previous" readings derived from the tail stay exact. When the
 * trend already has `maxPoints` rows or fewer, the stride is 1 and the result
 * is identical to the un-sampled query. Output is oldest-first, like
 * `getRecoveryTrend` and friends.
 */
export function sampledTrendSql(
  columns: string,
  inner: string,
  maxPoints: number = TREND_MAX_POINTS,
): string {
  const m = Math.max(2, Math.floor(maxPoints));
  return `SELECT ${columns} FROM (
    SELECT ${columns}, ROW_NUMBER() OVER (ORDER BY date DESC) AS rn, COUNT(*) OVER () AS n
    FROM (${inner})
  ) WHERE rn <= 2 OR (rn - 1) % ((n + ${m} - 1) / ${m}) = 0 ORDER BY date ASC`;
}

/** Run `fn` on the shared read-only handle. Null if the DB is missing or `fn`
 *  throws. No schema bootstrap — see open(). */
export function safeQuery<T>(fn: (db: DB) => T): T | null {
  const db = open();
  if (!db) return null;
  try {
    return fn(db);
  } catch {
    return null;
  }
}

/** Run `fn` on the shared read-only handle after the one-time schema
 *  bootstrap. Use for pure reads of tables openWrite() owns; same null-on-
 *  failure contract as safeWriteQuery. Never takes the write lock. */
export function safeReadQuery<T>(fn: (db: DB) => T): T | null {
  const db = openRead();
  if (!db) return null;
  try {
    return fn(db);
  } catch {
    return null;
  }
}

/** Run `fn` on the shared read-write handle. Only for callbacks that write;
 *  pure reads belong in safeReadQuery. */
export function safeWriteQuery<T>(fn: (db: DB) => T): T | null {
  const db = openWrite();
  if (!db) return null;
  try {
    return fn(db);
  } catch {
    return null;
  }
}

// ---------------------------------------------------------------------------
// Issue #494 — log/journal user_id migration
// ---------------------------------------------------------------------------

/**
 * Add the `user_id` column to `table` and, in the SAME transaction, claim the
 * rows that pre-date it for the sole account — but ONLY when the DB has
 * exactly one user.
 *
 * The claim MUST be bound to the ALTER like this rather than run on every
 * `openWrite()` behind a "one user exists" check. NULL is not only a legacy
 * marker after this migration — it is a deliberate value. The webhook route
 * writes `user_id: null` for deliveries it cannot attribute (bad signature
 * payload, or a Whoop account with no local mapping) precisely so those rows
 * stay invisible to every tenant's /logs and, critically, to every tenant's
 * sync-cooldown gate. A recurring claim would adopt them for the sole user,
 * letting a Whoop-signed webhook for a STRANGER's account suppress the real
 * user's sync — a residual echo of the bug this issue fixes.
 *
 * It also closes a worse transition: a multi-user DB that drops back to one
 * account (reachable via the mergeUserInto DELETE) would otherwise let the
 * survivor claim NULL rows that were deliberately left unreadable, which can
 * include another tenant's chat_logs.prompt_preview.
 *
 * Running ALTER + UPDATE in one transaction also means the two can't be
 * separated by a crash: either the column exists with legacy rows claimed, or
 * neither happened and the next open retries. Being gated on the ALTER makes
 * it inherently one-shot, which also drops the standing three-UPDATEs-per-
 * openWrite() cost of the previous shape.
 *
 * On a multi-user DB nothing is claimed: there is no defensible owner, so the
 * rows stay NULL and stay invisible (fail closed).
 */
function addUserIdColumnAndClaimLegacyRows(db: DB, table: string): void {
  const userRows = db.prepare("SELECT id FROM users").all() as { id: number }[];
  const soleUserId = userRows.length === 1 ? userRows[0].id : null;
  const migrate = db.transaction(() => {
    db.exec(`ALTER TABLE ${table} ADD COLUMN user_id INTEGER REFERENCES users(id)`);
    if (soleUserId !== null) {
      // Every row visible here predates the column by construction, so this
      // cannot touch a deliberately-NULL row written after the migration.
      db.prepare(`UPDATE ${table} SET user_id = ? WHERE user_id IS NULL`).run(
        soleUserId,
      );
    }
  });
  migrate();
}

// ---------------------------------------------------------------------------
// Issue #505 — route_logs bootstrap + migration (called from the one-time
// openWrite() migration pass)
// ---------------------------------------------------------------------------

const ROUTE_LOGS_INDEX_NAME = "idx_route_logs_user";
// Canonical definition of idx_route_logs_user, deliberately WITHOUT
// "IF NOT EXISTS" — SQLite strips that clause from the text it stores in
// sqlite_master, so a comparison literal that included it would never match
// the stored row and the gate below would silently no-op forever, firing the
// DROP+CREATE rebuild on every call (see migrateRouteLogsSchema()'s doc
// comment for why that's the exact regression this constant exists to
// prevent).
const ROUTE_LOGS_INDEX_DEFINITION =
  "CREATE INDEX idx_route_logs_user ON route_logs(user_id, started_at DESC, id DESC)";

/** Collapse whitespace and lowercase for comparing stored index SQL against
 *  ROUTE_LOGS_INDEX_DEFINITION. Empirically (better-sqlite3 / SQLite here),
 *  sqlite_master.sql is stored close to verbatim — case, spacing, and
 *  quoting are preserved as typed, and the only textual normalization
 *  SQLite itself performs is stripping "IF NOT EXISTS". This normalizer is
 *  extra insurance against incidental formatting drift (e.g. someone
 *  reflowing the literal above across lines, or a future SQLite version
 *  normalizing more aggressively) — it does not change what the index
 *  covers, only how the definition text is compared. */
function normalizeIndexSql(sql: string): string {
  return sql.replace(/\s+/g, " ").trim().toLowerCase();
}

/**
 * Full route_logs schema: CREATE TABLE, every lazy ALTER (issue #296 perf
 * columns, issue #499 user_id + index). Called from migrateSchema(), so it
 * runs once per DB file per process via openWrite(); tests also call it
 * directly.
 *
 * History (issues #505, #589): route_logs is written on every page render
 * (the `after()` hook in `apps/web/src/app/(dashboard)/layout.tsx`), and
 * openWrite() used to re-run the whole ~20-table bootstrap on every call, so
 * logs.ts kept its own connection and its own `routeLogsSchemaReady` latch to
 * avoid that tax. openWrite() now migrates once and shares one handle, so
 * logs.ts simply calls openWrite() and that separate path is gone.
 *
 * Precondition: `users` must already exist (addUserIdColumnAndClaimLegacyRows
 * below does `SELECT id FROM users`). migrateSchema() satisfies this by
 * construction (users is created and seeded earlier in the same function).
 *
 * Cost note (post-review correction): the index step at the bottom of this
 * function is gated on the CURRENT stored index definition (sqlite_master),
 * not run unconditionally. An earlier revision of this diff dropped and
 * recreated idx_route_logs_user on every single call — cheap on an empty
 * table but a full table-scan rebuild on a populated one, so it got more
 * expensive, without bound, as route_logs grew (measured on a 20k-row table:
 * ~16.9ms/call unconditional vs ~0.9ms/call gated). With the gate, the
 * DROP+CREATE only fires the one time the stored definition actually differs
 * from ROUTE_LOGS_INDEX_DEFINITION — migrating a legacy 2-column index, or
 * bootstrapping a fresh DB — and every call after that is a single indexed
 * sqlite_master lookup plus a string compare. That gate still matters for
 * direct callers and for the once-per-process run against a large table.
 */
export function migrateRouteLogsSchema(db: DB): void {
  db.exec(`
    CREATE TABLE IF NOT EXISTS route_logs (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      started_at TEXT NOT NULL,
      route TEXT NOT NULL,
      duration_ms INTEGER NOT NULL,
      status INTEGER NOT NULL,
      details TEXT,
      response_bytes INTEGER,
      render_ms INTEGER
    );
    CREATE INDEX IF NOT EXISTS route_logs_started_at_idx ON route_logs(started_at DESC);
  `);
  const routeCols = db.prepare("PRAGMA table_info(route_logs)").all() as { name: string }[];
  if (!routeCols.some((c) => c.name === "details")) {
    db.exec("ALTER TABLE route_logs ADD COLUMN details TEXT");
  }
  // Issue #296 — page-render perf signal. response_bytes always NULL
  // (Next.js 16 `after()` has no handle on the streamed response body).
  if (!routeCols.some((c) => c.name === "response_bytes")) {
    db.exec("ALTER TABLE route_logs ADD COLUMN response_bytes INTEGER");
  }
  if (!routeCols.some((c) => c.name === "render_ms")) {
    db.exec("ALTER TABLE route_logs ADD COLUMN render_ms INTEGER");
  }
  // Issue #499 — tenant-scope route_logs. Same shape as the #494 migration
  // for chat_logs/sync_logs above: nullable INTEGER FK (a non-NULL DEFAULT
  // combined with REFERENCES is illegal under foreign_keys=ON — see the
  // workouts ALTER further down for the tripwire), legacy rows claimed for
  // the sole account when the DB has exactly one user.
  if (!routeCols.some((c) => c.name === "user_id")) {
    addUserIdColumnAndClaimLegacyRows(db, "route_logs");
  }
  // idx_route_logs_user is (re)created AFTER the lazy ALTER above, not in the
  // bootstrap CREATE TABLE block — same reasoning as idx_chat_logs_user /
  // idx_sync_logs_user: on a pre-#499 DB the CREATE TABLE is a no-op, so
  // indexing user_id here would reference a column that doesn't exist yet.
  //
  // Issue #505 part 2 — the real query (logs.ts getRouteLogs) orders by
  // `started_at DESC, id DESC`, not `id DESC` alone (unlike chat_logs /
  // sync_logs, whose real queries DO order by `id DESC` alone and whose
  // existing (user_id, id DESC) indexes already serve that with no temp
  // b-tree — verified with EXPLAIN QUERY PLAN against a populated DB, so
  // those two are intentionally left untouched here). The old two-column
  // index forced `USE TEMP B-TREE FOR ORDER BY` on every /logs load. Safe to
  // drop: nothing else in the codebase queries route_logs by
  // `(user_id, id DESC)` alone (grepped) or references the index by name
  // outside this migration and its test.
  //
  // Gated on the index's CURRENT stored definition, not run unconditionally.
  // DROP+CREATE INDEX rebuilds the whole b-tree with a full table scan, and
  // this function runs on every migration pass — unconditionally
  // dropping/recreating here would mean every write after the first pays a
  // full route_logs table scan just to rebuild an index that hasn't
  // changed. route_logs grows on every page view, so that cost is
  // unbounded and grows with the table. See ROUTE_LOGS_INDEX_DEFINITION
  // above for why the comparison literal omits "IF NOT EXISTS".
  const existingIndex = db
    .prepare("SELECT sql FROM sqlite_master WHERE type = 'index' AND name = ?")
    .get(ROUTE_LOGS_INDEX_NAME) as { sql: string } | undefined;
  const indexUpToDate =
    existingIndex !== undefined &&
    normalizeIndexSql(existingIndex.sql) === normalizeIndexSql(ROUTE_LOGS_INDEX_DEFINITION);
  if (!indexUpToDate) {
    db.exec(`DROP INDEX IF EXISTS ${ROUTE_LOGS_INDEX_NAME}`);
    db.exec(`CREATE INDEX IF NOT EXISTS ${ROUTE_LOGS_INDEX_NAME} ON route_logs(user_id, started_at DESC, id DESC)`);
  }
}

// ---------------------------------------------------------------------------
// Phase D — domain-table user_id migration
// ---------------------------------------------------------------------------

type RebuildPlan = {
  table: "recovery" | "cycles" | "sleep" | "daily_summary";
  /** Full CREATE TABLE statement for the new shape, named <table>_new.
   *  PRIMARY KEY is composite (user_id, date). */
  createNewSql: string;
  /** Column list to copy from the old table — must omit user_id, which is
   *  injected as the literal `1` in the SELECT. Old PK was `date`, so the
   *  row count is preserved 1:1. */
  copyColumns: string;
};

const REBUILD_PLANS: RebuildPlan[] = [
  {
    table: "recovery",
    createNewSql: `
      CREATE TABLE recovery_new (
        user_id INTEGER NOT NULL REFERENCES users(id) DEFAULT 1,
        date TEXT NOT NULL,
        recovery_score REAL,
        hrv REAL,
        rhr REAL,
        spo2 REAL,
        skin_temp REAL,
        raw JSON,
        PRIMARY KEY (user_id, date)
      )
    `,
    copyColumns: "date, recovery_score, hrv, rhr, spo2, skin_temp, raw",
  },
  {
    table: "cycles",
    createNewSql: `
      CREATE TABLE cycles_new (
        user_id INTEGER NOT NULL REFERENCES users(id) DEFAULT 1,
        date TEXT NOT NULL,
        strain REAL,
        kilojoule REAL,
        avg_hr INTEGER,
        max_hr INTEGER,
        raw JSON,
        PRIMARY KEY (user_id, date)
      )
    `,
    copyColumns: "date, strain, kilojoule, avg_hr, max_hr, raw",
  },
  {
    table: "sleep",
    createNewSql: `
      CREATE TABLE sleep_new (
        user_id INTEGER NOT NULL REFERENCES users(id) DEFAULT 1,
        date TEXT NOT NULL,
        in_bed_ms INTEGER,
        light_ms INTEGER,
        deep_ms INTEGER,
        rem_ms INTEGER,
        awake_ms INTEGER,
        sleep_need_ms INTEGER,
        performance REAL,
        efficiency REAL,
        consistency REAL,
        respiratory_rate REAL,
        disturbances INTEGER,
        cycles INTEGER,
        nap BOOLEAN,
        need_from_baseline_ms INTEGER,
        need_from_debt_ms INTEGER,
        need_from_strain_ms INTEGER,
        need_from_nap_ms INTEGER,
        start_local TEXT,
        end_local TEXT,
        raw JSON,
        PRIMARY KEY (user_id, date)
      )
    `,
    copyColumns:
      "date, in_bed_ms, light_ms, deep_ms, rem_ms, awake_ms, sleep_need_ms, " +
      "performance, efficiency, consistency, respiratory_rate, disturbances, " +
      "cycles, nap, need_from_baseline_ms, need_from_debt_ms, " +
      "need_from_strain_ms, need_from_nap_ms, start_local, end_local, raw",
  },
  {
    table: "daily_summary",
    createNewSql: `
      CREATE TABLE daily_summary_new (
        user_id INTEGER NOT NULL REFERENCES users(id) DEFAULT 1,
        date TEXT NOT NULL,
        recovery_score INTEGER,
        hrv_ms REAL,
        resting_hr INTEGER,
        sleep_hours REAL,
        sleep_efficiency REAL,
        sleep_performance INTEGER,
        day_strain REAL,
        max_hr INTEGER,
        avg_hr INTEGER,
        kilojoules REAL,
        workouts_count INTEGER,
        computed_at TEXT NOT NULL DEFAULT (datetime('now')),
        PRIMARY KEY (user_id, date)
      )
    `,
    copyColumns:
      "date, recovery_score, hrv_ms, resting_hr, sleep_hours, " +
      "sleep_efficiency, sleep_performance, day_strain, max_hr, avg_hr, " +
      "kilojoules, workouts_count, computed_at",
  },
];

function rebuildDomainTablesForUserId(db: DB): void {
  // PK-rebuilds for recovery / cycles / sleep / daily_summary. Each runs
  // inside its own transaction with FK enforcement temporarily off (so the
  // DROP+RENAME isn't rejected by transient self-references). After the
  // rebuild we re-enable FK and re-create the per-user composite index.
  for (const plan of REBUILD_PLANS) {
    if (hasColumn(db, plan.table, "user_id")) {
      // Already migrated — just ensure the composite index exists.
      db.exec(
        `CREATE INDEX IF NOT EXISTS idx_${plan.table}_user_date ON ${plan.table}(user_id, date DESC)`
      );
      continue;
    }
    // Capture every user-defined index on the old table so we can replay it
    // after the rename. Skips auto-indexes and the composite (which we always
    // (re)create explicitly below). Belt-and-suspenders against future
    // contributors adding a custom index in the schema bootstrap without
    // remembering this rebuild path.
    const preserved = db
      .prepare(
        "SELECT sql FROM sqlite_master WHERE type='index' AND tbl_name = ? " +
          "AND name NOT LIKE 'sqlite_autoindex_%' AND name <> ?"
      )
      .all(plan.table, `idx_${plan.table}_user_date`) as {
      sql: string | null;
    }[];
    const preservedSql = preserved
      .map((r) => r.sql)
      .filter((s): s is string => !!s);

    db.pragma("foreign_keys = OFF");
    try {
      const tx = db.transaction(() => {
        db.exec(plan.createNewSql);
        db.exec(
          `INSERT INTO ${plan.table}_new (user_id, ${plan.copyColumns}) ` +
            `SELECT 1, ${plan.copyColumns} FROM ${plan.table}`
        );
        db.exec(`DROP TABLE ${plan.table}`);
        db.exec(`ALTER TABLE ${plan.table}_new RENAME TO ${plan.table}`);
        db.exec(
          `CREATE INDEX IF NOT EXISTS idx_${plan.table}_user_date ON ${plan.table}(user_id, date DESC)`
        );
        for (const indexSql of preservedSql) {
          db.exec(indexSql);
        }
      });
      tx();
    } finally {
      db.pragma("foreign_keys = ON");
    }
  }

  // workouts: PK is `id`, so a simple ALTER ADD COLUMN suffices. SQLite
  // refuses an ADD COLUMN with REFERENCES + non-NULL DEFAULT while
  // `foreign_keys = ON` (https://sqlite.org/lang_altertable.html). Disable
  // FK enforcement around the ALTER, matching the PK-rebuild loop above.
  // Without this guard, the ALTER throws SQLITE_ERROR on any prod DB where
  // FK is enabled (which is every Whoop dashboard DB).
  if (!hasColumn(db, "workouts", "user_id")) {
    db.pragma("foreign_keys = OFF");
    try {
      db.exec(
        "ALTER TABLE workouts ADD COLUMN user_id INTEGER NOT NULL DEFAULT 1 REFERENCES users(id)"
      );
    } finally {
      db.pragma("foreign_keys = ON");
    }
  }
  db.exec(
    "CREATE INDEX IF NOT EXISTS idx_workouts_user_date ON workouts(user_id, date DESC)"
  );

  // Belt-and-suspenders backfill: DEFAULT 1 already covers new rows, but a
  // table that was created without DEFAULT (e.g. via a non-openWrite path)
  // could still hold NULLs. Cheap to enforce.
  for (const table of ["recovery", "cycles", "sleep", "daily_summary", "workouts"]) {
    db.exec(`UPDATE ${table} SET user_id = 1 WHERE user_id IS NULL`);
  }

  // Fail-fast assertion. If any of the five tables somehow finished the
  // migration without a `user_id` column, refuse to proceed — silently
  // syncing into an un-scoped table would mix tenants' data.
  for (const table of ["recovery", "cycles", "sleep", "daily_summary", "workouts"]) {
    if (!hasColumn(db, table, "user_id")) {
      throw new Error(
        `[connection] migration failed: ${table} is missing user_id column`
      );
    }
  }
}

// Second sleep-table rebuild — switch PK from (user_id, date) to
// (user_id, sleep_id). Whoop returns multiple sleep records per local date
// (night + nap), so a (user_id, date)-keyed table forced the second write to
// clobber the first. New PK uses the Whoop sleep UUID directly so naps and
// night sleep coexist.
function rebuildSleepForSleepId(db: DB): void {
  if (!hasColumn(db, "sleep", "user_id")) return;
  if (hasColumn(db, "sleep", "sleep_id")) return;

  db.pragma("foreign_keys = OFF");
  try {
    const tx = db.transaction(() => {
      db.exec(`
        CREATE TABLE sleep_new (
          user_id INTEGER NOT NULL REFERENCES users(id) DEFAULT 1,
          sleep_id TEXT NOT NULL,
          date TEXT NOT NULL,
          in_bed_ms INTEGER,
          light_ms INTEGER,
          deep_ms INTEGER,
          rem_ms INTEGER,
          awake_ms INTEGER,
          sleep_need_ms INTEGER,
          performance REAL,
          efficiency REAL,
          consistency REAL,
          respiratory_rate REAL,
          disturbances INTEGER,
          cycles INTEGER,
          nap BOOLEAN,
          need_from_baseline_ms INTEGER,
          need_from_debt_ms INTEGER,
          need_from_strain_ms INTEGER,
          need_from_nap_ms INTEGER,
          start_local TEXT,
          end_local TEXT,
          raw JSON,
          PRIMARY KEY (user_id, sleep_id)
        )
      `);
      // Backfill sleep_id from raw.id; for any row where raw is null (legacy
      // bootstrap edge-cases) we fall back to a synthetic key so the copy
      // doesn't fail the NOT NULL constraint.
      //
      // OR IGNORE: a small handful of legacy rows duplicated the same Whoop
      // sleep id across two dates (a sync run during a tz transition
      // double-wrote the same record). Both rows describe the same record,
      // so keeping the first encountered and dropping the dup is correct.
      // ORDER BY date DESC keeps the most recently-dated row.
      db.exec(`
        INSERT OR IGNORE INTO sleep_new
          (user_id, sleep_id, date, in_bed_ms, light_ms, deep_ms, rem_ms, awake_ms,
           sleep_need_ms, performance, efficiency, consistency, respiratory_rate,
           disturbances, cycles, nap,
           need_from_baseline_ms, need_from_debt_ms, need_from_strain_ms, need_from_nap_ms,
           start_local, end_local, raw)
        SELECT
          user_id,
          COALESCE(json_extract(raw, '$.id'), user_id || ':' || date || ':' || COALESCE(nap, 0)),
          date, in_bed_ms, light_ms, deep_ms, rem_ms, awake_ms,
          sleep_need_ms, performance, efficiency, consistency, respiratory_rate,
          disturbances, cycles, nap,
          need_from_baseline_ms, need_from_debt_ms, need_from_strain_ms, need_from_nap_ms,
          start_local, end_local, raw
        FROM sleep
        ORDER BY date DESC
      `);
      db.exec("DROP TABLE sleep");
      db.exec("ALTER TABLE sleep_new RENAME TO sleep");
      db.exec("CREATE INDEX IF NOT EXISTS idx_sleep_user_date ON sleep(user_id, date DESC)");
    });
    tx();
  } finally {
    db.pragma("foreign_keys = ON");
  }
}
