/**
 * Settings' words, as the app says them (`SettingsFormat` and
 * `SettingsAccount` in apps/ios/Sources/SettingsView.swift).
 */

/**
 * An email with its name hidden behind its first letter:
 * "alex.rivera@icloud.com" is "a•••@icloud.com". Enough to tell two accounts
 * apart without showing the address to someone looking on.
 */
export function maskedEmail(email: string): string {
  const at = email.lastIndexOf("@");
  if (at <= 0) return email;
  return `${email[0]}•••${email.slice(at)}`;
}

/** The Account row: how this person signed in, and which address Apple gave Coach. */
export function accountRow(email: string | null | undefined): { title: string; detail: string | null } {
  const trimmed = email?.trim() ?? "";
  const title = "Signed in with Apple";
  if (!trimmed) return { title, detail: null };
  // Hide My Email: the address is Apple's relay, not one the person knows.
  if (trimmed.toLowerCase().endsWith("@privaterelay.appleid.com")) {
    return { title, detail: "Your email is hidden from Coach" };
  }
  return { title, detail: maskedEmail(trimmed) };
}

/** One quoted line of the saved instructions, or null when there are none. */
export function instructionsPreview(text: string, limit = 90): string | null {
  const collapsed = text
    .split(/\r?\n/)
    .map((line) => line.trim())
    .filter(Boolean)
    .join(" ");
  if (!collapsed) return null;
  if (collapsed.length <= limit) return `“${collapsed}”`;
  return `“${collapsed.slice(0, limit).trimEnd()}…”`;
}

/** "just now", "5 min ago", "3 hr ago", "2d ago"; an unreadable time is shown as given. */
export function relativeAgo(iso: string, now: Date = new Date()): string {
  const t = Date.parse(iso);
  if (Number.isNaN(t)) return iso;
  const mins = Math.round((now.getTime() - t) / 60000);
  if (mins < 1) return "just now";
  if (mins < 60) return `${mins} min ago`;
  const hrs = Math.round(mins / 60);
  if (hrs < 24) return `${hrs} hr ago`;
  return `${Math.round(hrs / 24)}d ago`;
}

function sameDay(a: Date, b: Date): boolean {
  return a.getFullYear() === b.getFullYear() && a.getMonth() === b.getMonth() && a.getDate() === b.getDate();
}

/** "Today 8:21 AM", "Yesterday 6:40 PM" or "Nov 9, 8:21 AM", in the reader's time zone. */
export function syncTime(date: Date, now: Date = new Date()): string {
  const time = date.toLocaleTimeString("en-US", { hour: "numeric", minute: "2-digit" });
  if (sameDay(date, now)) return `Today ${time}`;
  const yesterday = new Date(now.getFullYear(), now.getMonth(), now.getDate() - 1);
  if (sameDay(date, yesterday)) return `Yesterday ${time}`;
  return `${date.toLocaleDateString("en-US", { month: "short", day: "numeric" })}, ${time}`;
}

/** What the last "Sync now" here came to, or nothing yet. */
export type SyncOutcome =
  | { kind: "ok"; records: number; at: Date }
  | { kind: "skipped"; at: Date }
  /** Nothing for the server to pull (no Whoop or Garmin), in its words. */
  | { kind: "nothing"; message: string }
  | { kind: "error" };

/**
 * The Sync now row's sentence: what the sync just did, or when the last one
 * ran. A failed sync keeps the last good one under its "Couldn't sync".
 */
export function syncDetail(outcome: SyncOutcome | null, lastSyncAt: string | null, now: Date = new Date()): string {
  switch (outcome?.kind) {
    case "ok":
      return `${syncTime(outcome.at, now)}, ${outcome.records} ${outcome.records === 1 ? "record" : "records"} updated`;
    case "skipped":
      return `${syncTime(outcome.at, now)}, already up to date`;
    case "nothing":
      return outcome.message;
  }
  const last = lastSyncAt ? new Date(lastSyncAt) : null;
  return last && !Number.isNaN(last.getTime()) ? `Last sync ${syncTime(last, now)}` : "No sync yet";
}
