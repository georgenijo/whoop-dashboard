-- Schema produced by openWrite() on a fresh DB at commit 5b65206 (2026-12-03).
-- Frozen on purpose: schema-convergence.test.ts replays openWrite() on top of it.
-- Never regenerate this file to make that test pass.
CREATE TABLE ai_generation_state (
        user_id INTEGER NOT NULL REFERENCES users(id),
        kind TEXT NOT NULL,
        last_failed_at TEXT NOT NULL,
        error_class TEXT NOT NULL,
        failure_count INTEGER NOT NULL,
        key_hash TEXT,
        PRIMARY KEY (user_id, kind)
      );

CREATE TABLE app_settings (
        key TEXT PRIMARY KEY,
        value TEXT
      );

CREATE TABLE body_measurements (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        user_id INTEGER NOT NULL REFERENCES users(id) DEFAULT 1,
        height_meter REAL,
        weight_kilogram REAL,
        max_heart_rate INTEGER,
        measured_at TEXT NOT NULL,
        raw JSON
      );

CREATE TABLE chat_attachments (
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

CREATE TABLE chat_logs (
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

CREATE TABLE chat_message_attachments (
        message_id INTEGER NOT NULL REFERENCES chat_messages(id) ON DELETE CASCADE,
        attachment_id TEXT NOT NULL REFERENCES chat_attachments(id) ON DELETE CASCADE,
        ordinal INTEGER NOT NULL,
        PRIMARY KEY (message_id, attachment_id),
        UNIQUE (message_id, ordinal)
      );

CREATE TABLE chat_messages (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        thread_id INTEGER REFERENCES chat_threads(id),
        role TEXT NOT NULL,
        content TEXT NOT NULL,
        blocks TEXT,
        work_log TEXT,
        presentation_blocks TEXT,
        created_at TEXT NOT NULL,
        status TEXT DEFAULT 'complete'
      );

CREATE TABLE chat_threads (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        user_id INTEGER NOT NULL REFERENCES users(id),
        title TEXT,
        created_at TEXT NOT NULL DEFAULT (datetime('now')),
        updated_at TEXT NOT NULL DEFAULT (datetime('now'))
      , context_tokens INTEGER, context_approximate INTEGER NOT NULL DEFAULT 0);

CREATE TABLE client_logs (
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

CREATE TABLE credential_health (
        credential TEXT PRIMARY KEY,
        status TEXT NOT NULL,
        last_checked TEXT NOT NULL,
        last_ok TEXT,
        consecutive_invalid INTEGER NOT NULL DEFAULT 0,
        incident_open INTEGER NOT NULL DEFAULT 0,
        detail TEXT
      );

CREATE TABLE "cycles" (
        user_id INTEGER NOT NULL REFERENCES users(id) DEFAULT 1,
        date TEXT NOT NULL,
        strain REAL,
        kilojoule REAL,
        avg_hr INTEGER,
        max_hr INTEGER,
        raw JSON,
        PRIMARY KEY (user_id, date)
      );

CREATE TABLE daily_steps (
        user_id INTEGER NOT NULL REFERENCES users(id),
        date TEXT NOT NULL,
        steps INTEGER NOT NULL,
        source TEXT NOT NULL DEFAULT 'apple_health',
        updated_at TEXT NOT NULL DEFAULT (datetime('now')),
        PRIMARY KEY (user_id, date)
      );

CREATE TABLE "daily_summary" (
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
      );

CREATE TABLE device_tokens (
        user_id INTEGER NOT NULL REFERENCES users(id),
        token TEXT NOT NULL,
        platform TEXT NOT NULL,
        env TEXT NOT NULL,
        app_version TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        PRIMARY KEY (user_id, token)
      );

CREATE TABLE environment_daily (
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

CREATE TABLE failure_incidents (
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

CREATE TABLE garmin_activities (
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

CREATE TABLE "insights" (
            user_id INTEGER REFERENCES users(id),
            date TEXT NOT NULL,
            insight TEXT,
            created_at TEXT, distance_unit TEXT,
            PRIMARY KEY (user_id, date)
          );

CREATE TABLE integrations (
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
        updated_at TEXT NOT NULL, provider_user_id TEXT,
        PRIMARY KEY (user_id, provider)
      );

CREATE TABLE perf_metrics (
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

CREATE TABLE "recovery" (
        user_id INTEGER NOT NULL REFERENCES users(id) DEFAULT 1,
        date TEXT NOT NULL,
        recovery_score REAL,
        hrv REAL,
        rhr REAL,
        spo2 REAL,
        skin_temp REAL,
        raw JSON,
        PRIMARY KEY (user_id, date)
      );

CREATE TABLE route_logs (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      started_at TEXT NOT NULL,
      route TEXT NOT NULL,
      duration_ms INTEGER NOT NULL,
      status INTEGER NOT NULL,
      details TEXT,
      response_bytes INTEGER,
      render_ms INTEGER
    , user_id INTEGER REFERENCES users(id));

CREATE TABLE server_logs (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        created_at TEXT NOT NULL,
        level TEXT NOT NULL,
        module TEXT NOT NULL,
        message TEXT NOT NULL,
        details TEXT,
        user_id INTEGER,
        trace_id TEXT
      );

CREATE TABLE sessions (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        user_id INTEGER NOT NULL REFERENCES users(id),
        token TEXT UNIQUE NOT NULL,
        expires_at TEXT NOT NULL,
        created_at TEXT NOT NULL DEFAULT (datetime('now'))
      );

CREATE TABLE "sleep" (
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
        );

CREATE TABLE sync_logs (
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

CREATE TABLE user_settings (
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
        updated_at TEXT NOT NULL
      );

CREATE TABLE users (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        apple_sub TEXT UNIQUE,
        email TEXT,
        name TEXT,
        timezone TEXT,
        created_at TEXT NOT NULL DEFAULT (datetime('now'))
      );

CREATE TABLE webhook_events (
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

CREATE TABLE whoop_cycle_steps (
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

CREATE TABLE workout_plans (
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

CREATE TABLE workouts (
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
      , user_id INTEGER NOT NULL DEFAULT 1 REFERENCES users(id), source TEXT DEFAULT 'whoop', hr_series JSON, external_id TEXT);

CREATE INDEX idx_body_measurements_user_measured
        ON body_measurements(user_id, measured_at DESC);

CREATE INDEX idx_chat_attachments_user_thread
        ON chat_attachments(user_id, thread_id);

CREATE INDEX idx_chat_logs_started ON chat_logs(started_at DESC);

CREATE INDEX idx_chat_logs_thread ON chat_logs(thread_id, id DESC);

CREATE INDEX idx_chat_logs_user ON chat_logs(user_id, id DESC);

CREATE INDEX idx_chat_messages_id ON chat_messages(id);

CREATE INDEX idx_chat_messages_thread ON chat_messages(thread_id, id);

CREATE INDEX idx_chat_threads_user ON chat_threads(user_id, updated_at DESC);

CREATE INDEX idx_client_logs_created ON client_logs(created_at DESC);

CREATE INDEX idx_client_logs_kind ON client_logs(kind);

CREATE INDEX idx_client_logs_source ON client_logs(source);

CREATE INDEX idx_client_logs_user_created
        ON client_logs(user_id, created_at DESC);

CREATE INDEX idx_cycles_user_date ON cycles(user_id, date DESC);

CREATE INDEX idx_daily_steps_date ON daily_steps(date DESC);

CREATE INDEX idx_daily_summary_date ON daily_summary(date DESC);

CREATE INDEX idx_daily_summary_user_date ON daily_summary(user_id, date DESC);

CREATE UNIQUE INDEX idx_device_tokens_token ON device_tokens(token);

CREATE INDEX idx_garmin_activities_user_start ON garmin_activities(user_id, start_utc);

CREATE INDEX idx_garmin_activities_workout ON garmin_activities(user_id, workout_id);

CREATE INDEX idx_integrations_provider ON integrations(provider);

CREATE INDEX idx_integrations_provider_user ON integrations(provider, provider_user_id);

CREATE INDEX idx_perf_metrics_created ON perf_metrics(created_at DESC);

CREATE INDEX idx_perf_metrics_metric ON perf_metrics(metric);

CREATE INDEX idx_perf_metrics_user_created
        ON perf_metrics(user_id, created_at DESC);

CREATE INDEX idx_recovery_user_date ON recovery(user_id, date DESC);

CREATE INDEX idx_route_logs_user ON route_logs(user_id, started_at DESC, id DESC);

CREATE INDEX idx_server_logs_created ON server_logs(created_at DESC);

CREATE INDEX idx_server_logs_level ON server_logs(level);

CREATE INDEX idx_server_logs_module ON server_logs(module);

CREATE INDEX idx_sessions_token ON sessions(token);

CREATE INDEX idx_sleep_user_date ON sleep(user_id, date DESC);

CREATE INDEX idx_sync_logs_started ON sync_logs(started_at DESC);

CREATE INDEX idx_sync_logs_user ON sync_logs(user_id, id DESC);

CREATE INDEX idx_webhook_events_received_at ON webhook_events(received_at);

CREATE INDEX idx_webhook_events_status ON webhook_events(status);

CREATE INDEX idx_whoop_cycle_steps_user_date
        ON whoop_cycle_steps(user_id, date DESC, cycle_start DESC);

CREATE INDEX idx_workout_plans_user ON workout_plans(user_id, updated_at DESC);

CREATE INDEX idx_workouts_external ON workouts(user_id, external_id);

CREATE INDEX idx_workouts_user_date ON workouts(user_id, date DESC);

CREATE INDEX route_logs_started_at_idx ON route_logs(started_at DESC);

CREATE TRIGGER trg_pr_stats_version_recovery_delete
          AFTER DELETE ON recovery
          BEGIN
            INSERT INTO app_settings (key, value) VALUES ('pr_stats_version:' || OLD.user_id, '1')
            ON CONFLICT(key) DO UPDATE SET value = CAST(COALESCE(value, '0') AS INTEGER) + 1;
          END;

CREATE TRIGGER trg_pr_stats_version_recovery_insert
          AFTER INSERT ON recovery
          BEGIN
            INSERT INTO app_settings (key, value) VALUES ('pr_stats_version:' || NEW.user_id, '1')
            ON CONFLICT(key) DO UPDATE SET value = CAST(COALESCE(value, '0') AS INTEGER) + 1;
          END;

CREATE TRIGGER trg_pr_stats_version_recovery_update
          AFTER UPDATE ON recovery
          BEGIN
            INSERT INTO app_settings (key, value) VALUES ('pr_stats_version:' || NEW.user_id, '1')
            ON CONFLICT(key) DO UPDATE SET value = CAST(COALESCE(value, '0') AS INTEGER) + 1;
          END;

CREATE TRIGGER trg_pr_stats_version_recovery_update_old
        AFTER UPDATE OF user_id ON recovery WHEN OLD.user_id IS NOT NEW.user_id
        BEGIN
          INSERT INTO app_settings (key, value) VALUES ('pr_stats_version:' || OLD.user_id, '1')
            ON CONFLICT(key) DO UPDATE SET value = CAST(COALESCE(value, '0') AS INTEGER) + 1;
        END;

CREATE TRIGGER trg_pr_stats_version_sleep_delete
          AFTER DELETE ON sleep
          BEGIN
            INSERT INTO app_settings (key, value) VALUES ('pr_stats_version:' || OLD.user_id, '1')
            ON CONFLICT(key) DO UPDATE SET value = CAST(COALESCE(value, '0') AS INTEGER) + 1;
          END;

CREATE TRIGGER trg_pr_stats_version_sleep_insert
          AFTER INSERT ON sleep
          BEGIN
            INSERT INTO app_settings (key, value) VALUES ('pr_stats_version:' || NEW.user_id, '1')
            ON CONFLICT(key) DO UPDATE SET value = CAST(COALESCE(value, '0') AS INTEGER) + 1;
          END;

CREATE TRIGGER trg_pr_stats_version_sleep_update
          AFTER UPDATE ON sleep
          BEGIN
            INSERT INTO app_settings (key, value) VALUES ('pr_stats_version:' || NEW.user_id, '1')
            ON CONFLICT(key) DO UPDATE SET value = CAST(COALESCE(value, '0') AS INTEGER) + 1;
          END;

CREATE TRIGGER trg_pr_stats_version_sleep_update_old
        AFTER UPDATE OF user_id ON sleep WHEN OLD.user_id IS NOT NEW.user_id
        BEGIN
          INSERT INTO app_settings (key, value) VALUES ('pr_stats_version:' || OLD.user_id, '1')
            ON CONFLICT(key) DO UPDATE SET value = CAST(COALESCE(value, '0') AS INTEGER) + 1;
        END;

CREATE UNIQUE INDEX users_email_unique ON users(LOWER(email)) WHERE email IS NOT NULL;
