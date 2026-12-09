import { RANGE_PAGES } from "@/lib/ui/palette";

/**
 * The app's navigation as data, shared by the rail (wide screens) and the tab
 * bar (phones). Five places match the iOS tabs: Today, Activity, Coach, Plans,
 * Settings. Every other page stays reachable from one quiet "More" group, and
 * the flag-gated pages appear in it only when their flag is on.
 */
export type NavItem = {
  href: string;
  label: string;
  /** Extra path prefixes that also mark this item as the current place. */
  also?: string[];
  /** A count shown beside the label (the alerts badge). */
  badge?: number;
};

export type NavFlags = {
  showWeekly?: boolean;
  compareEnabled?: boolean;
  showRecords?: boolean;
  /** Present only when HEALTH_ALERTS=1; `count` is the watch/act alert count. */
  alerts?: { count: number };
  showReport?: boolean;
  showTrainingLoad?: boolean;
  showDataHealth?: boolean;
  showShareCard?: boolean;
  showBaselines?: boolean;
};

/** The five places of the iOS tab bar. Activity is the existing workouts page until the log lands. */
export const PRIMARY: readonly NavItem[] = [
  { href: "/", label: "Today", also: ["/day"] },
  { href: "/workouts", label: "Activity", also: ["/stats", "/year"] },
  { href: "/coach", label: "Coach" },
  { href: "/plans", label: "Plans" },
  { href: "/settings", label: "Settings" },
];

export function moreItems(flags: NavFlags = {}): NavItem[] {
  return [
    { href: "/recovery", label: "Recovery" },
    { href: "/sleep", label: "Sleep" },
    { href: "/strain", label: "Strain" },
    { href: "/stats", label: "Stats" },
    ...(flags.compareEnabled ? [{ href: "/compare", label: "Compare" }] : []),
    ...(flags.showRecords ? [{ href: "/records", label: "Records" }] : []),
    ...(flags.showTrainingLoad ? [{ href: "/load", label: "Load" }] : []),
    ...(flags.showBaselines ? [{ href: "/baselines", label: "Baselines" }] : []),
    ...(flags.showWeekly ? [{ href: "/weekly", label: "Weekly review" }] : []),
    ...(flags.alerts ? [{ href: "/alerts", label: "Alerts", badge: flags.alerts.count }] : []),
    ...(flags.showReport ? [{ href: "/report", label: "Health report" }] : []),
    ...(flags.showShareCard ? [{ href: "/share/today", label: "Share today" }] : []),
    ...(flags.showDataHealth ? [{ href: "/data-health", label: "Data health" }] : []),
    { href: "/logs", label: "Logs" },
    { href: "/perf", label: "Performance" },
  ];
}

/** Whether `pathname` is the place `item` stands for. Today is exact; the others own their subpaths. */
export function isCurrent(item: NavItem, pathname: string): boolean {
  if (item.href === "/") return pathname === "/" || (item.also ?? []).some((p) => pathname === p || pathname.startsWith(`${p}/`));
  const prefixes = [item.href, ...(item.also ?? [])];
  return prefixes.some((p) => pathname === p || pathname.startsWith(`${p}/`));
}

/** Pages that honour `?range=` keep it when you move between them. */
export function hrefWithRange(href: string, range: string | null): string {
  return range && href !== "/" && RANGE_PAGES.has(href) ? `${href}?range=${range}` : href;
}
