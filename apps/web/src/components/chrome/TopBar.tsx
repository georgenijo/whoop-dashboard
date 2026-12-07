"use client";

import { useEffect, useMemo, useRef, useState, useTransition, type ReactNode } from "react";
import { usePathname, useRouter, useSearchParams } from "next/navigation";
import { Bell, RefreshCw } from "lucide-react";

const RANGES = ["7d", "14d", "30d", "90d", "all"] as const;
type Range = (typeof RANGES)[number];

const SYNC_MESSAGE_TIMEOUT_MS = 4000;

function formatAgo(iso: string): string {
  const diffMs = Date.now() - new Date(iso).getTime();
  const mins = Math.max(0, Math.round(diffMs / 60000));
  if (mins < 1) return "just now";
  if (mins === 1) return "1 min ago";
  return `${mins} min ago`;
}

const TITLES: Record<string, string> = {
  "/": "Overview",
  "/recovery": "Recovery",
  "/sleep": "Sleep",
  "/sleep/regularity": "Sleep regularity",
  "/baselines": "Your baselines",
  "/strain": "Strain",
  "/steps": "Steps",
  "/workouts": "Workouts",
  "/stats": "Stats",
  "/weekly": "Weekly review",
  "/compare": "Compare periods",
  "/records": "Records",
  "/goals": "Goals",
  "/year": "Year in Review",
  "/load": "Training Load",
  "/data-health": "Data health",
  "/share/today": "Share today",
  "/day": "Day detail",
  "/coach": "Coach",
  "/plans": "Plans",
  "/logs": "Logs",
  "/perf": "Performance",
  "/history": "History",
  "/report": "Health report",
  "/settings": "Settings",
  "/alerts": "Alerts",
  "/environment": "Environment",
};

// Nested routes (`/stats/Running`, `/workouts/<id>`) inherit their section's
// title instead of falling through to "Overview".
// With TODAY_HOME=1 the home page is the dated Today page, not the overview.
export function titleForPath(pathname: string, todayHome = false): string {
  if (todayHome && pathname === "/") return "Today";
  if (TITLES[pathname]) return TITLES[pathname];
  const section = "/" + (pathname.split("/")[1] ?? "");
  return TITLES[section] ?? "Overview";
}

function formatToday(): string {
  const d = new Date();
  return d.toLocaleDateString("en-US", {
    weekday: "long",
    month: "short",
    day: "numeric",
    year: "numeric",
  }).replace(",", " ·");
}

export default function TopBar({
  trailing,
  todayHome = false,
}: { trailing?: ReactNode; todayHome?: boolean } = {}) {
  const pathname = usePathname();
  const router = useRouter();
  const searchParams = useSearchParams();
  const title = titleForPath(pathname, todayHome);
  const range = (searchParams.get("range") as Range) ?? "30d";
  const subtitle = useMemo(() => formatToday(), []);
  const [syncing, setSyncing] = useState(false);
  const [syncMessage, setSyncMessage] = useState<string | null>(null);
  const [isRangePending, startRangeTransition] = useTransition();
  const messageTimer = useRef<ReturnType<typeof setTimeout> | null>(null);

  useEffect(() => {
    return () => {
      if (messageTimer.current) clearTimeout(messageTimer.current);
    };
  }, []);

  function flashMessage(text: string) {
    setSyncMessage(text);
    if (messageTimer.current) clearTimeout(messageTimer.current);
    messageTimer.current = setTimeout(() => setSyncMessage(null), SYNC_MESSAGE_TIMEOUT_MS);
  }

  function setRange(r: Range) {
    const params = new URLSearchParams(searchParams.toString());
    params.set("range", r);
    startRangeTransition(() => {
      router.push(`${pathname}?${params.toString()}`);
    });
  }

  async function handleSync() {
    if (syncing) return;
    setSyncing(true);
    try {
      const r = await fetch("/api/sync", { method: "POST" });
      const data = (await r.json()) as {
        ok?: boolean;
        skipped?: boolean;
        reason?: string;
        lastSyncAt?: string;
      };
      if (!r.ok) {
        console.error("Sync failed", data);
      } else if (data.skipped && data.lastSyncAt) {
        flashMessage(`Full sync ran ${formatAgo(data.lastSyncAt)}; wait before retrying`);
      }
      router.refresh();
    } catch (e) {
      console.error("Sync error", e);
    } finally {
      setSyncing(false);
    }
  }

  // The Today home shows one day, so a range picker there would only mislead.
  const showRangePicker =
    (pathname === "/" && !todayHome) ||
    pathname === "/recovery" ||
    pathname === "/sleep" ||
    pathname === "/strain" ||
    pathname === "/steps" ||
    pathname === "/workouts";

  return (
    <div className="topbar">
      <div className="title-block">
        <h1>{title}</h1>
        <div className="date">{subtitle}</div>
      </div>
      <div className="right">
        {showRangePicker && (
          <div className="range" role="tablist" aria-label="Time range" aria-busy={isRangePending}>
            {RANGES.map((r) => (
              <button
                key={r}
                className={range === r ? "active" : ""}
                onClick={() => setRange(r)}
                type="button"
                role="tab"
                aria-selected={range === r}
                disabled={isRangePending}
                style={{ opacity: isRangePending ? 0.55 : undefined, cursor: isRangePending ? "wait" : undefined }}
              >
                {r}
              </button>
            ))}
            {isRangePending ? (
              <span
                role="status"
                style={{ fontSize: 11, color: "var(--fg-2)", marginLeft: 4, whiteSpace: "nowrap" }}
              >
                Updating…
              </span>
            ) : null}
          </div>
        )}
        {syncMessage && (
          <div
            role="status"
            aria-live="polite"
            style={{
              fontFamily: "var(--font-sans)",
              fontSize: 12,
              color: "var(--fg-2)",
              background: "rgba(255,255,255,0.05)",
              border: "1px solid rgba(255,255,255,0.08)",
              borderRadius: 6,
              padding: "4px 10px",
              whiteSpace: "nowrap",
            }}
          >
            {syncMessage}
          </div>
        )}
        {trailing}
        <button
          type="button"
          className="icon-btn"
          title="Sync Whoop data"
          onClick={handleSync}
          disabled={syncing}
          style={{ cursor: syncing ? "wait" : "pointer", opacity: syncing ? 0.6 : 1 }}
        >
          <RefreshCw
            size={15}
            strokeWidth={1.8}
            aria-label="sync"
            style={{ animation: syncing ? "spin 1s linear infinite" : undefined }}
          />
        </button>
        <div className="icon-btn" title="Notifications" role="button">
          <Bell size={15} strokeWidth={1.8} aria-label="notifications" />
        </div>
      </div>
    </div>
  );
}
