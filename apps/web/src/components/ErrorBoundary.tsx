"use client";

import { Component, type ReactNode } from "react";
import PageLoadFailure from "@/components/PageLoadFailure";
import { clog } from "@/lib/clog";

// Issue #389 — React render error boundary. Pipes the error + componentStack
// to client_logs via clog.error so the /logs page picks it up. A page's own
// error reaches app/(dashboard)/error.tsx first; this one catches what is
// left (that boundary failing) and shows the same failure page.

type Props = { children: ReactNode };
type State = { hasError: boolean };

export default class ErrorBoundary extends Component<Props, State> {
  state: State = { hasError: false };

  static getDerivedStateFromError(): State {
    return { hasError: true };
  }

  componentDidCatch(err: unknown, info: { componentStack?: string | null }): void {
    clog.error(err instanceof Error ? err.message : String(err), {
      stack: err instanceof Error ? err.stack : undefined,
      componentStack: info.componentStack ?? null,
    });
  }

  render() {
    if (!this.state.hasError) return this.props.children;
    // The page's own failure, as everywhere else; Try Again reloads, since
    // what failed here is the failure page itself.
    return <PageLoadFailure onRetry={() => window.location.reload()} />;
  }
}
