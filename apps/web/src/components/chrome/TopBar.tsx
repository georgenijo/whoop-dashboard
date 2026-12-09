"use client";

import { useMemo } from "react";
import { usePathname } from "next/navigation";

const TITLES: Record<string, string> = {
  "/": "Today",
  "/recovery": "Recovery",
  "/sleep": "Sleep",
  "/sleep/regularity": "Sleep regularity",
  "/baselines": "Your baselines",
  "/compare": "Compare periods",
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

// Nested routes (`/day/2026-11-27`) inherit their section's title instead of
// falling through.
export function titleForPath(pathname: string): string {
  if (TITLES[pathname]) return TITLES[pathname];
  const section = "/" + (pathname.split("/")[1] ?? "");
  return TITLES[section] ?? "Today";
}

/**
 * Pages that draw their own title and date: Today, Plans, the Activity log and
 * its Year page, a session, and a metric's history. The bar is absent there.
 */
export function drawsOwnTitle(pathname: string): boolean {
  return (
    pathname === "/" ||
    pathname === "/plans" ||
    pathname === "/activity" ||
    pathname.startsWith("/activity/") ||
    pathname.startsWith("/workouts/") ||
    pathname.startsWith("/history/")
  );
}

function formatToday(): string {
  const d = new Date();
  return d.toLocaleDateString("en-US", {
    weekday: "long",
    month: "short",
    day: "numeric",
    year: "numeric",
  });
}

/** The title and the date, on the pages that do not draw their own. Sync and quick-jump live in the rail. */
export default function TopBar() {
  const pathname = usePathname();
  const subtitle = useMemo(() => formatToday(), []);

  if (drawsOwnTitle(pathname)) return null;

  return (
    <div className="topbar">
      <div className="title-block">
        <h1>{titleForPath(pathname)}</h1>
        <div className="date">{subtitle}</div>
      </div>
    </div>
  );
}
