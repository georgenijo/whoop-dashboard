// Calendar-date helpers shared by the Today page, the Activity log and the
// iOS routes. Pure: no DB, no network, no clock; the instant and the user's
// IANA tz are passed in. Date math is done on calendar dates via Date.UTC,
// never on local wall-clock instants, so a DST transition can't make
// "previous day" skip or repeat.

/** Shift a `YYYY-MM-DD` by whole calendar days (DST-proof: pure UTC math). */
export function addDays(date: string, days: number): string {
  const [y, m, d] = date.split("-").map(Number);
  const dt = new Date(Date.UTC(y, m - 1, d + days));
  return dt.toISOString().slice(0, 10);
}

/** The calendar date in `tz` at instant `now`. Unknown tz → UTC. */
export function todayInTz(now: Date, tz: string): string {
  const fmt = (zone: string) =>
    new Intl.DateTimeFormat("en-CA", {
      timeZone: zone,
      year: "numeric",
      month: "2-digit",
      day: "2-digit",
    }).format(now);
  try {
    return fmt(tz);
  } catch {
    return fmt("UTC");
  }
}
