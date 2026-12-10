"use client";

import { useCallback, useEffect, useState } from "react";
import styles from "@/components/entry/entry.module.css";
import { COACH_GOAL_IDS, COACH_GOAL_LABELS } from "@/lib/coach/goals";

type Stage = "welcome" | "device" | "apple" | "garmin" | "connect" | "sync";

/** Garmin's own page for creating a personal API key. */
export const GARMIN_KEY_URL = "https://connect.garmin.com/app/settings/personalApiToken";

const GARMIN_ERRORS: Record<string, string> = {
  invalid_key: "That doesn’t look like a Garmin API key. Paste the whole key, with no spaces.",
  key_rejected: "Garmin didn’t accept that key. Check you copied all of it and that it hasn’t expired.",
  garmin_unreachable: "Couldn’t reach Garmin. Try again in a moment.",
};

type WelcomeClientProps = {
  initialStage: Stage;
  initialGoals: string[];
  /** The Garmin connector is on: offer Garmin as a device on the device step. */
  garminEnabled?: boolean;
  /** MULTI_DEVICE: ask "What do you wear?" before the Whoop-specific steps. */
  multiDevice?: boolean;
  /**
   * Admin-only replay (`/welcome?preview=1`, gated on the server). Every
   * screen renders as a new person sees it, but nothing is written, no sign-in
   * starts, and leaving goes back to Settings.
   */
  preview?: boolean;
};

type GoalChip = { id: string; label: string };

const GOAL_CHIPS: readonly GoalChip[] = COACH_GOAL_IDS.map((id) => ({
  id,
  label: COACH_GOAL_LABELS[id],
}));

// What the app has, for the first step: a name and what is in it.
const FEATURES: readonly { label: string; caption: string }[] = [
  { label: "Recovery", caption: "HRV, RHR, score" },
  { label: "Sleep", caption: "Stages, need, performance" },
  { label: "Strain", caption: "Day load, workouts" },
  { label: "Coach", caption: "Ask anything" },
];

