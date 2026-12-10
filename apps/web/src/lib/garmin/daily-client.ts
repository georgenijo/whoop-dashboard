import "server-only";
import { GARMIN_API_BASE, GarminApiError } from "./client";

// Daily wellness endpoints of Garmin's official Personal API. Each wrapper only
// fetches and returns the decoded JSON (null for a 204 "nothing recorded"); the
// shapes are parsed in daily.ts. Range limits observed against the live API:
// sleep summaries and body battery accept at most 31 days, daily summaries and
// HRV summaries at least 90; a longer span answers 400.

const SLEEP_SUMMARIES_PATH = "/sleep-service/sleep/dailySleepSummariesByDate";
const HRV_SUMMARIES_PATH = "/hrv-service/hrv/daily";
const DAILY_SUMMARIES_PATH = "/usersummary-service/v2/dailysummaries";
const BODY_BATTERY_PATH = "/wellness-service/wellness/bodyBattery/reports/daily";

/** Longest span (days, inclusive) one request of each kind may cover. */
export const GARMIN_SLEEP_WINDOW_DAYS = 31;
export const GARMIN_BODY_BATTERY_WINDOW_DAYS = 31;
export const GARMIN_DAILY_SUMMARIES_WINDOW_DAYS = 90;
export const GARMIN_HRV_WINDOW_DAYS = 90;

const DATE_RE = /^\d{4}-\d{2}-\d{2}$/;

async function getJson(
  accessToken: string,
  pathAndQuery: string,
  label: string,
  fetchImpl: typeof fetch,
): Promise<unknown | null> {
  const res = await fetchImpl(`${GARMIN_API_BASE}${pathAndQuery}`, {
    headers: { Authorization: `Bearer ${accessToken}`, Accept: "application/json" },
    cache: "no-store",
    signal: AbortSignal.timeout(30_000),
  });
  if (!res.ok) {
    throw new GarminApiError(`Garmin ${label} failed (HTTP ${res.status})`, res.status);
  }
  if (res.status === 204) return null;
  const text = await res.text();
  if (!text.trim()) return null;
  try {
    return JSON.parse(text) as unknown;
  } catch {
    throw new GarminApiError(`Garmin ${label} was not JSON`);
  }
}

function assertDates(from: string, to: string): void {
  // Both land in the query string: accept only the exact shape.
  if (!DATE_RE.test(from) || !DATE_RE.test(to)) {
    throw new GarminApiError("Garmin dates must be YYYY-MM-DD");
  }
}

/** Nightly sleep (stages, score, need) for `[from, to]`, at most 31 days. */
export function fetchSleepSummaries(
  accessToken: string,
  from: string,
  to: string,
  fetchImpl: typeof fetch = fetch,
): Promise<unknown | null> {
  assertDates(from, to);
  return getJson(accessToken, `${SLEEP_SUMMARIES_PATH}?startDate=${from}&endDate=${to}`, "sleep", fetchImpl);
}

/** Overnight HRV summaries for `[from, to]`, at most 90 days. */
export function fetchHrvSummaries(
  accessToken: string,
  from: string,
  to: string,
  fetchImpl: typeof fetch = fetch,
): Promise<unknown | null> {
  assertDates(from, to);
  return getJson(accessToken, `${HRV_SUMMARIES_PATH}/${from}/${to}`, "HRV", fetchImpl);
}

/** Per-day wellness summaries (resting HR, calories, stress, steps) for `[from, to]`, at most 90 days. */
export function fetchDailySummaries(
  accessToken: string,
  from: string,
  to: string,
  fetchImpl: typeof fetch = fetch,
): Promise<unknown | null> {
  assertDates(from, to);
  return getJson(
    accessToken,
    `${DAILY_SUMMARIES_PATH}?startDate=${from}&endDate=${to}`,
    "daily summaries",
    fetchImpl,
  );
}

/** Body Battery reports with their timestamped samples for `[from, to]`, at most 31 days. */
export function fetchBodyBattery(
  accessToken: string,
  from: string,
  to: string,
  fetchImpl: typeof fetch = fetch,
): Promise<unknown | null> {
  assertDates(from, to);
  return getJson(
    accessToken,
    `${BODY_BATTERY_PATH}?startDate=${from}&endDate=${to}`,
    "body battery",
    fetchImpl,
  );
}
