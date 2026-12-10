import "server-only";
import { getPrimaryDevice } from "@/lib/db/daily-source";
import { getStepsRange, resolveStepsSource, type StepsRow } from "@/lib/db/steps";
import { getUserSettings } from "@/lib/db/user_settings";
import { whoopGet, WhoopAuthError } from "@/lib/whoop/client";
import { upsertCyclesAndRecompute, type WhoopCycleRecord } from "@/lib/whoop/upsert";

const DAY_MS = 86_400_000;
const MAX_PAGES = 16;
/** Reuse saved steps for this long before asking WHOOP again. */
const STEPS_FRESH_MS = 15 * 60_000;
/** Interactive tool calls must not wait longer than this on WHOOP. */
const REFRESH_TIMEOUT_MS = 3_000;

function localToday(tz: string): string {
  try {
    return new Intl.DateTimeFormat("en-CA", { timeZone: tz }).format(new Date());
  } catch {
    // A corrupt tz must not break the tool; fall back to UTC.
    return new Intl.DateTimeFormat("en-CA", { timeZone: "UTC" }).format(new Date());
  }
}

function latestStoredAt(rows: StepsRow[], date: string): number | null {
  let latest: number | null = null;
  for (const row of rows) {
    if (row.date !== date) continue;
    const stored = row.fetched_at ?? row.updated_at;
    const ts = Date.parse(stored);
    if (Number.isFinite(ts) && (latest === null || ts > latest)) latest = ts;
  }
  return latest;
}

function isTodayStepsFresh(rows: StepsRow[], today: string, now: number): boolean {
  const latest = latestStoredAt(rows, today);
  return latest !== null && now - latest <= STEPS_FRESH_MS;
}

function isTimeoutError(err: unknown): boolean {
  return (
    typeof err === "object" &&
    err !== null &&
    (err as { name?: unknown }).name === "TimeoutError"
  );
}

/** Bound the whole refresh, including token acquisition, not just the cycle
 * fetch. Uses setTimeout so the deadline is observable in tests. */
function createRefreshDeadline(external: AbortSignal | undefined): {
  signal: AbortSignal;
  cleanup: () => void;
} {
  const controller = new AbortController();
  if (external?.aborted) {
    controller.abort(external.reason);
    return { signal: controller.signal, cleanup: () => {} };
  }
  const onExternalAbort = () => {
    controller.abort(external?.reason ?? new DOMException("Aborted", "AbortError"));
  };
  external?.addEventListener("abort", onExternalAbort, { once: true });
  const timer = setTimeout(() => {
    controller.abort(
      new DOMException("The operation was aborted due to timeout", "TimeoutError"),
    );
  }, REFRESH_TIMEOUT_MS);
  return {
    signal: controller.signal,
    cleanup: () => {
      clearTimeout(timer);
      external?.removeEventListener("abort", onExternalAbort);
    },
  };
}

function raceAbort<T>(promise: Promise<T>, signal: AbortSignal): Promise<T> {
  // The losing promise may reject after the race settles (for example when a
  // slow token renewal finishes after the deadline). Mark it handled so that
  // late rejection never surfaces as an unhandled rejection.
  void promise.catch(() => {});
  if (signal.aborted) {
    return Promise.reject(signal.reason ?? new DOMException("Aborted", "AbortError"));
  }
  return new Promise<T>((resolve, reject) => {
    const onAbort = () => {
      reject(signal.reason ?? new DOMException("Aborted", "AbortError"));
    };
    signal.addEventListener("abort", onAbort, { once: true });
    promise.then(
      (value) => {
        signal.removeEventListener("abort", onAbort);
        resolve(value);
      },
      (err) => {
        signal.removeEventListener("abort", onAbort);
        reject(err);
      },
    );
  });
}

