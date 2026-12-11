"use client";

import { useEffect, useRef, useState } from "react";
import {
  RETRYING_TITLE,
  RETRY_TITLE,
  failureAdvice,
  failureLead,
  offersRetry,
  type LoadFailure,
} from "@/lib/load-failure";
import { InkCapsule } from "./InkCapsule";
import styles from "./coach-ds.module.css";
import screen from "./screen.module.css";

/**
 * The least time an attempt shows as running. A retry that fails at once
 * (no connection) would otherwise put the same sentence back before the next
 * frame, as if the button did nothing.
 */
export const MINIMUM_ATTEMPT_MS = 600;

/**
 * A failed load, as in the app (`LoadFailureView`): what is missing and what
 * to do, then "Try Again". The view owns the retry: `onRetry` is awaited
 * while the capsule reads "Trying Again…" and takes no clicks, so keep this
 * view up until it settles. The sentence is announced when it first shows
 * and again each time a retry ends with it still showing.
 */
export function LoadFailureView({
  failure,
  subject,
  missing,
  onRetry,
  className,
}: {
  failure: LoadFailure;
  /** What was being loaded, as it reads after "load": "your plans". */
  subject: string;
  /** The page's own sentence when the thing does not exist. */
  missing?: string;
  onRetry: () => unknown;
  className?: string;
}) {
  const [running, setRunning] = useState(false);
  const [attempts, setAttempts] = useState(0);
  const mounted = useRef(false);

  useEffect(() => {
    mounted.current = true;
    return () => {
      mounted.current = false;
    };
  }, []);

  async function retry() {
    if (running) return;
    setRunning(true);
    const started = Date.now();
    try {
      await onRetry();
    } catch {
      // The page says what went wrong; the attempt still counts.
    }
    const left = MINIMUM_ATTEMPT_MS - (Date.now() - started);
    if (left > 0) await new Promise((resolve) => setTimeout(resolve, left));
    if (!mounted.current) return;
    setRunning(false);
    setAttempts((count) => count + 1);
  }

  return (
    <div className={[styles.failure, className ?? ""].filter(Boolean).join(" ")} data-testid="load-failure">
      {/* Keyed by attempt, so a retry that fails is announced again. */}
      <div className={styles.failureCaption} role="alert" key={attempts}>
        <p className={styles.failureLead}>{failureLead(failure, subject)}</p>
        <p className={styles.failureQuiet}>{failureAdvice(failure, subject, missing)}</p>
      </div>
      {offersRetry(failure) ? (
        <InkCapsule
          title={running ? RETRYING_TITLE : RETRY_TITLE}
          busy={running}
          onClick={() => void retry()}
        />
      ) : null}
    </div>
  );
}

/**
 * A whole page that failed to load. A page that draws its own title gets it
 * where the loaded page draws it, on the same full-bleed screen (`ds-screen`,
 * so the shell drops its padding and title bar), with the failure 24px under
 * the title block. Elsewhere the shell draws the title and the failure sits
 * in its content.
 */
export function LoadFailurePage({
  title,
  subtitle,
  ...view
}: {
  /** Null where the shell draws the page's title (Settings, Coach). */
  title: string | null;
  subtitle?: string;
} & Parameters<typeof LoadFailureView>[0]) {
  if (!title) {
    return (
      <div data-testid="load-failure-page">
        <LoadFailureView {...view} />
      </div>
    );
  }
  return (
    <div className={`ds-screen ${styles.failurePage}`} data-testid="load-failure-page">
      <div className={styles.failurePageBody}>
        <h1 className={screen.title}>{title}</h1>
        {subtitle ? <p className={screen.date}>{subtitle}</p> : null}
        <LoadFailureView {...view} />
      </div>
    </div>
  );
}
