"use client";

import { useCallback, useEffect, useState } from "react";
import styles from "./settings.module.css";

// Garmin Connect (workouts to your watch) card for /settings. Signs in to Garmin
// Connect once so the Coach can put structured workouts on the watch. The
// password goes to our server in one request and is dropped from state at once;
// the server stores only encrypted sign-in tokens, never the password.

type Status = "connected" | "needs_reconnect" | "disconnected";
type Connection = { status: Status; mfa_pending: boolean };

const COPY: Record<Status, { label: string; tone: "statusGood" | "statusWarning" | "statusMuted" }> = {
  connected: { label: "Connected", tone: "statusGood" },
  needs_reconnect: { label: "Reconnect needed", tone: "statusWarning" },
  disconnected: { label: "Not connected", tone: "statusMuted" },
};

const ERRORS: Record<string, string> = {
  invalid_input: "Enter your Garmin Connect email and password.",
  invalid_credentials: "Garmin didn't accept that email and password.",
  account_locked: "Garmin says this account is locked. Unlock it at garmin.com, then try again.",
  rate_limited: "Too many attempts. Wait a few minutes before trying again so Garmin doesn't lock your account.",
  blocked: "Garmin refused the sign-in request. Try again later.",
  mfa_invalid: "That code wasn't accepted. Check it and try again.",
  mfa_expired: "That sign-in expired. Start again with your email and password.",
  unreachable: "Couldn't reach Garmin. Try again in a moment.",
};

