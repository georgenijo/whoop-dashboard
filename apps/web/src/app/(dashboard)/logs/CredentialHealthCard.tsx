import type { CredentialHealthRow } from "@/lib/db/credential-health";
import styles from "./logs.module.css";

// Issue #525 — shared CURSOR_API_KEY health, written by the keepalive-driven
// probe (lib/coach/shared-key-probe.ts). Server component: props only, no
// key material ever reaches it (the row holds status + timestamps).

type Props = {
  row: CredentialHealthRow | null;
  enabled: boolean;
  configured: boolean;
};

const TONE = {
  ok: { label: "OK" },
  invalid: { label: "Invalid" },
  unreachable: { label: "Unreachable" },
  idle: { label: "Not checked" },
} as const;

function fmt(iso: string | null): string {
  if (!iso) return "never";
  const d = new Date(iso);
  return Number.isNaN(d.getTime()) ? iso : d.toISOString().replace("T", " ").slice(0, 16) + " UTC";
}

export function credentialHealthSummary({ row, enabled, configured }: Props): {
  tone: keyof typeof TONE;
  note: string;
} {
  if (!configured) {
    return { tone: "idle", note: "No shared CURSOR_API_KEY is configured on the server." };
  }
  if (!row) {
    return {
      tone: "idle",
      note: enabled
        ? "Probe enabled; waiting for the next keepalive tick (every 30 min)."
        : "Periodic probe is off. Set COACH_KEY_PROBE=on to check the shared key every 30 minutes.",
    };
  }
  const stale = enabled ? "" : " Probe is currently off, so this result is not refreshing.";
  if (row.status === "invalid") {
    return {
      tone: "invalid",
      note:
        (row.incident_open
          ? "Cursor keeps rejecting the shared key. Coach turns that fall back to it will fail until it is rotated."
          : "Cursor rejected the shared key on the last check.") + stale,
    };
  }
  if (row.status === "unreachable") {
    return { tone: "unreachable", note: "Could not reach Cursor's model catalog on the last check." + stale };
  }
  return { tone: "ok", note: "Cursor accepted the shared key on the last check." + stale };
}

export default function CredentialHealthCard(props: Props) {
  const { row } = props;
  const { tone, note } = credentialHealthSummary(props);
  const t = TONE[tone];
  return (
    <section className={styles.credential} aria-label="Shared Cursor key health">
      <div className={styles.credentialHead}>
        <div>
          <h2 className={styles.credentialTitle}>Shared Cursor key</h2>
          <p className={styles.credentialNote}>{note}</p>
        </div>
        <span data-status={tone} className={tone === "invalid" ? styles.stateStrong : styles.state}>
          {t.label}
        </span>
      </div>
      {row && (
        <p className={styles.credentialNote}>
          Last checked {fmt(row.last_checked)}. Last OK {fmt(row.last_ok)}.
          {row.consecutive_invalid > 0 &&
            ` ${row.consecutive_invalid} consecutive rejection${row.consecutive_invalid === 1 ? "" : "s"}.`}
        </p>
      )}
    </section>
  );
}
