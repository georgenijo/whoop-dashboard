"use client";

import { useCallback, useEffect, useState } from "react";
import { Watch } from "lucide-react";
import styles from "./settings.module.css";

// Garmin Personal API connector card for /settings, rendered by ./layout.tsx
// only when GARMIN=1. Whoop stays the source for sleep/recovery/strain; Garmin
// supplies sport, distance and run metrics for activities recorded on a Garmin
// watch worn alongside the strap. The pasted key is sent once to the server
// and is never kept in state after submit or shown again.

type Status = "connected" | "needs_reconnect" | "disconnected";
type Connector = {
  status: Status;
  last_sync_at: string | null;
  last_sync_error: string | null;
};
type SyncSummary = {
  success: boolean;
  fetched: number;
  linked: number;
  created: number;
  error: string | null;
};

const COPY: Record<Status, { label: string; tone: "statusGood" | "statusWarning" | "statusMuted" }> = {
  connected: { label: "Connected", tone: "statusGood" },
  needs_reconnect: { label: "Needs reconnect", tone: "statusWarning" },
  disconnected: { label: "Disconnected", tone: "statusMuted" },
};

const KEY_ERRORS: Record<string, string> = {
  invalid_key: "That doesn't look like a Garmin personal API key.",
  key_rejected: "Garmin rejected that key. Check it and try again.",
  garmin_unreachable: "Couldn't reach Garmin. Try again in a moment.",
};

function relative(iso: string | null): string | null {
  if (!iso) return null;
  const t = Date.parse(iso);
  if (Number.isNaN(t)) return null;
  const mins = Math.max(0, Math.round((Date.now() - t) / 60_000));
  if (mins < 1) return "just now";
  if (mins < 60) return `${mins}m ago`;
  const hours = Math.round(mins / 60);
  if (hours < 48) return `${hours}h ago`;
  return `${Math.round(hours / 24)}d ago`;
}

export default function GarminConnectorCard() {
  const [conn, setConn] = useState<Connector | null>(null);
  const [loadError, setLoadError] = useState(false);
  const [working, setWorking] = useState(false);
  const [apiKey, setApiKey] = useState("");
  const [message, setMessage] = useState<string | null>(null);

  const refresh = useCallback(() => {
    fetch("/api/connectors/garmin", { cache: "no-store" })
      .then((r) => (r.ok ? (r.json() as Promise<Connector>) : null))
      .then((data) => {
        setConn(data);
        setLoadError(!data);
      })
      .catch(() => {
        setConn(null);
        setLoadError(true);
      });
  }, []);

  useEffect(() => {
    refresh();
  }, [refresh]);

  async function call(method: "POST" | "DELETE", body?: unknown): Promise<Response> {
    return fetch("/api/connectors/garmin", {
      method,
      headers: body ? { "content-type": "application/json" } : undefined,
      body: body ? JSON.stringify(body) : undefined,
    });
  }

  async function handleSave(event: React.FormEvent) {
    event.preventDefault();
    if (!apiKey.trim()) return;
    setWorking(true);
    setMessage(null);
    try {
      const res = await call("POST", { api_key: apiKey.trim() });
      // Drop the key from memory whether or not it worked.
      setApiKey("");
      const data = (await res.json()) as { error?: string; sync?: SyncSummary };
      if (!res.ok) {
        setMessage(KEY_ERRORS[data.error ?? ""] ?? "Couldn't save the key.");
      } else if (data.sync?.success) {
        setMessage(
          `Imported ${data.sync.fetched} activities (${data.sync.linked} matched to Whoop, ${data.sync.created} Garmin-only).`,
        );
      } else {
        setMessage(data.sync?.error ?? "Key saved. The first sync didn't finish; try Sync now.");
      }
      refresh();
    } catch {
      setMessage("Couldn't reach the server.");
    } finally {
      setWorking(false);
    }
  }

  async function handleSync() {
    setWorking(true);
    setMessage(null);
    try {
      const res = await call("POST", { sync: true });
      const data = (await res.json()) as { sync?: SyncSummary };
      setMessage(
        data.sync?.success
          ? `Synced ${data.sync.fetched} activities.`
          : (data.sync?.error ?? "Sync didn't finish."),
      );
      refresh();
    } catch {
      setMessage("Couldn't reach the server.");
    } finally {
      setWorking(false);
    }
  }

  async function handleDisconnect() {
    if (
      !window.confirm(
        "Disconnect Garmin? Activities already merged keep their Garmin sport and distance; nothing new will be pulled.",
      )
    ) {
      return;
    }
    setWorking(true);
    setMessage(null);
    try {
      await call("DELETE");
      refresh();
    } finally {
      setWorking(false);
    }
  }

  const status: Status = conn?.status ?? "disconnected";
  const copy = COPY[status];
  const lastSync = relative(conn?.last_sync_at ?? null);

  return (
    <section className={styles.settingsSection} aria-labelledby="garmin-heading">
      <div className={styles.sectionIntro}>
        <span className={styles.sectionIcon}>
          <Watch aria-hidden size={18} />
        </span>
        <div>
          <h2 id="garmin-heading">Garmin</h2>
          <p>
            Runs and other activities recorded on your Garmin watch. Garmin sets the sport and distance;
            Whoop keeps strain, sleep and recovery.
          </p>
        </div>
      </div>

      <div className={styles.sectionBody}>
        <div className={styles.connectorRow}>
          <div className={styles.connectorIdentity}>
            <div>
              <div className={styles.connectorTitle}>
                <h3>Personal API</h3>
                <span className={`${styles.status} ${styles[copy.tone]}`}>
                  <span className={styles.statusDot} aria-hidden />
                  {loadError ? "Unavailable" : conn ? copy.label : "Checking"}
                </span>
              </div>
              <p className={styles.connectorMeta}>
                {loadError
                  ? "Couldn't load connection status. Try again."
                  : conn?.last_sync_error
                    ? `Last sync failed: ${conn.last_sync_error}`
                    : lastSync
                      ? `Last sync ${lastSync}`
                      : status === "disconnected"
                        ? "Paste your Garmin personal API key to connect."
                        : "No sync recorded yet"}
              </p>
              {message ? (
                <p className={styles.connectorMeta} role="status">
                  {message}
                </p>
              ) : null}
            </div>
          </div>

          <div className={styles.actionGroup}>
            {status !== "disconnected" ? (
              <>
                <button
                  type="button"
                  className={styles.secondaryButton}
                  onClick={handleSync}
                  disabled={working}
                  data-track="garmin:sync"
                >
                  {working ? "Working…" : "Sync now"}
                </button>
                <button
                  type="button"
                  className={styles.dangerButton}
                  onClick={handleDisconnect}
                  disabled={working}
                  data-track="garmin:disconnect"
                >
                  Disconnect
                </button>
              </>
            ) : null}
          </div>
        </div>

        {status !== "connected" ? (
          <form onSubmit={handleSave} style={{ display: "flex", gap: 8, marginTop: 12, flexWrap: "wrap" }}>
            <input
              type="password"
              autoComplete="off"
              spellCheck={false}
              className={styles.textInput}
              style={{ flex: "1 1 260px" }}
              placeholder="Garmin personal API key"
              aria-label="Garmin personal API key"
              value={apiKey}
              onChange={(e) => setApiKey(e.target.value)}
            />
            <button
              type="submit"
              className={styles.primaryButton}
              disabled={working || !apiKey.trim()}
              data-track="garmin:connect"
            >
              {working ? "Connecting…" : status === "needs_reconnect" ? "Reconnect" : "Connect"}
            </button>
          </form>
        ) : null}
      </div>
    </section>
  );
}
