#!/usr/bin/env node
// LAB ONLY. Builds a sanitized, single-user copy of a whoop-dashboard SQLite
// database for the Coach Lab server. See scripts/lab/README.md.
//
//   node scripts/lab/make-lab-db.mjs --source <db> --out <lab db> --keep-user <id> [--force]
//
// The source is opened read-only and copied with SQLite's online backup API
// (consistent with WAL). All scrubbing happens on the COPY, which is written
// to `<out>.partial` and only renamed to <out> after every step succeeded, so
// a failed run never leaves an unscrubbed file at <out>. Values are never
// printed — only table names and row counts.
import { createRequire } from "node:module";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const here = path.dirname(fileURLToPath(import.meta.url));
const repoRoot = path.resolve(here, "..", "..");
const require = createRequire(path.join(repoRoot, "apps", "web", "package.json"));
const Database = require("better-sqlite3");

// ---------------------------------------------------------------------------
// What gets wiped (keep in sync with scripts/lab/README.md).
// ---------------------------------------------------------------------------

/** Tables emptied completely (credentials, or global/ownerless data). */
export const WIPE_TABLES = [
  "sessions", // legacy opaque bearer tokens
  "device_tokens", // APNs push tokens
  "integrations", // Whoop + Garmin OAuth tokens / credentials (encrypted, VAULT_KEY)
  "webhook_events", // raw Whoop webhook payloads for every user; no user_id column
  "credential_health", // provider-credential probe status; meaningless without credentials
  "ai_generation_state", // failure backoff keyed by a hash of the API key (key_hash)
  "environment_daily", // ownerless weather cache keyed by location_key; refetched on demand
  "server_logs", // free-text diagnostics; may echo URLs, headers, error bodies
  "client_logs",
  "route_logs",
  "perf_metrics",
  "tokens", // legacy pre-multi-user Whoop OAuth tokens (access/refresh); present on production, not created by current migrations
];

/** Columns set to NULL on the kept user's row(s): table -> columns. */
export const NULL_COLUMNS = {
  user_settings: [
    "anthropic_key",
    "anthropic_key_version",
    "cursor_key",
    "cursor_key_version",
  ],
};

/**
 * Tables with no user_id column whose rows belong to a user through a parent.
 * [child, SQL predicate selecting the rows to KEEP].
 */
export const CHILD_TABLES = [
  ["chat_messages", "thread_id IN (SELECT id FROM chat_threads)"],
  [
    "chat_message_attachments",
    "message_id IN (SELECT id FROM chat_messages)",
  ],
];

/**
 * Column names that look credential-bearing but are deliberately kept, with the
 * reason. Anything else matching SUSPICIOUS that is not covered by a wiped
 * table or nulled column makes the script abort instead of guessing.
 */
export const BENIGN_SUSPICIOUS = {
  "app_settings.key": "key of the key/value settings table, not a secret",
  "chat_threads.context_tokens": "LLM context size counter",
  "user_settings.monthly_token_cap": "LLM usage cap number",
  "garmin_activities.type_key": "activity type name",
  "chat_attachments.key_version": "integer id of the vault key",
  "chat_attachments.ciphertext":
    "chat images encrypted with the PRODUCTION VAULT_KEY; undecryptable on the lab (fresh key), view_chat_image is not exposed",
  "users.apple_sub":
    "kept on purpose: Apple's `sub` is stable per team, so the lab app's Sign in with Apple maps to the same user",
};

export const SUSPICIOUS =
  /token|secret|passw|cookie|credential|cipher|api_?key|(^|_)key($|_)|(^|_)auth|apple_sub|(^|_)sub$/i;

// ---------------------------------------------------------------------------

function usage(msg) {
  if (msg) console.error(`make-lab-db: ${msg}`);
  console.error(
    "usage: make-lab-db.mjs --source <sqlite file> --out <path with 'lab' in the filename> --keep-user <id> [--force]",
  );
  process.exit(2);
}

