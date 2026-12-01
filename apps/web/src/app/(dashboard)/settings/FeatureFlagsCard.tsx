"use client";

import { useState } from "react";
import { useRouter } from "next/navigation";
import { FlaskConical } from "lucide-react";
import type { FeatureFlagState } from "@/lib/feature-flags";
import { SettingRow, Toggle } from "./controls";
import styles from "./settings.module.css";

// Admin-only "Features" section. ./layout.tsx renders it only for the
// ADMIN_APPLE_SUB account, seeded with the server's current flag states; every
// change goes through POST /api/feature-flags, which re-checks the admin gate.

type OverrideAction = "on" | "off" | "default";

const GROUPS: { group: FeatureFlagState["group"]; title: string }[] = [
  { group: "page", title: "Pages" },
  { group: "card", title: "Cards and tools" },
];

export function sourceLabel(flag: FeatureFlagState): string {
  return flag.source === "override" ? "Override" : "Env default";
}

export default function FeatureFlagsCard({
  initialFlags,
}: {
  initialFlags: FeatureFlagState[];
}) {
  const router = useRouter();
  const [flags, setFlags] = useState(initialFlags);
  // router.refresh() (after any write here) re-renders the layout with the
  // server's current list, which also carries changes made elsewhere (iOS,
  // another tab). Adopt it whenever it arrives, during render as React
  // recommends for state derived from props.
  const [serverFlags, setServerFlags] = useState(initialFlags);
  if (initialFlags !== serverFlags) {
    setServerFlags(initialFlags);
    setFlags(initialFlags);
  }
  const [pending, setPending] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);

  async function update(key: string, override: OverrideAction) {
    setPending(key);
    setError(null);
    try {
      const response = await fetch("/api/feature-flags", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ key, override }),
      });
      if (!response.ok) throw new Error(`HTTP ${response.status}`);
      const { flag } = (await response.json()) as { flag: FeatureFlagState };
      setFlags((current) => current.map((f) => (f.key === flag.key ? flag : f)));
      // Re-render server components so nav entries and gated cards follow.
      router.refresh();
    } catch {
      setError("Couldn't update that feature. Try again.");
    } finally {
      setPending(null);
    }
  }

  return (
    <section className={styles.settingsSection} aria-labelledby="features-heading">
      <div className={styles.sectionIntro}>
        <span className={styles.sectionIcon}>
          <FlaskConical aria-hidden size={18} />
        </span>
        <div>
          <h2 id="features-heading">Features</h2>
          <p>
            Turn feature flags on or off for everyone, without a restart. An
            override wins over the server&apos;s env var until you reset it.
            Only you can see this section.
          </p>
        </div>
      </div>

      <div className={styles.sectionBody}>
        {error && (
          <p className={styles.errorMessage} role="alert">
            {error}
          </p>
        )}
        {GROUPS.map(({ group, title }) => (
          <div key={group} role="group" aria-label={title}>
            <p className={styles.eyebrow}>{title}</p>
            {flags
              .filter((flag) => flag.group === group)
              .map((flag) => (
                <SettingRow
                  key={flag.key}
                  label={flag.label}
                  description={`${flag.description} ${flag.key}=${flag.env_default ? "1" : "unset"} by default.`}
                >
                  <div className={styles.actionGroup}>
                    <span
                      className={`${styles.sourceBadge} ${flag.source === "override" ? styles.sourcePersonal : ""}`}
                      data-testid={`flag-source-${flag.key}`}
                    >
                      {sourceLabel(flag)}
                    </span>
                    {flag.source === "override" && (
                      <button
                        type="button"
                        className={styles.secondaryButton}
                        disabled={pending !== null}
                        onClick={() => update(flag.key, "default")}
                        aria-label={`Reset ${flag.label} to its default (${flag.env_default ? "on" : "off"})`}
                      >
                        Reset
                      </button>
                    )}
                    <Toggle
                      label={`Toggle ${flag.label}`}
                      checked={flag.enabled}
                      disabled={pending !== null}
                      onChange={(value) => update(flag.key, value ? "on" : "off")}
                    />
                  </div>
                </SettingRow>
              ))}
          </div>
        ))}
      </div>
    </section>
  );
}
