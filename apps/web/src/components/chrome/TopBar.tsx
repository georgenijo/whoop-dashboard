"use client";

import { useMemo, useTransition } from "react";
import { usePathname, useRouter, useSearchParams } from "next/navigation";
import Lens from "@/components/coach-ds/Lens";

const RANGES = ["7d", "14d", "30d", "90d", "all"] as const;
type Range = (typeof RANGES)[number];

const TITLES: Record<string, string> = {
  "/": "Today",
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
// title instead of falling through.
export function titleForPath(pathname: string): string {
  if (TITLES[pathname]) return TITLES[pathname];
  const section = "/" + (pathname.split("/")[1] ?? "");
  return TITLES[section] ?? "Today";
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

/**
 * The title, the date and, on pages that honour it, the range as a `Lens`
 * (words, no container). Today draws its own title and date, so the bar is
 * absent there. Sync and quick-jump live in the rail.
 */
export default function TopBar() {
  const pathname = usePathname();
  const router = useRouter();
  const searchParams = useSearchParams();
  const range = (searchParams.get("range") as Range) ?? "30d";
  const subtitle = useMemo(() => formatToday(), []);
  const [isRangePending, startRangeTransition] = useTransition();

  // Today (and its earlier days) draw their own title; they show one day, so no range either.
  if (pathname === "/") return null;

  function setRange(r: Range) {
    const params = new URLSearchParams(searchParams.toString());
    params.set("range", r);
    startRangeTransition(() => {
      router.push(`${pathname}?${params.toString()}`);
    });
  }

  const showRangePicker =
    pathname === "/recovery" ||
    pathname === "/sleep" ||
    pathname === "/strain" ||
    pathname === "/steps" ||
    pathname === "/workouts";

  return (
    <div className="topbar">
      <div className="title-block">
        <h1>{titleForPath(pathname)}</h1>
        <div className="date">{subtitle}</div>
      </div>
      {showRangePicker ? (
        <div className="right" aria-busy={isRangePending} style={{ opacity: isRangePending ? 0.55 : undefined }}>
          <Lens
            label="Time range"
            options={RANGES.map((r) => ({ value: r, label: r }))}
            selected={range}
            onSelect={setRange}
          />
          {isRangePending ? (
            <span role="status" style={{ color: "var(--ink-2)", fontSize: 13, whiteSpace: "nowrap" }}>
              Updating…
            </span>
          ) : null}
        </div>
      ) : null}
    </div>
  );
}
