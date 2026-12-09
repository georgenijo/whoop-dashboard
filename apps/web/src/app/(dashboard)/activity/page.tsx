import { headers } from "next/headers";
import ActivityScreen from "@/components/activity/ActivityScreen";
import { loadActivityPage } from "@/lib/activity/server";
import { requireAuthOrSignin } from "@/lib/auth";

export const dynamic = "force-dynamic";

/**
 * Activity: one training log by calendar week (Monday to Sunday), with a
 * running-distance landform. It replaces the Workouts table, Weekly, Training
 * load, Stats and Records pages (see docs/decisions/DECISIONS.md, 2026-12-09).
 */
export default async function ActivityPage({
  searchParams,
}: {
  // Next.js 16.2.4: searchParams is async (a Promise) — await before use.
  searchParams: Promise<{ lens?: string | string[]; weeks?: string | string[] }>;
}) {
  const headerList = await headers();
  const { user } = await requireAuthOrSignin(new Request("http://localhost", { headers: headerList }));
  const params = await searchParams;
  return <ActivityScreen data={loadActivityPage(user, params)} />;
}
