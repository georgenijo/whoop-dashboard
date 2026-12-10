/**
 * Pages whose server component honours `?range=`: the metric histories, which
 * read 30d, 90d and 1y (a shorter range shows 30 days, `all` shows the year).
 * Today is one day: no range.
 */
const RANGE_PAGES: ReadonlySet<string> = new Set([
  "/history/recovery",
  "/history/sleep",
  "/history/strain",
  "/history/steps",
]);

/**
 * The app's navigation as data, shared by the rail (wide screens) and the tab
 * bar (phones). Five places match the iOS tabs: Today, Activity, Coach, Plans,
 * Settings. Every other page stays reachable from one quiet "More" group.
 */
export type NavItem = {
  href: string;
  label: string;
  /** Extra path prefixes that also mark this item as the current place. */
  also?: string[];
};

/**
 * The five places of the iOS tab bar. Activity is the training log; a session
 * (`/workouts/<id>`) and Year (`/activity/year`) sit under it. Metric history
 * (`/history/<metric>`) opens from Today's figures, so it belongs to Today.
 */
export const PRIMARY: readonly NavItem[] = [
  { href: "/", label: "Today", also: ["/history"] },
  { href: "/activity", label: "Activity", also: ["/workouts"] },
  { href: "/coach", label: "Coach" },
  { href: "/plans", label: "Plans" },
  { href: "/settings", label: "Settings" },
];

export function moreItems(): NavItem[] {
  return [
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
