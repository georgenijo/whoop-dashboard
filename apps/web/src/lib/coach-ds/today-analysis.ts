/**
 * Today's two actions, worded as the iOS app words them: the question
 * "Review with Coach" asks (`TodayBriefContent.prompt`), and the quiet link to
 * the written analysis under it with the sheet it opens
 * (`DashboardView.analysisTitle`, `InsightWording`). Plain values, so the
 * server can work them out in the reader's own time zone.
 */
import { todayInTz } from "@/lib/analytics/calendarDate";
import { parseMessageTime } from "@/lib/coach/message-time";

/** The analysis as stored: its markdown, when it was written, and whether it still describes today. */
export type AnalysisInput = {
  text: string | null;
  createdAt: string | null;
  /** Written today and no newer reading has arrived since. */
  isCurrent: boolean;
};

export type TodayAnalysis = {
  /** The link under the capsule: "Today’s analysis" or "Last analysis, Dec 3". */
  link: string;
  /** The sheet's title. */
  title: string;
  /** "Written today at 2:35 AM." or "Written Mon, Dec 7. Newer data has arrived since." */
  written: string | null;
  text: string;
  isCurrent: boolean;
};

export const REVIEW_PROMPTS = {
  /** A current analysis leads Today: talk it through. */
  brief: "Walk me through today's brief. What should I change about training and sleep, and why?",
  /** No current analysis: review the readings themselves. */
  readings: "Review today's recovery, sleep and training. What should I focus on next, and why?",
  /** Today's readings haven't arrived. */
  fallback: "Help me understand my latest data and what is missing before suggesting today's training.",
} as const;

/** The question "Review with Coach" asks, on the tap. */
export function reviewPrompt({
  isFallback,
  hasCurrentAnalysis,
}: {
  isFallback: boolean;
  hasCurrentAnalysis: boolean;
}): string {
  if (isFallback) return REVIEW_PROMPTS.fallback;
  return hasCurrentAnalysis ? REVIEW_PROMPTS.brief : REVIEW_PROMPTS.readings;
}

function format(date: Date, tz: string, options: Intl.DateTimeFormatOptions): string {
  try {
    return new Intl.DateTimeFormat("en-US", { ...options, timeZone: tz }).format(date);
  } catch {
    return new Intl.DateTimeFormat("en-US", { ...options, timeZone: "UTC" }).format(date);
  }
}

/** Nil without a written analysis: no link, no sheet. */
export function todayAnalysis(
  input: AnalysisInput | null,
  { tz, now = new Date() }: { tz: string; now?: Date },
): TodayAnalysis | null {
  const text = input?.text?.trim();
  if (!input || !text) return null;
  const { isCurrent } = input;
  const date = parseMessageTime(input.createdAt);

  let link = isCurrent ? "Today’s analysis" : "Last analysis";
  if (!isCurrent && date) link = `Last analysis, ${format(date, tz, { month: "short", day: "numeric" })}`;

  const when = date
    ? todayInTz(date, tz) === todayInTz(now, tz)
      ? `Written today at ${format(date, tz, { hour: "numeric", minute: "2-digit" })}.`
      : `Written ${format(date, tz, { weekday: "short", month: "short", day: "numeric" })}.`
    : null;
  const written = isCurrent
    ? when
    : when
      ? `${when} Newer data has arrived since.`
      : "Newer data has arrived since this was written.";

  return {
    link,
    title: isCurrent ? "Today’s analysis" : "Last analysis",
    written,
    text,
    isCurrent,
  };
}
