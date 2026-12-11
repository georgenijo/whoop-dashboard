"use client";

import { usePathname } from "next/navigation";
import { LoadFailurePage } from "@/components/coach-ds/LoadFailure";
import { failedPage, loadFailureFrom } from "@/lib/load-failure";

/**
 * A dashboard page that failed to load, named by its path: the page's title
 * where it draws one, "Couldn't load your plans.", what to do, Try Again.
 * Shown by the dashboard's error boundaries (`app/(dashboard)/error.tsx`,
 * and `ErrorBoundary` should that one fail too).
 */
export default function PageLoadFailure({ onRetry }: { onRetry: () => unknown }) {
  const page = failedPage(usePathname() ?? "");
  // A server error reaches the browser without its message (only a digest
  // that matches the server log); what the person can act on is whether
  // they are online.
  const failure = loadFailureFrom(null, {
    online: typeof navigator === "undefined" || navigator.onLine !== false,
  });
  return <LoadFailurePage title={page.title} failure={failure} subject={page.subject} onRetry={onRetry} />;
}
