"use client";

import { useEffect } from "react";
import PageLoadFailure from "@/components/PageLoadFailure";
import { clog } from "@/lib/clog";

/**
 * A dashboard page that threw while loading: the app's failure page (its
 * title, "Couldn't load your plans.", what to do, Try Again) in place of
 * Next's generic error. The rail and tab bar stay. Try Again re-fetches and
 * re-renders the page (`unstable_retry`, Next 16); if it fails again, this
 * stays up and says so again. The error goes to client_logs, as the layout's
 * `ErrorBoundary` sent it before this boundary caught it first (#389).
 */
export default function DashboardError({
  error,
  unstable_retry,
}: {
  error: Error & { digest?: string };
  unstable_retry: () => void;
}) {
  useEffect(() => {
    clog.error(error.message, { digest: error.digest ?? null, stack: error.stack });
  }, [error]);

  return <PageLoadFailure onRetry={() => unstable_retry()} />;
}