function parseArgs(argv) {
  const o = { force: false };
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (a === "--force") o.force = true;
    else if (a === "--source") o.source = argv[++i];
    else if (a === "--out") o.out = argv[++i];
    else if (a === "--keep-user") o.keepUser = argv[++i];
    else usage(`unknown argument ${a}`);
  }
  if (!o.source || !o.out || !o.keepUser) usage("--source, --out and --keep-user are required");
  if (!/^[1-9][0-9]*$/.test(o.keepUser)) usage("--keep-user must be a positive integer id");
  o.keepUser = Number(o.keepUser);
  return o;
}

const q = (name) => `"${String(name).replace(/"/g, '""')}"`;

function realpathOrSelf(p) {
  try {
    return fs.realpathSync(p);
  } catch {
    return path.resolve(p);
  }
}

function tableInfo(db) {
  const tables = db
    .prepare("SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%' ORDER BY name")
    .all()
    .map((r) => r.name);
  return new Map(
    tables.map((t) => [t, db.prepare(`PRAGMA table_info(${q(t)})`).all().map((c) => c.name)]),
  );
}

function count(db, table) {
  return db.prepare(`SELECT COUNT(*) AS n FROM ${q(table)}`).get().n;
}

export async function makeLabDb({ source, out, keepUser, force = false }) {
  const srcReal = realpathOrSelf(source);
  const outAbs = path.resolve(out);
  if (!fs.existsSync(source)) throw new Error(`source does not exist: ${source}`);
  if (srcReal === realpathOrSelf(outAbs)) throw new Error("--out must not be the same file as --source");
  if (!/lab/i.test(path.basename(outAbs))) {
    throw new Error("--out filename must contain \"lab\" (guards against clobbering a real database)");
  }
  if (fs.existsSync(outAbs) && !force) throw new Error(`${outAbs} exists; pass --force to overwrite`);
  const partial = `${outAbs}.partial`;
  for (const f of [partial, `${partial}-wal`, `${partial}-shm`]) fs.rmSync(f, { force: true });

  // 1. Consistent copy via the online backup API; source strictly read-only.
  const src = new Database(srcReal, { readonly: true, fileMustExist: true });
  try {
    await src.backup(partial);
  } finally {
    src.close();
  }

  const summary = [];
  let db;
  try {
    db = new Database(partial);
    db.pragma("foreign_keys = OFF");
    const tables = tableInfo(db);

    const owner = tables.has("users")
      ? db.prepare("SELECT id FROM users WHERE id = ?").get(keepUser)
      : null;
    if (!owner) throw new Error(`user ${keepUser} not found in source users table`);

    const wiped = new Set(WIPE_TABLES);
    const run = db.transaction(() => {
      // 2. Fully wiped tables.
      for (const t of WIPE_TABLES) {
        if (!tables.has(t)) continue;
        const n = count(db, t);
        db.prepare(`DELETE FROM ${q(t)}`).run();
        summary.push([t, "emptied (credentials / ownerless)", n]);
      }
      // 3. Other users' rows from every table with a user_id column. Rows with a
      // NULL user_id belong to nobody and are removed too.
      for (const [t, cols] of tables) {
        if (wiped.has(t) || !cols.includes("user_id")) continue;
        const r = db.prepare(`DELETE FROM ${q(t)} WHERE user_id IS NOT ?`).run(keepUser);
        if (r.changes) summary.push([t, "other users' rows", r.changes]);
      }
      // 4. Child tables that reach their user through a parent.
      for (const [t, keep] of CHILD_TABLES) {
        if (!tables.has(t)) continue;
        const r = db.prepare(`DELETE FROM ${q(t)} WHERE NOT (${keep})`).run();
        if (r.changes) summary.push([t, "rows of other users' threads", r.changes]);
      }
      // 5. Per-user markers in app_settings ("...:<uid>"); the delete triggers
      // above may have re-created some, so this runs after all other deletes.
      if (tables.has("app_settings")) {
        const rows = db.prepare("SELECT key FROM app_settings WHERE key GLOB '*:[0-9]*'").all();
        let removed = 0;
        for (const { key } of rows) {
          const m = /:(\d+)$/.exec(key);
          if (m && Number(m[1]) !== keepUser) {
            db.prepare("DELETE FROM app_settings WHERE key = ?").run(key);
            removed++;
          }
        }
        if (removed) summary.push(["app_settings", "other users' per-user markers", removed]);
      }
      // 6. Credential columns on the kept user's rows.
      for (const [t, cols] of Object.entries(NULL_COLUMNS)) {
        if (!tables.has(t)) continue;
        const present = cols.filter((c) => tables.get(t).includes(c));
        if (!present.length) continue;
        const set = present.map((c) => `${q(c)} = NULL`).join(", ");
        const r = db.prepare(`UPDATE ${q(t)} SET ${set}`).run();
        summary.push([t, `columns nulled: ${present.join(", ")}`, r.changes]);
      }
      // 7. Other users.
      const u = db.prepare("DELETE FROM users WHERE id != ?").run(keepUser);
      summary.push(["users", "other users", u.changes]);
    });
    run();

    // 8. Fail closed on credential-looking columns this script does not know.
    const unknown = [];
    for (const [t, cols] of tables) {
      if (wiped.has(t)) continue;
      for (const c of cols) {
        if (!SUSPICIOUS.test(c)) continue;
        const id = `${t}.${c}`;
        if (NULL_COLUMNS[t]?.includes(c) || id in BENIGN_SUSPICIOUS) continue;
        unknown.push(id);
      }
    }
    if (unknown.length) {
      throw new Error(
        `columns that look credential-bearing and are not handled: ${unknown.join(", ")}. ` +
          "Add them to WIPE_TABLES / NULL_COLUMNS (or BENIGN_SUSPICIOUS with a reason) in make-lab-db.mjs.",
      );
    }
    // Belt and braces: nothing of other users or credentials may remain.
    for (const t of ["sessions", "device_tokens", "integrations"]) {
      if (tables.has(t) && count(db, t) !== 0) throw new Error(`${t} not empty after scrub`);
    }
    for (const [t, cols] of tables) {
      if (!cols.includes("user_id") || wiped.has(t)) continue;
      const stray = db.prepare(`SELECT COUNT(*) AS n FROM ${q(t)} WHERE user_id IS NOT ?`).get(keepUser).n;
      if (stray) throw new Error(`${t} still has rows of other users`);
    }
    if (db.prepare("SELECT COUNT(*) AS n FROM users").get().n !== 1) throw new Error("users table is not exactly the kept user");

    db.pragma("foreign_keys = ON");
    db.exec("VACUUM");
    db.pragma("wal_checkpoint(TRUNCATE)");
    db.pragma("journal_mode = DELETE");
    db.close();
    db = null;
  } catch (err) {
    try {
      db?.close();
    } catch {}
    for (const f of [partial, `${partial}-wal`, `${partial}-shm`]) fs.rmSync(f, { force: true });
    throw err;
  }

  for (const f of [`${outAbs}-wal`, `${outAbs}-shm`]) fs.rmSync(f, { force: true });
  fs.renameSync(partial, outAbs);
  fs.chmodSync(outAbs, 0o600);
  return summary;
}

if (process.argv[1] && realpathOrSelf(process.argv[1]) === realpathOrSelf(fileURLToPath(import.meta.url))) {
  const o = parseArgs(process.argv.slice(2));
  try {
    const summary = await makeLabDb(o);
    console.log(`lab db written: ${path.resolve(o.out)} (user ${o.keepUser} kept, mode 0600)`);
    console.log("table".padEnd(28) + "action".padEnd(52) + "rows");
    for (const [t, what, n] of summary) console.log(t.padEnd(28) + `${what}  `.padEnd(52) + n);
  } catch (err) {
    console.error(`make-lab-db: ${err.message}`);
    process.exit(1);
  }
}
