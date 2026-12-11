/**
 * Why something could not load, in words the person can act on: the app's
 * `LoadFailure` (apps/ios/Sources/Shared/LoadFailureView.swift). Every load
 * error is mapped here once, so a page never writes its own sentence, and
 * none of them carries a status code.
 */
import { METRIC_TITLES, isMetricKind } from "@/lib/activity/metric-history";

export type LoadFailure =
  /** The request never reached Coach. */
  | "offline"
  /** It was sent and nothing came back in time. */
  | "timeout"
  /** Coach answered with an error, or with something unreadable. */
  | "server"
  /** Coach has nothing there: a deleted workout or conversation. */
  | "notFound"
  /** The session ended. */
  | "signedOut";

/**
 * From what came back: an HTTP status, or none when the request never got
 * an answer. `canBeMissing` is false for a page every account has (Today,
 * Plans, Activity): a "not found" there is Coach's fault, not a missing item.
 */
export function loadFailureFrom(
  status: number | null,
  { canBeMissing = true, online = true }: { canBeMissing?: boolean; online?: boolean } = {},
): LoadFailure {
  if (status === null) return online ? "server" : "offline";
  if (status === 401) return "signedOut";
  if (status === 404 || status === 410) return canBeMissing ? "notFound" : "server";
  if (status === 408 || status === 504) return "timeout";
  return "server";
}

/**
 * "in a moment." is bound with no-break spaces, so a narrow column breaks
 * before it and never leaves "moment." alone on the last line.
 */
const IN_A_MOMENT = "Try again in a moment.";

/** What is missing, in one short sentence. `subject` reads after "load": "your plans". */
export function failureLead(failure: LoadFailure, subject: string): string {
  return failure === "signedOut" ? "You’ve been signed out." : `Couldn’t load ${subject}.`;
}

/** What to do about it or, when nothing can be done, why. */
export function failureAdvice(failure: LoadFailure, subject: string, missing?: string): string {
  switch (failure) {
    case "offline": return "Check your connection and try again.";
    case "timeout": return `It’s taking too long. ${IN_A_MOMENT}`;
    case "server": return `Coach isn’t answering. ${IN_A_MOMENT}`;
    case "notFound": return missing ?? "It isn’t available on Coach yet.";
    case "signedOut": return `Sign in again to see ${subject}.`;
  }
}

/** False when asking again can't change the answer: there is no button then. */
export function offersRetry(failure: LoadFailure): boolean {
  return failure !== "notFound";
}

/** The one title a retry control carries, everywhere, and its title while it runs. */
export const RETRY_TITLE = "Try Again";
export const RETRYING_TITLE = "Trying Again…";

/**
 * A page that failed to load, by its path: the title it draws and what it
 * was loading, as the app names them. Null for a page whose title the shell
 * draws (Settings, Coach), which then says only what was being loaded.
 */
export function failedPage(pathname: string): { title: string | null; subject: string } {
  if (pathname === "/") return { title: "Today", subject: "today’s readings" };
  if (pathname === "/plans") return { title: "Plans", subject: "your plans" };
  if (pathname === "/activity" || pathname.startsWith("/activity/")) {
    return { title: "Activity", subject: "your activity" };
  }
  if (pathname.startsWith("/workouts/")) return { title: "Workout", subject: "this workout" };
  if (pathname.startsWith("/history/")) {
    const kind = pathname.split("/")[2] ?? "";
    const title = isMetricKind(kind) ? METRIC_TITLES[kind] : "History";
    return { title, subject: `your ${title.toLowerCase()} history` };
  }
  if (pathname === "/coach" || pathname.startsWith("/coach/")) return { title: null, subject: "your conversations" };
  if (pathname === "/settings") return { title: null, subject: "your settings" };
  return { title: null, subject: "this page" };
}
