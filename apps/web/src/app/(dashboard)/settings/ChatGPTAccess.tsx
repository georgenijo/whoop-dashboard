"use client";

import { useCallback, useEffect, useState } from "react";
import styles from "./settings.module.css";

type ConnectionStatus = "connected" | "reauthorization_required" | "not_connected";
type Connection = { status: ConnectionStatus; source: "app" | "server" | null };
type LoadState = "loading" | "ready" | "unavailable";

const FAILURE_COPY: Record<string, string> = {
  invalid_request: "Paste the full address from the page that didn't load.",
  invalid_callback: "That isn't the address from this sign-in. Paste the address of the page ChatGPT opened after you approved.",
  no_pending: "This sign-in expired. Start again with Connect ChatGPT.",
  expired: "ChatGPT didn't accept that sign-in anymore. Start again with Connect ChatGPT.",
  denied: "ChatGPT access wasn't approved.",
  different_account: "That's a different ChatGPT account. Disconnect first to switch accounts.",
  unavailable: "ChatGPT sign-in is temporarily unavailable. Try again shortly.",
};

const STATUS_LABEL: Record<ConnectionStatus, string> = {
  connected: "Connected",
  reauthorization_required: "Reconnect",
  not_connected: "Not connected",
};

/**
 * Connect the signed-in person's own ChatGPT plan. OpenAI returns ChatGPT
 * sign-ins to a 127.0.0.1 address on the device running the browser, which
 * Coach's server can't receive, so the person pastes that address back here.
 */
