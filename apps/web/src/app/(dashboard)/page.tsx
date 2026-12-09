import { headers } from "next/headers";
import { redirect } from "next/navigation";
import { Suspense, type ReactNode } from "react";
import TzBackfill from "@/components/onboarding/TzBackfill";
import TodayNudge from "@/components/today/TodayNudge";
import TodayScreen, { TodayFallback } from "@/components/today/TodayScreen";
import { todayInTz } from "@/lib/analytics/dayDetail";
import { requireAuthOrSignin } from "@/lib/auth";
import { getUserSettings } from "@/lib/db";
import { getIntegrationStatus } from "@/lib/db/integrations";
import { isDayDetailEnabled } from "@/lib/day-detail-flag";
import { loadTodayPage } from "@/lib/today-page";

export const dynamic = "force-dynamic";

/**
 * Today: the user's current local day, in the Coach design system. Every
 * figure comes from their own data (`loadTodayPage`), and the page says so
 * when today's reading has not arrived instead of showing an older day as today.
 */
export default async function TodayPage() {
  const headerList = await headers();
  const { user } = await requireAuthOrSignin(
    new Request("http://localhost", { headers: headerList }),
  );

  // First-time visitors land on /welcome. `onboarded_at` is the set-once
  // stamp; anything other than a non-null value sends the user through the
  // wizard. redirect() throws NEXT_REDIRECT, so it must stay outside any try/catch.
  const settings = getUserSettings(user.id);
  if (settings === null || settings.onboarded_at === null) {
    redirect("/welcome");
  }

  // Three states for the Whoop nudge: no integration row (finish setup), a row
  // that needs re-authorising (reconnect), or neither (no line at all).
  const whoop = getIntegrationStatus(user.id, "whoop");
  // (With MULTI_DEVICE and no main device, Today shows its own "Choose your
  // main device" prompt instead, so the Whoop line would only repeat it.)
  const nudge = !whoop.exists ? (
    <TodayNudge href="/welcome?stage=connect" action="Connect Whoop">
      Finish setup to start syncing your data.
    </TodayNudge>
  ) : whoop.needs_reauth ? (
    <TodayNudge href="/settings" action="Reconnect">
      Your Whoop connection expired.
    </TodayNudge>
  ) : null;

  // Saved tz, then the account's, then UTC: the same order the activity log uses.
  const tz = settings.tz ?? settings.timezone ?? "UTC";

  return (
    <>
      <TzBackfill userId={user.id} />
      <Suspense fallback={<TodayFallback day={todayInTz(new Date(), tz)} />}>
        <TodayBody userId={user.id} tz={tz} distanceUnit={settings.distance_unit} nudge={nudge} />
      </Suspense>
    </>
  );
}

async function TodayBody({
  userId,
  tz,
  distanceUnit,
  nudge,
}: {
  userId: number;
  tz: string;
  distanceUnit: unknown;
  nudge: ReactNode;
}) {
  await yieldToStream();
  const data = loadTodayPage(userId, tz, distanceUnit);
  return <TodayScreen data={data} dayDetailEnabled={isDayDetailEnabled()} nudge={nudge} />;
}

// The SQLite driver is synchronous. Yield once before the reads so React can
// flush the surrounding Suspense fallback; without this boundary an `async`
// component with only synchronous work would block the whole stream.
function yieldToStream(): Promise<void> {
  return new Promise((resolve) => setImmediate(resolve));
}
