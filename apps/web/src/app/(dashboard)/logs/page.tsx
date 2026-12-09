import { headers } from "next/headers";
import { requireAuthOrSignin } from "@/lib/auth";
import { getChatLogs, getChatThreadInfo, getRouteLogs, getSyncLogs, recentClientLogs } from "@/lib/db";
import MarginRow from "@/components/coach-ds/MarginRow";
import { Empty, Page } from "@/components/page-kit/Section";
import ChatLogsByThread from "./ChatLogsByThread";
import ClientLogsTable from "./ClientLogsTable";
import { isSharedKeyProbeEnabled, SHARED_CURSOR_CREDENTIAL } from "@/lib/coach/shared-key-probe";
import { getCredentialHealth } from "@/lib/db/credential-health";
import CollapsibleCard from "./CollapsibleCard";
import CredentialHealthCard from "./CredentialHealthCard";
import RouteLogsTable from "./RouteLogsTable";
import SyncLogsTable from "./SyncLogsTable";

function deriveThreadIdFromDetails(details?: string | null): number | null {
  if (!details) return null;
  try {
    const parsed = JSON.parse(details) as { thread_id?: unknown };
    return typeof parsed?.thread_id === "number" ? parsed.thread_id : null;
  } catch {
    return null;
  }
}

export const dynamic = "force-dynamic";

export default async function LogsPage() {
  const headerList = await headers();
  // Authentication only — no admin gate here. #494 (tenant-scoping) narrows
  // getChatLogs/getSyncLogs to the signed-in user's own rows; the page
  // intentionally does not duplicate that with an ADMIN_APPLE_SUB check.
  // This page reads the DB directly; scripts/coach is the CLI equivalent.
  const { user } = await requireAuthOrSignin(
    new Request("http://localhost", { headers: headerList }),
  );

  const logs = getChatLogs(user.id, 500);
  const syncLogs = getSyncLogs(user.id, 200);
  const routeLogs = getRouteLogs(user.id, 200);
  // Issue #501 follow-up: the CSP-violation collector (ClientLogBootstrap)
  // has been writing to client_logs since the CSP PR shipped, but nothing
  // read them back — a write-only report pipe. This is the read path.
  const clientLogs = recentClientLogs({ user_id: user.id, limit: 200 });
  // #525: server-wide credential status (no key material, just ok/invalid/
  // unreachable + timestamps), shown to every signed-in user because any of
  // them may be falling back to the shared key.
  const sharedKeyHealth = getCredentialHealth(SHARED_CURSOR_CREDENTIAL);
  const sharedKeyProbeEnabled = isSharedKeyProbeEnabled();
  const sharedKeyConfigured = Boolean(process.env.CURSOR_API_KEY?.trim());
  const cspViolationCount = clientLogs.filter((l) => l.message === "csp-violation").length;

  // Resolve thread metadata for grouping. Pull thread_id from the column when
  // present, fall back to the legacy details JSON for older rows.
  const threadIdSet = new Set<number>();
  for (const log of logs) {
    const tid = log.thread_id ?? deriveThreadIdFromDetails(log.details);
    if (tid != null) threadIdSet.add(tid);
  }
  const threadInfoMap = getChatThreadInfo(Array.from(threadIdSet));
  const threadsObj: Record<string, { id: number; title: string | null; first_user_message: string | null }> = {};
  for (const [id, info] of threadInfoMap) {
    threadsObj[String(id)] = info;
  }
  const distinctThreads = threadIdSet.size;

  const okLogs = logs.filter((l) => l.status === "ok");
  const avgDur = okLogs.length
    ? okLogs.reduce((a, b) => a + b.duration_ms, 0) / okLogs.length
    : 0;
  const p50 = okLogs.length
    ? [...okLogs].map((l) => l.duration_ms).sort((a, b) => a - b)[
        Math.floor(okLogs.length / 2)
      ]
    : 0;
  const p95 = okLogs.length
    ? [...okLogs].map((l) => l.duration_ms).sort((a, b) => a - b)[
        Math.floor(okLogs.length * 0.95)
      ]
    : 0;
  const errorRate = logs.length
    ? (logs.filter((l) => l.status !== "ok").length / logs.length) * 100
    : 0;

  const errors = logs.filter((l) => l.status !== "ok").length;
  return (
    <Page testId="logs-page">
      <div aria-label="Chat metrics" role="group">
        <MarginRow figure={{ value: String(logs.length) }} label="Total requests" note={`${errors} errors`} />
        <MarginRow figure={{ value: (avgDur / 1000).toFixed(1), unit: "s" }} label="Average duration" note={`across ${okLogs.length} ok`} />
        <MarginRow figure={{ value: (p50 / 1000).toFixed(1), unit: "s" }} label="Median duration" note={`95th percentile ${(p95 / 1000).toFixed(1)}s`} />
        <MarginRow figure={{ value: errorRate.toFixed(1), unit: "%" }} label="Error rate" note={`last ${logs.length} requests`} />
      </div>

      <CredentialHealthCard
        row={sharedKeyHealth}
        enabled={sharedKeyProbeEnabled}
        configured={sharedKeyConfigured}
      />

      <CollapsibleCard
        title="Chat by thread"
        sub={`${distinctThreads} thread${distinctThreads === 1 ? "" : "s"}, ${logs.length} call${logs.length === 1 ? "" : "s"}`}
        defaultOpen={false}
      >
        {logs.length === 0 ? (
          <Empty title="No chat requests yet">Send a message in Coach to populate this log</Empty>
        ) : (
          <ChatLogsByThread logs={logs} threads={threadsObj} />
        )}
      </CollapsibleCard>

      <CollapsibleCard title="Sync history" sub={`${syncLogs.length} syncs, most recent first`} defaultOpen={false}>
        {syncLogs.length === 0 ? (
          <Empty title="No syncs yet">Tap the refresh icon in the top bar to pull fresh Whoop data</Empty>
        ) : (
          <SyncLogsTable logs={syncLogs} />
        )}
      </CollapsibleCard>

      <CollapsibleCard title="Page render history" sub={`${routeLogs.length} renders, most recent first`} defaultOpen={false}>
        {routeLogs.length === 0 ? (
          <Empty title="No page renders yet">Refresh a dashboard page to populate this log</Empty>
        ) : (
          <RouteLogsTable logs={routeLogs} />
        )}
      </CollapsibleCard>

      <CollapsibleCard
        title="Client events"
        sub={`${clientLogs.length} events, ${cspViolationCount} CSP violation${cspViolationCount === 1 ? "" : "s"}, most recent first`}
        defaultOpen={false}
      >
        {clientLogs.length === 0 ? (
          <Empty title="No client events yet">Errors, CSP violations, and lifecycle events reported from the browser show up here</Empty>
        ) : (
          <ClientLogsTable logs={clientLogs} />
        )}
      </CollapsibleCard>
    </Page>
  );
}