export function ChatGPTAccess({ onChange }: { onChange: () => void }) {
  const [expanded, setExpanded] = useState(true);
  const [loadState, setLoadState] = useState<LoadState>("loading");
  const [connection, setConnection] = useState<Connection>({ status: "not_connected", source: null });
  const [pending, setPending] = useState(false);
  const [callback, setCallback] = useState("");
  const [busy, setBusy] = useState<"connect" | "finish" | "disconnect" | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [notice, setNotice] = useState<string | null>(null);

  useEffect(() => {
    const controller = new AbortController();
    fetch("/api/me/chatgpt", { signal: controller.signal })
      .then(async (response) => {
        if (!response.ok) throw new Error(String(response.status));
        setConnection((await response.json()) as Connection);
        setLoadState("ready");
      })
      .catch(() => {
        if (!controller.signal.aborted) setLoadState("unavailable");
      });
    return () => controller.abort();
  }, []);

  const start = useCallback(async (consent: boolean) => {
    setBusy("connect");
    setError(null);
    setNotice(null);
    // Open the tab synchronously so the browser treats it as user-initiated.
    const tab = window.open("about:blank", "_blank");
    try {
      const response = await fetch("/api/me/chatgpt/connect", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify(consent ? { consent: true } : {}),
      });
      const body = (await response.json()) as { ok: boolean; authorize_url?: string; code?: string };
      if (!response.ok || !body.ok || !body.authorize_url) throw new Error(body.code ?? "unavailable");
      if (tab) {
        tab.opener = null;
        tab.location.href = body.authorize_url;
      } else {
        window.location.assign(body.authorize_url);
      }
      setPending(true);
      setCallback("");
    } catch (err) {
      tab?.close();
      setError(FAILURE_COPY[err instanceof Error ? err.message : ""] ?? FAILURE_COPY.unavailable);
    } finally {
      setBusy(null);
    }
  }, []);

  const finish = useCallback(async () => {
    setBusy("finish");
    setError(null);
    try {
      const response = await fetch("/api/me/chatgpt/callback", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ callback }),
      });
      const body = (await response.json()) as Partial<Connection> & { ok: boolean; result?: string; code?: string };
      if (!body.ok) {
        setError(FAILURE_COPY[body.code ?? ""] ?? FAILURE_COPY.unavailable);
        if (body.code !== "invalid_callback" && body.code !== "invalid_request") setPending(false);
        return;
      }
      setConnection({ status: body.status ?? "connected", source: body.source ?? "app" });
      setPending(false);
      setCallback("");
      setNotice(body.result === "plan_declined"
        ? "ChatGPT signed in, but plan usage wasn't allowed. Connect again and allow Coach to use your plan."
        : "ChatGPT is connected. Coach can now use your plan's models.");
      onChange();
    } catch {
      setError(FAILURE_COPY.unavailable);
    } finally {
      setBusy(null);
    }
  }, [callback, onChange]);

  const disconnect = useCallback(async () => {
    setBusy("disconnect");
    setError(null);
    setNotice(null);
    try {
      const response = await fetch("/api/me/chatgpt", { method: "DELETE" });
      if (!response.ok) throw new Error(String(response.status));
      setConnection((await response.json()) as Connection);
      onChange();
    } catch {
      setError("Couldn't disconnect ChatGPT. Try again.");
    } finally {
      setBusy(null);
    }
  }, [onChange]);

  const badge = loadState === "ready" ? STATUS_LABEL[connection.status] : loadState === "loading" ? "Checking" : "Unavailable";
  const description = loadState === "loading" ? "Checking ChatGPT access…"
    : loadState === "unavailable" ? "Couldn't check ChatGPT access. Reload Settings to try again."
    : connection.status === "connected" && connection.source === "server"
      ? "ChatGPT requests use the plan connected on this server."
    : connection.status === "connected" ? "ChatGPT models use your own ChatGPT plan and its limits."
    : connection.status === "reauthorization_required" ? "Reconnect ChatGPT and allow Coach to use your plan."
    : "Sign in with your ChatGPT account to use your plan's models in Coach.";
  const canDisconnect = connection.source === "app" && connection.status !== "not_connected";
  const consent = connection.status === "reauthorization_required";

  return (
    <div className={styles.stackedSetting} id="coach-chatgpt">
      <button
        type="button"
        className={styles.providerDisclosure}
        aria-label={`ChatGPT access; ${badge}`}
        aria-expanded={expanded}
        aria-controls="chatgpt-access-settings"
        onClick={() => setExpanded((value) => !value)}
      >
        <span className={styles.disclosureChevron} aria-hidden>›</span>
        <span>ChatGPT access</span>
        <span className={styles.sourceBadge}>{badge}</span>
      </button>
      <div id="chatgpt-access-settings" hidden={!expanded}>
        <div className={styles.providerContent}>
          <div className={styles.stackedHeader}>
            <div className={styles.settingCopy}>
              <p>{description}</p>
            </div>
          </div>

          {loadState === "ready" ? (
            <div className={styles.inlineControl}>
              {connection.status !== "connected" || connection.source === "server" ? (
                <button
                  type="button"
                  className={styles.primaryButton}
                  onClick={() => { void start(consent); }}
                  disabled={busy !== null}
                  data-track="settings:chatgpt-connect"
                >
                  {busy === "connect" ? "Opening ChatGPT…"
                    : connection.status === "connected" ? "Connect your own ChatGPT"
                    : consent ? "Reconnect ChatGPT" : "Connect ChatGPT"}
                </button>
              ) : null}
              {canDisconnect ? (
                <button
                  type="button"
                  className={styles.dangerButton}
                  onClick={() => { void disconnect(); }}
                  disabled={busy !== null}
                  data-track="settings:chatgpt-disconnect"
                >
                  {busy === "disconnect" ? "Disconnecting…" : "Disconnect"}
                </button>
              ) : null}
            </div>
          ) : null}

          {pending ? (
            <>
              <p className={styles.privacyNote}>
                {"After you approve in ChatGPT, the tab opens a page starting with http://127.0.0.1 that won’t load. That’s expected. Copy that page’s full address and paste it here."}
              </p>
              <div className={styles.inlineControl}>
                <input
                  className={styles.textInput}
                  type="url"
                  value={callback}
                  onChange={(event) => {
                    setCallback(event.target.value);
                    if (error) setError(null);
                  }}
                  placeholder="http://127.0.0.1:…/auth/callback?code=…"
                  aria-label="Address of the page ChatGPT opened"
                  autoComplete="off"
                  spellCheck={false}
                />
                <button
                  type="button"
                  className={styles.primaryButton}
                  onClick={() => { void finish(); }}
                  disabled={busy !== null || !callback.trim()}
                  data-track="settings:chatgpt-finish"
                >
                  {busy === "finish" ? "Connecting…" : "Finish"}
                </button>
              </div>
            </>
          ) : null}

          {error ? <p className={styles.errorMessage} role="alert">{error}</p> : null}
          {notice ? <p className={styles.catalogStatus} role="status">{notice}</p> : null}
          <p className={styles.privacyNote}>
            Your ChatGPT sign-in is encrypted at rest and only used for your
            own Coach replies.
          </p>
        </div>
      </div>
    </div>
  );
}
