/**
 * Permanent redirects for pages the Activity log, the metric history and Year
 * absorbed. The old paths still appear in bookmarks, iOS deep links and old
 * Coach answers. Query strings pass through (`/recovery?range=90d` lands on
 * `/history/recovery?range=90d`). Sources are exact, so `/recovery/drivers`,
 * `/sleep/regularity` and `/workouts/<id>` are untouched.
 */
export type Redirect = { source: string; destination: string; permanent: true };

const to = (source: string, destination: string): Redirect => ({ source, destination, permanent: true });

export const REMOVED_PAGE_REDIRECTS: readonly Redirect[] = [
  to("/workouts", "/activity"),
  to("/weekly", "/activity"),
  to("/load", "/activity"),
  to("/stats", "/activity"),
  to("/stats/:sport", "/activity"),
  to("/records", "/activity/year"),
  to("/year", "/activity/year"),
  to("/recovery", "/history/recovery"),
  to("/sleep", "/history/sleep"),
  to("/strain", "/history/strain"),
  to("/steps", "/history/steps"),
];