export default function GarminConnectCard() {
  const [conn, setConn] = useState<Connection | null>(null);
  const [loadError, setLoadError] = useState(false);
  const [working, setWorking] = useState(false);
  const [email, setEmail] = useState("");
  const [password, setPassword] = useState("");
  const [code, setCode] = useState("");
  const [needsCode, setNeedsCode] = useState(false);
  const [message, setMessage] = useState<string | null>(null);

  const refresh = useCallback(() => {
    fetch("/api/connectors/garmin-connect", { cache: "no-store" })
      .then((r) => (r.ok ? (r.json() as Promise<Connection>) : null))
      .then((data) => {
        setConn(data);
        setLoadError(!data);
        if (data?.mfa_pending) setNeedsCode(true);
      })
      .catch(() => {
        setConn(null);
        setLoadError(true);
      });
  }, []);

  useEffect(() => {
    refresh();
  }, [refresh]);

  async function post(path: string, body: unknown): Promise<{ ok: boolean; data: Record<string, unknown> }> {
    const res = await fetch(path, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify(body),
    });
    const data = (await res.json().catch(() => ({}))) as Record<string, unknown>;
    return { ok: res.ok, data };
  }

  function failure(data: Record<string, unknown>): string {
    const errorCode = typeof data.error === "string" ? data.error : "";
    return ERRORS[errorCode] ?? (typeof data.message === "string" ? data.message : "Couldn't sign in to Garmin Connect.");
  }

  async function handleSignIn(event: React.FormEvent) {
    event.preventDefault();
    if (!email.trim() || !password) return;
    setWorking(true);
    setMessage(null);
    try {
      const { ok, data } = await post("/api/connectors/garmin-connect", { email: email.trim(), password });
      // The password never outlives this request, whether or not it worked.
      setPassword("");
      if (!ok) {
        setMessage(failure(data));
      } else if (data.status === "needs_mfa") {
        setNeedsCode(true);
        setMessage("Garmin sent you a one-time code. Enter it below.");
      } else {
        setEmail("");
        setNeedsCode(false);
        setMessage("Connected. Ask Coach to put a workout on your watch.");
      }
      refresh();
    } catch {
      setPassword("");
      setMessage("Couldn't reach the server.");
    } finally {
      setWorking(false);
    }
  }

  async function handleCode(event: React.FormEvent) {
    event.preventDefault();
    if (!code.trim()) return;
    setWorking(true);
    setMessage(null);
    try {
      const { ok, data } = await post("/api/connectors/garmin-connect/mfa", { code: code.trim() });
      setCode("");
      if (!ok) {
        setMessage(failure(data));
        if (data.error === "mfa_expired") setNeedsCode(false);
      } else {
        setNeedsCode(false);
        setEmail("");
        setMessage("Connected. Ask Coach to put a workout on your watch.");
      }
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
        "Disconnect Garmin Connect? Workouts already on your Garmin calendar stay there; Coach can't add new ones until you reconnect.",
      )
    ) {
      return;
    }
    setWorking(true);
    setMessage(null);
    try {
      await fetch("/api/connectors/garmin-connect", { method: "DELETE" });
      setNeedsCode(false);
      refresh();
    } finally {
      setWorking(false);
    }
  }

  const status: Status = conn?.status ?? "disconnected";
  const copy = COPY[status];

  return (
    <section className={styles.settingsSection} aria-labelledby="garmin-connect-heading">
      <div className={styles.sectionIntro}>
        <div>
          <h2 id="garmin-connect-heading">Garmin Connect (workouts to your watch)</h2>
          <p>
            Lets Coach turn a training plan into structured Garmin workouts (warm-up, intervals, recoveries,
            cool-down) and send them to your watch. This signs in to Garmin Connect once with your Garmin email and
            password. Your password is used for that sign-in only and is never stored; only an encrypted sign-in
            token is kept, and you can disconnect at any time. It uses Garmin Connect&apos;s own web sign-in, not an
            official Garmin integration, so it can stop working if Garmin changes it.
          </p>
        </div>
      </div>

      <div className={styles.sectionBody}>
        <div className={styles.connectorRow}>
          <div className={styles.connectorIdentity}>
            <div>
              <div className={styles.connectorTitle}>
                <h3>Garmin Connect</h3>
                <span className={`${styles.status} ${styles[copy.tone]}`}>
                  {loadError ? "Unavailable" : conn ? copy.label : "Checking"}
                </span>
              </div>
              <p className={styles.connectorMeta}>
                {loadError
                  ? "Couldn't load connection status. Try again."
                  : status === "connected"
                    ? "Coach can schedule workouts. Your watch picks them up the next time it syncs."
                    : status === "needs_reconnect"
                      ? "Garmin no longer accepts the saved sign-in. Reconnect Garmin Connect to keep sending workouts."
                      : "Sign in to let Coach schedule workouts on your Garmin."}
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
              <button
                type="button"
                className={styles.dangerButton}
                onClick={handleDisconnect}
                disabled={working}
                data-track="garmin-connect:disconnect"
              >
                Disconnect
              </button>
            ) : null}
          </div>
        </div>

        {needsCode ? (
          <form onSubmit={handleCode} style={{ display: "flex", gap: 8, marginTop: 12, flexWrap: "wrap" }}>
            <input
              type="text"
              inputMode="numeric"
              autoComplete="one-time-code"
              spellCheck={false}
              className={styles.textInput}
              style={{ flex: "1 1 200px" }}
              placeholder="Garmin one-time code"
              aria-label="Garmin one-time code"
              value={code}
              onChange={(e) => setCode(e.target.value)}
            />
            <button
              type="submit"
              className={styles.primaryButton}
              disabled={working || !code.trim()}
              data-track="garmin-connect:mfa"
            >
              {working ? "Checking…" : "Verify"}
            </button>
          </form>
        ) : status !== "connected" ? (
          <form onSubmit={handleSignIn} style={{ display: "flex", gap: 8, marginTop: 12, flexWrap: "wrap" }}>
            <input
              type="email"
              autoComplete="off"
              spellCheck={false}
              className={styles.textInput}
              style={{ flex: "1 1 220px" }}
              placeholder="Garmin Connect email"
              aria-label="Garmin Connect email"
              value={email}
              onChange={(e) => setEmail(e.target.value)}
            />
            <input
              type="password"
              autoComplete="off"
              spellCheck={false}
              className={styles.textInput}
              style={{ flex: "1 1 220px" }}
              placeholder="Garmin Connect password"
              aria-label="Garmin Connect password"
              value={password}
              onChange={(e) => setPassword(e.target.value)}
            />
            <button
              type="submit"
              className={styles.primaryButton}
              disabled={working || !email.trim() || !password}
              data-track="garmin-connect:sign-in"
            >
              {working ? "Signing in…" : status === "needs_reconnect" ? "Reconnect Garmin Connect" : "Connect"}
            </button>
          </form>
        ) : null}
      </div>
    </section>
  );
}