async function fetchWhoopStepRecords(
  userId: number,
  startDate: string,
  endDate: string,
  signal: AbortSignal,
): Promise<WhoopCycleRecord[]> {
  // Cycle labels use local creation/wake day; starts can precede that
  // day. A three-day pad includes overnight and unusually long cycles.
  const start = new Date(Date.parse(startDate) - 3 * DAY_MS).toISOString();
  const end = new Date(Date.parse(endDate) + 2 * DAY_MS).toISOString();
  let nextToken: string | null = null;
  const records: WhoopCycleRecord[] = [];
  for (let page = 0; page < MAX_PAGES; page++) {
    const params = new URLSearchParams({ start, end, limit: "25" });
    if (nextToken) params.set("nextToken", nextToken);
    const result: { records?: WhoopCycleRecord[]; next_token?: string | null } = await whoopGet(
      `/v2/cycle?${params}`, { userId, signal },
    );
    if (!Array.isArray(result.records)) throw new Error("Missing cycle records in WHOOP response.");
    records.push(...result.records);
    nextToken = result.next_token ?? null;
    if (!nextToken) break;
  }
  if (nextToken) throw new Error("Step history exceeded the bounded fetch.");
  signal.throwIfAborted();
  return records;
}

/** Native steps are refreshed independently of the full-sync cooldown. A
 * successful recovery webhook says nothing about today's running step total.
 * Historical and recently fetched ranges are served from SQLite so a Coach
 * tool call never blocks on the WHOOP API unnecessarily. */
/**
 * The steps source the Coach reads when the model names none: the user's main
 * device when it records steps (a Whoop user keeps WHOOP-native steps and
 * their live refresh; an Apple Watch user gets Apple Health), otherwise
 * whichever source holds their steps. A user is never pointed at a Whoop
 * account they do not have.
 */
export function defaultStepsSource(userId: number): "whoop" | "apple_health" {
  const main = getPrimaryDevice(userId);
  if (main === "whoop" || main === "apple_health") return main;
  return resolveStepsSource(userId, "auto");
}

export async function querySteps(
  userId: number,
  startDate: string,
  endDate: string,
  source: "whoop" | "apple_health",
  signal?: AbortSignal,
) {
  let refresh: "updated" | "failed" | "not_requested" = "not_requested";
  let error: string | null = null;
  let stepsStale = false;

  // Preserve caller cancellation before touching either the database or the
  // network. The refresh path below also rethrows when the caller aborts
  // mid-request.
  if (source === "whoop" && signal?.aborted) {
    throw signal.reason ?? new DOMException("Aborted", "AbortError");
  }

  let rows = getStepsRange(userId, startDate, endDate, source);

  if (source === "whoop") {
    const tz = getUserSettings(userId)?.tz ?? "UTC";
    const today = localToday(tz);
    const includesToday = startDate <= today && endDate >= today;
    if (includesToday && !isTodayStepsFresh(rows, today, Date.now())) {
      const deadline = createRefreshDeadline(signal);
      try {
        const records = await raceAbort(
          fetchWhoopStepRecords(userId, startDate, endDate, deadline.signal),
          deadline.signal,
        );
        // Do not write if the deadline or caller cancelled between the fetch
        // resolving and the commit.
        deadline.signal.throwIfAborted();
        upsertCyclesAndRecompute(records, userId, tz);
        refresh = "updated";
        rows = getStepsRange(userId, startDate, endDate, source);
      } catch (err) {
        if (signal?.aborted) throw err;
        refresh = "failed";
        stepsStale = true;
        const timedOut = isTimeoutError(err) || (deadline.signal.aborted && !signal?.aborted);
        // Do not relay upstream response bodies or credentials into model context.
        error = timedOut
          ? "WHOOP step refresh timed out. Returned saved data, which may be stale."
          : err instanceof WhoopAuthError
            ? "Reconnect Whoop in Settings to refresh native steps."
            : "Could not refresh Whoop steps. Returned rows are saved data; freshness is uncertain. Try a shorter range or retry later.";
      } finally {
        deadline.cleanup();
      }
    }
  }

  return {
    rows,
    _meta: {
      source,
      refresh,
      error,
      steps_stale: stepsStale,
      last_available_date: rows.at(-1)?.date ?? null,
      time_basis: source === "whoop" ? "physiological_cycle" : "calendar_day",
      note: source === "whoop"
        ? "WHOOP-native steps per physiological cycle, labeled by local cycle creation day (start day if unavailable). These are not midnight-to-midnight totals. Preserve separate cycles sharing a label; exclude open cycles from completed-cycle baselines. Missing/null counts are unavailable, not zero. Never combine with Apple Health totals."
        : "Apple Health calendar-day totals uploaded by Coach iOS. This query does not refresh the phone's HealthKit data.",
    },
  };
}
