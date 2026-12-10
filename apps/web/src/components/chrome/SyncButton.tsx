"use client";

import { useEffect, useRef, useState } from "react";
import { useRouter } from "next/navigation";
import styles from "./chrome.module.css";

const SYNC_MESSAGE_TIMEOUT_MS = 4000;

function formatAgo(iso: string): string {
  const diffMs = Date.now() - new Date(iso).getTime();
  const mins = Math.max(0, Math.round(diffMs / 60000));
  if (mins < 1) return "just now";
  if (mins === 1) return "1 min ago";
  return `${mins} min ago`;
}

/** A quiet text button that asks the server to pull the latest Whoop data. */
export default function SyncButton() {
  const router = useRouter();
  const [syncing, setSyncing] = useState(false);
  const [message, setMessage] = useState<string | null>(null);
  const timer = useRef<ReturnType<typeof setTimeout> | null>(null);

  useEffect(
    () => () => {
      if (timer.current) clearTimeout(timer.current);
    },
    [],
  );

  function flash(text: string) {
    setMessage(text);
    if (timer.current) clearTimeout(timer.current);
    timer.current = setTimeout(() => setMessage(null), SYNC_MESSAGE_TIMEOUT_MS);
  }

  async function sync() {
    if (syncing) return;
    setSyncing(true);
    try {
      const r = await fetch("/api/sync", { method: "POST" });
      const data = (await r.json()) as { ok?: boolean; skipped?: boolean; lastSyncAt?: string; message?: string };
      if (!r.ok) console.error("Sync failed", data);
      // An account with nothing for the server to pull (no Whoop or Garmin) says so.
      else if (data.message) flash(data.message);
      else if (data.skipped && data.lastSyncAt) flash(`Synced ${formatAgo(data.lastSyncAt)}; wait before retrying`);
      router.refresh();
    } catch (e) {
      console.error("Sync error", e);
    } finally {
      setSyncing(false);
    }
  }

  return (
    <>
      <button type="button" className={styles.tool} onClick={sync} disabled={syncing} title="Sync Whoop data">
        {syncing ? "Syncing…" : "Sync"}
      </button>
      {message ? (
        <p role="status" aria-live="polite" className={styles.toolNote}>
          {message}
        </p>
      ) : null}
    </>
  );
}
