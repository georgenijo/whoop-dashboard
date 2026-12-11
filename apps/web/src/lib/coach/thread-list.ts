/**
 * The Coach thread list's plain logic, mirroring the iOS app's
 * `ThreadListLogic` and `ThreadSections` (apps/ios/Sources/ThreadListView.swift):
 * one-line previews, search on title or preview, day headings, and what a
 * typed title is saved as.
 */
import { parseMessageTime } from "./message-time";

export type ThreadListItem = {
  id: number;
  title: string | null;
  updated_at: string;
  last_preview: string | null;
};

/** What an untitled conversation is called in the list. */
export const UNTITLED_THREAD = "Untitled thread";

/** The longest title a thread can be given; the server's limit. */
export const THREAD_TITLE_LIMIT = 120;

/** A preview is one line: this much of the last message is plenty. */
export const PREVIEW_CHARACTERS = 240;

export function threadTitle(thread: Pick<ThreadListItem, "title">): string {
  return thread.title?.trim() || UNTITLED_THREAD;
}

/**
 * The start of a message as one plain line: headings, list and quote markers,
 * emphasis, code ticks and link targets removed, tables and code fences
 * skipped. Plain string work on the first few hundred characters.
 */
export function plainPreview(
  markdown: string | null | undefined,
  limit: number = PREVIEW_CHARACTERS,
): string | null {
  if (!markdown) return null;
  let line = "";
  for (const raw of markdown.slice(0, limit * 4).split(/\r?\n/)) {
    let text = raw.trim();
    if (text.startsWith("|") || text.startsWith("```")) continue;
    text = text.replace(/^[#>]+/, "");
    text = text.replace(/^[-*+] /, "").trim();
    if (!text) continue;
    line += line ? ` ${text}` : text;
    if (line.length >= limit) break;
  }
  line = line
    .replace(/\[([^\]]+)\]\([^)]*\)/g, "$1")
    .replace(/\*\*|__|~~|`/g, "")
    .replace(/(?<![\w*_])[*_](?=\S)|(?<=\S)[*_](?![\w*_])/g, "");
  return line || null;
}

/** Case- and accent-insensitive form for matching. */
function folded(text: string): string {
  return text.normalize("NFD").replace(/\p{Diacritic}/gu, "").toLocaleLowerCase();
}

/** Threads whose title or preview contains the query; an empty query keeps them all. */
export function filterThreads<T extends ThreadListItem>(threads: T[], query: string): T[] {
  const needle = folded(query.trim());
  if (!needle) return threads;
  return threads.filter((thread) => {
    if (folded(threadTitle(thread)).includes(needle)) return true;
    const preview = plainPreview(thread.last_preview);
    return preview ? folded(preview).includes(needle) : false;
  });
}

export type ThreadBucket = "today" | "yesterday" | "previousWeek" | "previousMonth" | "older";

export const BUCKET_TITLES: Record<ThreadBucket, string> = {
  today: "Today",
  yesterday: "Yesterday",
  previousWeek: "Previous 7 days",
  previousMonth: "Previous 30 days",
  older: "Older",
};

const BUCKET_ORDER: ThreadBucket[] = ["today", "yesterday", "previousWeek", "previousMonth", "older"];

/** A calendar day as a whole number, read in `timeZone` (the runtime's own when absent). */
function dayNumber(date: Date, timeZone?: string): number {
  let parts: Intl.DateTimeFormatPart[];
  try {
    parts = new Intl.DateTimeFormat("en-US", {
      timeZone,
      year: "numeric",
      month: "numeric",
      day: "numeric",
    }).formatToParts(date);
  } catch {
    // An unknown zone name reads the runtime's own.
    return dayNumber(date);
  }
  const part = (type: string) => Number(parts.find((p) => p.type === type)?.value);
  return Date.UTC(part("year"), part("month") - 1, part("day")) / 86_400_000;
}

/**
 * Which heading a conversation last updated at `updatedAt` sits under, by
 * calendar days before `now`: 0 is today (as is a clock that runs ahead), 1
 * yesterday, 2 to 7 the previous 7 days, 8 to 30 the previous 30.
 */
export function threadBucket(updatedAt: string, now: Date, timeZone?: string): ThreadBucket {
  const date = parseMessageTime(updatedAt);
  if (!date) return "older";
  const days = dayNumber(now, timeZone) - dayNumber(date, timeZone);
  if (days <= 0) return "today";
  if (days === 1) return "yesterday";
  if (days <= 7) return "previousWeek";
  if (days <= 30) return "previousMonth";
  return "older";
}

export type ThreadSection<T> = { bucket: ThreadBucket; title: string; threads: T[] };

/** The non-empty sections in order, each newest first. */
export function threadSections<T extends ThreadListItem>(
  threads: T[],
  now: Date,
  timeZone?: string,
): ThreadSection<T>[] {
  const time = (t: T) => parseMessageTime(t.updated_at)?.getTime() ?? 0;
  const sorted = [...threads].sort((a, b) => time(b) - time(a) || b.id - a.id);
  const grouped = new Map<ThreadBucket, T[]>();
  for (const thread of sorted) {
    const bucket = threadBucket(thread.updated_at, now, timeZone);
    grouped.set(bucket, [...(grouped.get(bucket) ?? []), thread]);
  }
  return BUCKET_ORDER.filter((bucket) => grouped.has(bucket)).map((bucket) => ({
    bucket,
    title: BUCKET_TITLES[bucket],
    threads: grouped.get(bucket) ?? [],
  }));
}

/**
 * What a typed title is saved as: trimmed, its runs of whitespace one space
 * each. Null when there is nothing to save: empty, over the limit, or the
 * title the thread already has.
 */
export function renamedTitle(input: string, current: string): string | null {
  const title = input.replace(/\s+/g, " ").trim();
  if (!title || title.length > THREAD_TITLE_LIMIT || title === current) return null;
  return title;
}