export default function WelcomeClient({
  initialStage,
  initialGoals,
  garminEnabled = false,
  multiDevice = false,
  preview = false,
}: WelcomeClientProps) {
  const [stage, setStage] = useState<Stage>(initialStage);
  const [garminKey, setGarminKey] = useState("");
  const [garminBusy, setGarminBusy] = useState(false);
  const [garminError, setGarminError] = useState<string | null>(null);
  // Garmin connected but could not be made the main device: let them go on.
  const [garminNeedsContinue, setGarminNeedsContinue] = useState(false);
  const [goals, setGoals] = useState<Set<string>>(new Set(initialGoals));

  // The one place the wizard talks to the server. In preview it is inert, so
  // no step can write however it is reached.
  const send = useCallback(
    (input: string, init?: RequestInit): Promise<Response> =>
      preview ? Promise.resolve(new Response(null, { status: 204 })) : fetch(input, init),
    [preview],
  );
  // Where the wizard ends: the dashboard, or Settings when previewing.
  const leave = useCallback((): void => {
    window.location.href = preview ? "/settings#devices" : "/";
  }, [preview]);

  // Fire-and-forget tz capture. Runs once on first mount of the wizard so we
  // get the IANA name before the user clicks anything. setTzIfUnset is the
  // server-side write-once gate; repeated POSTs are idempotent.
  useEffect(() => {
    try {
      const tz = Intl.DateTimeFormat().resolvedOptions().timeZone;
      if (!tz) return;
      // intentional: wizard never blocks; tz capture is best-effort.
      void send("/api/me/tz", {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ tz }),
      }).catch(() => {});
    } catch {
      // Intl unavailable (extremely old runtime); skip silently.
    }
  }, [send]);

  // Wrapped in useCallback so the auto-kick useEffect below has a stable ref
  // and the linter can see the dependency chain. The wizard never blocks on
  // sync failure — the finally clause redirects to "/" regardless so a
  // transient error doesn't trap the user on this screen. Sync errors are
  // recoverable from /settings later.
  const runSync = useCallback(async (): Promise<void> => {
    try {
      await send("/api/sync/onboarding", { method: "POST" });
      if (multiDevice) {
        // Whoop connected during onboarding: make it the main device.
        // intentional: best-effort; an unset main device is inferred as Whoop.
        await send("/api/me/devices", {
          method: "PUT",
          headers: { "content-type": "application/json" },
          body: JSON.stringify({ main_device: "whoop" }),
        }).catch(() => {});
      }
    } catch {
      // swallow — the redirect below is the user-visible end state.
    } finally {
      // intentional: wizard never blocks; onboarded stamp is best-effort.
      await send("/api/me/onboarded", { method: "POST" }).catch(() => {});
      // Full reload required to cross out of the (onboarding) route group.
      leave();
    }
  }, [multiDevice, send, leave]);

  // session-scoped guard so React-19 strict-mode double-mount doesn't
  // double-fire. Set before the fetch so the second mount sees the flag.
  // The redirect to "/" leaves this tab's onboarding context entirely;
  // re-navigating to /welcome?stage=sync in the same tab without an
  // intervening tab close intentionally skips the sync (matches "I already
  // did this" semantics).
  useEffect(() => {
    if (stage !== "sync" || preview) return;
    const key = "welcome:sync-fired";
    if (sessionStorage.getItem(key) === "1") return;
    sessionStorage.setItem(key, "1");
    void runSync();
  }, [stage, preview, runSync]);

  function toggleGoal(id: string): void {
    setGoals((prev) => {
      const next = new Set(prev);
      if (next.has(id)) next.delete(id);
      else next.add(id);
      return next;
    });
  }

  async function handleContinueFromWelcome(): Promise<void> {
    // Persist the chosen goals BEFORE moving on — if the user closes the tab
    // mid-wizard we still capture preferences.
    // intentional: wizard never blocks; goals are best-effort.
    await send("/api/me/coach-goals", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ goals: [...goals] }),
    }).catch(() => {});
    setStage(multiDevice ? "device" : "connect");
  }

  async function handleSkipConnect(): Promise<void> {
    // intentional: wizard never blocks; onboarded stamp is best-effort.
    await send("/api/me/onboarded", { method: "POST" }).catch(() => {});
    leave();
  }

  // Validates the pasted key (the connector exchanges it with Garmin), runs the
  // first sync, then makes Garmin the main device. In preview nothing is sent
  // and any text advances.
  async function connectGarmin(): Promise<void> {
    if (garminBusy) return;
    if (preview) {
      setStage("sync");
      return;
    }
    const key = garminKey.trim();
    if (!key) {
      setGarminError(GARMIN_ERRORS.invalid_key);
      return;
    }
    setGarminBusy(true);
    setGarminError(null);
    try {
      const res = await fetch("/api/connectors/garmin", {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ api_key: key }),
      });
      if (!res.ok) {
        const body = (await res.json().catch(() => null)) as { error?: string } | null;
        setGarminError(GARMIN_ERRORS[body?.error ?? ""] ?? "Couldn’t connect Garmin. Try again.");
        return;
      }
      setGarminKey("");
      const main = await fetch("/api/me/devices", {
        method: "PUT",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ main_device: "garmin" }),
      }).catch(() => null);
      if (!main || !main.ok) {
        setGarminError("Garmin is connected, but couldn’t be made your main device. Choose it in Settings.");
        setGarminNeedsContinue(true);
        return;
      }
      await handleSkipConnect();
    } catch {
      setGarminError("Couldn’t reach the server. Try again.");
    } finally {
      setGarminBusy(false);
    }
  }

  const previewNote = preview ? (
    <p className={styles.note} role="status" data-testid="preview-note">
      Preview &mdash; nothing is saved.{" "}
      <button type="button" className={styles.link} onClick={leave}>
        Exit preview
      </button>
    </p>
  ) : null;

  if (stage === "welcome") {
    return (
      <main className={styles.screen}>
        {previewNote}
        <h1 className={styles.title}>Coach</h1>
        <p className={styles.lead}>
          Your health data, made useful. Whoop trends, personal records, and a coach that answers in plain English.
        </p>
        <ul className={styles.features}>
          {FEATURES.map((f) => (
            <li key={f.label} className={styles.feature}>
              <span className={styles.featureName}>{f.label}</span>
              <span className={styles.featureNote}>{f.caption}</span>
            </li>
          ))}
        </ul>
        <h2 className={styles.question}>What matters most to you?</h2>
        <div className={styles.choices}>
          {GOAL_CHIPS.map((chip) => {
            const selected = goals.has(chip.id);
            return (
              <button
                key={chip.id}
                type="button"
                className={styles.choice}
                onClick={() => toggleGoal(chip.id)}
                aria-pressed={selected}
              >
                <span className={styles.choiceMark} aria-hidden="true">
                  {selected ? "✓" : ""}
                </span>
                {chip.label}
              </button>
            );
          })}
        </div>
        <button type="button" className={styles.capsule} onClick={() => void handleContinueFromWelcome()}>
          Continue
        </button>
      </main>
    );
  }

  if (stage === "device") {
    return (
      <main className={styles.screen}>
        {previewNote}
        <h1 className={styles.title}>What do you wear?</h1>
        <p className={styles.lead}>
          Pick the device that supplies your sleep, recovery, HRV, resting heart rate and strain. You can add
          more devices later in Settings; they add workouts.
        </p>
        <ul aria-label="What do you wear?" className={styles.features}>
          <li>
            <button type="button" className={styles.device} onClick={() => setStage("connect")}>
              <span className={styles.featureName}>Whoop</span>
              <span className={styles.featureNote}>Connect your Whoop account</span>
            </button>
          </li>
          <li>
            <button type="button" className={styles.device} onClick={() => setStage("apple")}>
              <span className={styles.featureName}>Apple Watch / Apple Health</span>
              <span className={styles.featureNote}>Connect from the iPhone app</span>
            </button>
          </li>
          {garminEnabled ? (
            <li>
              <button type="button" className={styles.device} onClick={() => setStage("garmin")}>
                <span className={styles.featureName}>Garmin</span>
                <span className={styles.featureNote}>Connect with a Garmin API key</span>
              </button>
            </li>
          ) : null}
        </ul>
        <button type="button" className={styles.link} onClick={() => void handleSkipConnect()}>
          I&apos;ll do this later &rarr;
        </button>
      </main>
    );
  }

  if (stage === "garmin") {
    return (
      <main className={styles.screen}>
        {previewNote}
        <h1 className={styles.title}>Connect your Garmin</h1>
        <p className={styles.lead}>
          Garmin lets you create a personal API key for your own data. Sign in to Garmin Connect on the web, open
          the personal API key page, create a key and copy it. Garmin shows it only once. Paste it here and we pull
          your sleep, HRV, resting heart rate and workouts.
        </p>
        <a href={GARMIN_KEY_URL} target="_blank" rel="noopener noreferrer" className={styles.link}>
          Open Garmin&apos;s API key page
        </a>
        <label className={styles.note} htmlFor="garmin-api-key">
          Garmin API key
        </label>
        <input
          id="garmin-api-key"
          type="password"
          autoComplete="off"
          autoCapitalize="none"
          spellCheck={false}
          value={garminKey}
          onChange={(e) => setGarminKey(e.target.value)}
          disabled={garminBusy || garminNeedsContinue}
          className={styles.field}
        />
        {garminError ? (
          <p className={styles.error} role="alert">
            {garminError}
          </p>
        ) : null}
        {garminNeedsContinue ? (
          <button type="button" className={styles.capsule} onClick={() => void handleSkipConnect()}>
            Continue to dashboard
          </button>
        ) : (
          <button
            type="button"
            className={styles.capsule}
            disabled={garminBusy || (!preview && garminKey.trim() === "")}
            onClick={() => void connectGarmin()}
          >
            {garminBusy ? "Connecting…" : "Connect Garmin"}
          </button>
        )}
        <button type="button" className={styles.link} onClick={() => setStage("device")}>
          &larr; Choose a different device
        </button>
      </main>
    );
  }

  if (stage === "apple") {
    return (
      <main className={styles.screen}>
        {previewNote}
        <h1 className={styles.title}>Connect Apple Health on your iPhone</h1>
        <p className={styles.lead}>
          Apple Health can only be read from the iPhone, so the web can&apos;t connect it. Open the Coach app on
          your iPhone, sign in, choose Apple Watch / Apple Health, and allow access. It becomes your main device
          once it connects.
        </p>
        <button type="button" className={styles.capsule} onClick={() => void handleSkipConnect()}>
          Continue to dashboard
        </button>
        <button type="button" className={styles.link} onClick={() => setStage("device")}>
          &larr; Choose a different device
        </button>
      </main>
    );
  }

  if (stage === "connect") {
    return (
      <main className={styles.screen}>
        {previewNote}
        <h1 className={styles.title}>Connect your Whoop</h1>
        <p className={styles.lead}>
          We&apos;ll pull your last 7 days of recovery, sleep, strain, and workouts. Takes about 30 seconds.
        </p>
        {preview ? (
          // Preview: show what comes next without starting the Whoop sign-in.
          <button type="button" className={styles.capsule} onClick={() => setStage("sync")}>
            Connect Whoop
          </button>
        ) : (
          <>
            {/* Full-document navigation is the desired behaviour — /api/auth/login
                returns a 302 to Whoop. An anchor (not router.push) ensures the
                browser follows the redirect cleanly across the route group. */}
            {/* eslint-disable-next-line @next/next/no-html-link-for-pages -- API redirect, not a page; the api/[[...rest]] catch-all (#233) makes the rule match every /api href. */}
            <a href="/api/auth/login" className={styles.capsule}>
              Connect Whoop
            </a>
          </>
        )}
        <button type="button" className={styles.link} onClick={() => void handleSkipConnect()}>
          I&apos;ll do this later &rarr;
        </button>
      </main>
    );
  }

  // stage === "sync"
  return (
    <main className={styles.screen}>
        {previewNote}
      <div aria-hidden className={styles.spinner} />
      <h1 className={styles.title}>Syncing your last 7 days…</h1>
      <p className={styles.lead}>
        This usually takes about 30 seconds. You&apos;ll land on your dashboard when it&apos;s done.
      </p>
      {preview ? (
        <button type="button" className={styles.capsule} onClick={leave}>
          Done
        </button>
      ) : null}
    </main>
  );
}
