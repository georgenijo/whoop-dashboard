"""Offline checks for scripts/coach account tracking (users, --user filters)."""

import contextlib
import importlib.machinery
import importlib.util
import io
import json
from pathlib import Path
import sqlite3
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
LOADER = importlib.machinery.SourceFileLoader("coach_cli", str(ROOT / "scripts/coach"))
SPEC = importlib.util.spec_from_loader("coach_cli", LOADER)
coach = importlib.util.module_from_spec(SPEC)
LOADER.exec_module(coach)

# The subset of the app schema the CLI reads, as the app creates it today.
CURRENT_SCHEMA = """
CREATE TABLE users (id INTEGER PRIMARY KEY, apple_sub TEXT, email TEXT, name TEXT,
  timezone TEXT, created_at TEXT NOT NULL DEFAULT (datetime('now')));
CREATE TABLE user_settings (user_id INTEGER PRIMARY KEY, anthropic_key TEXT,
  anthropic_key_version INTEGER, cursor_key TEXT, model_pref TEXT, primary_device TEXT,
  chatgpt_connection TEXT, chatgpt_connection_version INTEGER, chatgpt_pending TEXT,
  updated_at TEXT NOT NULL DEFAULT '');
CREATE TABLE integrations (user_id INTEGER, provider TEXT, needs_reauth INTEGER NOT NULL DEFAULT 0);
CREATE TABLE device_tokens (user_id INTEGER, token TEXT);
CREATE TABLE sync_logs (id INTEGER PRIMARY KEY, started_at TEXT, duration_ms INTEGER,
  status TEXT, recovery_count INTEGER, sleep_count INTEGER, workouts_count INTEGER,
  error_message TEXT, source TEXT, details TEXT, partial INTEGER NOT NULL DEFAULT 0, user_id INTEGER);
CREATE TABLE recovery (user_id INTEGER, date TEXT);
CREATE TABLE sleep (user_id INTEGER, sleep_id TEXT, date TEXT, nap INTEGER);
CREATE TABLE workouts (id TEXT, user_id INTEGER, date TEXT);
CREATE TABLE chat_threads (id INTEGER PRIMARY KEY, user_id INTEGER, title TEXT);
CREATE TABLE chat_logs (id INTEGER PRIMARY KEY, started_at TEXT, prompt_preview TEXT,
  duration_ms INTEGER, status TEXT, response_length INTEGER, error_message TEXT,
  days_context INTEGER, type TEXT, source TEXT, details TEXT, thread_id INTEGER, user_id INTEGER);
"""


def details(provider: str, model: str, tokens_in: int, tokens_out: int, cached: int = 0) -> str:
    return json.dumps({
        "provider": provider,
        "model": model,
        "usage": {
            "input_tokens_total": tokens_in,
            "output_tokens_total": tokens_out,
            "cache_creation_input_tokens_total": 0,
            "cache_read_input_tokens_total": cached,
        },
    })


def seed(db: sqlite3.Connection) -> None:
    db.executescript("""
    INSERT INTO users (id, apple_sub, email, created_at) VALUES
      (1, 'admin-sub', 'owner@example.com', '2026-04-29 02:22:25'),
      (2, 'cousin-sub', 'cousin@example.com', '2026-12-09 10:00:00');
    INSERT INTO user_settings (user_id, anthropic_key, model_pref, chatgpt_connection) VALUES
      (1, NULL, 'anthropic:claude-sonnet-5-5', NULL),
      (2, NULL, 'chatgpt:gpt-6.2', 'sealed-grant');
    INSERT INTO integrations (user_id, provider, needs_reauth) VALUES (1, 'whoop', 0), (2, 'whoop', 1);
    INSERT INTO device_tokens VALUES (2, 'tok');
    INSERT INTO recovery VALUES (1, '2026-12-08'), (1, '2026-12-09'), (2, '2026-12-09');
    INSERT INTO sleep VALUES (1, 'a', '2026-12-09', 0), (1, 'b', '2026-12-09', 1), (2, 'c', '2026-12-09', 0);
    INSERT INTO workouts VALUES ('w1', 1, '2026-12-09');
    INSERT INTO chat_threads (id, user_id) VALUES (10, 1), (20, 2), (21, 2);
    """)
    rows = [
        (1, "2026-12-09T08:00:00.000Z", "ok", 1, 10, details("anthropic", "claude-sonnet-5-5", 100, 200, cached=9000)),
        (2, "2026-12-09T09:00:00.000Z", "ok", 2, 20, details("chatgpt", "gpt-6.2", 3000, 400)),
        (3, "2026-12-09T09:05:00.000Z", "error", 2, 21, details("chatgpt", "gpt-6.2", 0, 0)),
        # Outside a 30-day window.
        (4, "2026-01-01T00:00:00.000Z", "ok", 2, 20, details("anthropic", "x", 9999, 9999)),
    ]
    db.executemany(
        "INSERT INTO chat_logs (id, started_at, prompt_preview, duration_ms, status, response_length, "
        "type, source, details, thread_id, user_id) VALUES (?, ?, 'p', 5, ?, 1, 'api', 'ios', ?, ?, ?)",
        [(i, at, status, details_json, thread, user) for i, at, status, user, thread, details_json in rows],
    )
    db.executemany(
        "INSERT INTO sync_logs (id, started_at, duration_ms, status, source, user_id) VALUES (?, ?, 10, ?, ?, ?)",
        [
            (1, "2026-12-09T07:00:00.000Z", "ok", "cron", 1),
            (2, "2026-12-09T07:30:00.000Z", "ok", "webhook", 2),
            (3, "2026-12-09T08:00:00.000Z", "error", "cron", 2),
        ],
    )
    db.commit()


