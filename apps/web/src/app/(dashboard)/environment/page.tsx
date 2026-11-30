import { headers } from "next/headers";
import { notFound } from "next/navigation";
import { after } from "next/server";
import EnvironmentView from "@/components/environment/EnvironmentView";
import { requireAuthOrSignin } from "@/lib/auth";
import {
  getEarliestRecoveryDate,
  getEnvironmentRange,
  getRecoveryRange,
  getSleepRange,
} from "@/lib/db";
import {
  computeEnvironment,
  environmentWindowStart,
  parseEnvironmentWindow,
} from "@/lib/analytics/environment";
import { NORWOOD_MA } from "@/lib/environment/open-meteo";
import {
  backfillStartFor,
  hasBackfillGap,
  isRefreshDue,
  locationToday,
  readRefreshState,
  refreshEnvironmentInBackground,
} from "@/lib/environment/refresh";
import { isEnvironmentPageEnabled } from "@/lib/environment-flag";
import { shiftDate } from "@/lib/range";

export const dynamic = "force-dynamic";

export default async function EnvironmentPage({
  searchParams,
}: {
  searchParams: Promise<{ window?: string }>;
}) {
  // Gate first: with ENVIRONMENT_PAGE unset this route does no auth, DB or
  // network work.
  if (!isEnvironmentPageEnabled()) notFound();

  const headerList = await headers();
  const { user } = await requireAuthOrSignin(
    new Request("http://localhost", { headers: headerList }),
  );
  const loc = NORWOOD_MA;
  const now = new Date();
  // Weather days are calendar days at the location, so "today" is too.
  const today = locationToday(loc, now);
  // The cache starts one day before the first Whoop day so that day can
  // pair with its prior-day exposures; the displayed window starts on it.
  const backfillStart = backfillStartFor(getEarliestRecoveryDate(user.id), today);
  const window = parseEnvironmentWindow((await searchParams).window);
  const start = environmentWindowStart(window, today, shiftDate(backfillStart, 1));

  // One read of the location-keyed cache covers both the backfill-gap check
  // and the window (plus the day before it, for prior-day pairing).
  const cached = getEnvironmentRange(loc.key, backfillStart, today);
  const refreshState = readRefreshState(loc);
  const refreshing = isRefreshDue(refreshState, now, hasBackfillGap(cached, backfillStart, today));
  // Never block the page on Open-Meteo: refresh after the response is sent.
  if (refreshing) after(() => refreshEnvironmentInBackground({ loc, backfillStart }));

  const result = computeEnvironment({
    start,
    end: today,
    environment: cached,
    // User-scoped (forUser) reads; sleep is non-nap, one row per wake day.
    recovery: getRecoveryRange(user.id, start, today),
    sleep: getSleepRange(user.id, start, today),
  });

  return (
    <EnvironmentView
      result={result}
      window={window}
      locationName={loc.name}
      refreshState={refreshState}
      refreshing={refreshing}
      now={now}
    />
  );
}
