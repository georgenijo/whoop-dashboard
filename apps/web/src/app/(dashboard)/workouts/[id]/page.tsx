import { headers } from "next/headers";
import { notFound } from "next/navigation";
import RunScreen from "@/components/activity/RunScreen";
import { loadRunPage } from "@/lib/activity/server";
import { requireAuthOrSignin } from "@/lib/auth";

export const dynamic = "force-dynamic";

/**
 * One session. A run leads with its route, colored by heart-rate zone; any
 * other session leads with its distance or time. Garmin parts (the route, the
 * heart-rate and elevation series, the laps) appear only with GARMIN=1 and a
 * linked activity, exactly as before.
 */
export default async function WorkoutDetailPage({
  params,
}: {
  // Next.js 16.2.4: dynamic route params are async (a Promise) — await before use.
  params: Promise<{ id: string }>;
}) {
  const headerList = await headers();
  const { user } = await requireAuthOrSignin(new Request("http://localhost", { headers: headerList }));
  const { id } = await params;
  // Unknown id, or a workout owned by another user: both 404 (the read is tenant-scoped).
  const page = loadRunPage(user, id);
  if (!page) notFound();
  return <RunScreen model={page.model} />;
}