class CoachCliTests(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.db_path = Path(self.dir.name) / "whoop_data.db"
        db = sqlite3.connect(self.db_path)
        db.executescript(CURRENT_SCHEMA)
        seed(db)
        db.close()
        patcher = patch.object(coach, "LOCAL_DB_PATH", self.db_path)
        patcher.start()
        self.addCleanup(patcher.stop)
        self.addCleanup(self.dir.cleanup)
        # A fixed "now" keeps the 30-day window stable.
        now = coach.datetime(2026, 12, 10, tzinfo=coach.timezone.utc)
        clock = patch.object(coach, "datetime", wraps=coach.datetime)
        mocked = clock.start()
        mocked.now.return_value = now
        self.addCleanup(clock.stop)

    def run_cli(self, *argv: str) -> str:
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            self.assertEqual(coach.main(["--local", *argv]), 0)
        return out.getvalue()

    def users(self, *argv: str) -> dict[int, dict]:
        return {row["id"]: row for row in json.loads(self.run_cli("users", "--json", *argv))}

    def test_users_tracks_each_account_separately(self):
        rows = self.users()
        owner, cousin = rows[1], rows[2]

        self.assertEqual(owner["recovery_rows"], 2)
        self.assertEqual(owner["sleep_rows"], 1, "naps are not nights")
        self.assertEqual(owner["workouts_rows"], 1)
        self.assertEqual(cousin["recovery_rows"], 1)
        self.assertEqual(cousin["workouts_rows"], 0)

        self.assertEqual(owner["threads"], 1)
        self.assertEqual(cousin["threads"], 2)
        self.assertEqual(cousin["turns_window"], 2)
        self.assertEqual(cousin["turn_errors_window"], 1)
        self.assertEqual(cousin["input_tokens_window"], 3000)
        self.assertEqual(cousin["output_tokens_window"], 400)
        self.assertEqual(cousin["providers_window"], "chatgpt")
        self.assertEqual(owner["providers_window"], "anthropic")
        # Cached prompt tokens are input the turn sent, not free.
        self.assertEqual(owner["input_tokens_window"], 9100)
        self.assertEqual(owner["cached_input_tokens_window"], 9000)

        self.assertEqual(cousin["chatgpt_connected"], 1)
        self.assertEqual(owner["chatgpt_connected"], 0)
        self.assertEqual(cousin["whoop_needs_reauth"], 1)
        self.assertEqual(cousin["last_sync_status"], "error")
        self.assertEqual(cousin["last_ok_sync_at"], "2026-12-09T07:30:00.000Z")
        self.assertEqual(cousin["ios_devices"], 1)

    def test_users_never_returns_secret_columns(self):
        for row in self.users().values():
            for value in row.values():
                self.assertNotEqual(value, "sealed-grant")
            self.assertNotIn("chatgpt_connection", row)
            self.assertNotIn("anthropic_key", row)

    def test_users_filter_and_text_output(self):
        self.assertEqual(list(self.users("--user", "2")), [2])
        text = self.run_cli("users", "--user", "2")
        self.assertIn("user #2  cousin@example.com", text)
        self.assertIn("whoop needs re-auth", text)
        self.assertIn("own chatgpt", text)
        self.assertIn("tokens in 3.0k / out 400", text)

    def test_users_reads_an_older_schema(self):
        # Production before the restart that adds the ChatGPT columns, and an
        # older DB without Apple tables or device tokens.
        db = sqlite3.connect(self.db_path)
        db.executescript("""
        ALTER TABLE user_settings DROP COLUMN chatgpt_connection;
        ALTER TABLE user_settings DROP COLUMN primary_device;
        DROP TABLE device_tokens;
        """)
        db.close()
        rows = self.users()
        self.assertIsNone(rows[2]["chatgpt_connected"])
        self.assertIsNone(rows[2]["ios_devices"])
        self.assertIn("user #2", self.run_cli("users"))

    def test_syncs_filter_by_user(self):
        rows = json.loads(self.run_cli("syncs", "--user", "2", "--json"))
        self.assertEqual([row["id"] for row in rows], [3, 2])
        self.assertEqual({row["user_id"] for row in rows}, {2})

    def test_logs_filter_by_user_thread_and_status(self):
        by_user = json.loads(self.run_cli("logs", "--user", "2", "--json"))
        self.assertEqual([row["id"] for row in by_user], [4, 3, 2])
        self.assertEqual(by_user[1]["provider"], "chatgpt")

        errors = json.loads(self.run_cli("logs", "--user", "2", "--status", "error", "--json"))
        self.assertEqual([row["id"] for row in errors], [3])

        thread = json.loads(self.run_cli("logs", "20", "--json"))
        self.assertEqual([row["id"] for row in thread], [2, 4], "a thread reads oldest first")

        newest = json.loads(self.run_cli("logs", "--limit", "2", "--json"))
        self.assertEqual([row["id"] for row in newest], [4, 3])


if __name__ == "__main__":
    unittest.main()
