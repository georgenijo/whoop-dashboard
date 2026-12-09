/**
 * The quiet timestamp beside a question: "Today 4:12 PM", "Yesterday 9:03 AM",
 * "Dec 3, 4:12 PM", "Dec 3, 2025, 4:12 PM". In the reader's own time zone, so
 * it is only computed in the browser. `full` is the long form for a tooltip.
 */
export type MessageTime = { label: string; full: string; iso: string };

/** Accepts ISO strings and SQLite's naive "YYYY-MM-DD HH:MM:SS" (UTC). */
export function parseMessageTime(value: string | null | undefined): Date | null {
  if (!value) return null;
  const trimmed = value.trim();
  const naive = /^\d{4}-\d{2}-\d{2}[ T]\d{2}:\d{2}(:\d{2}(\.\d+)?)?$/.test(trimmed);
  const date = new Date(naive ? `${trimmed.replace(" ", "T")}Z` : trimmed);
  return Number.isNaN(date.getTime()) ? null : date;
}

function dayStart(date: Date): number {
  return new Date(date.getFullYear(), date.getMonth(), date.getDate()).getTime();
}

export function formatMessageTime(
  value: string | null | undefined,
  now: Date = new Date(),
  timeZone?: string,
): MessageTime | null {
  const date = parseMessageTime(value);
  if (!date) return null;
  const zone = timeZone ? { timeZone } : {};
  const time = date.toLocaleTimeString("en-US", { hour: "numeric", minute: "2-digit", ...zone });
  const full = date.toLocaleString("en-US", {
    weekday: "long",
    month: "long",
    day: "numeric",
    year: "numeric",
    hour: "numeric",
    minute: "2-digit",
    ...zone,
  });

  // Calendar days compared in the zone the label is written in.
  const inZone = (d: Date) =>
    timeZone ? new Date(d.toLocaleString("en-US", { timeZone })) : d;
  const days = Math.round((dayStart(inZone(now)) - dayStart(inZone(date))) / 86_400_000);
  let label: string;
  if (days === 0) label = `Today ${time}`;
  else if (days === 1) label = `Yesterday ${time}`;
  else {
    const sameYear = inZone(now).getFullYear() === inZone(date).getFullYear();
    const day = date.toLocaleDateString("en-US", {
      month: "short",
      day: "numeric",
      ...(sameYear ? {} : { year: "numeric" }),
      ...zone,
    });
    label = `${day}, ${time}`;
  }
  return { label, full, iso: date.toISOString() };
}
