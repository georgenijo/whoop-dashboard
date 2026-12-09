import { headers } from "next/headers";
import { notFound } from "next/navigation";
import MetricHistoryScreen from "@/components/activity/MetricHistoryScreen";
import { isMetricKind, parseWindow } from "@/lib/activity/metric-history";
import { loadMetricPage } from "@/lib/activity/server";
import { requireAuthOrSignin } from "@/lib/auth";

export const dynamic = "force-dynamic";

/**
 * Metric history for recovery, sleep, strain, steps, HRV and resting heart
 * rate: one template. The average is the figure, the days are the landform,
 * the best and lowest days and the related vitals are rows.
 */
export default async function MetricHistoryPage({
  params,
  searchParams,
}: {
  // Next.js 16.2.4: params and searchParams are async (Promises) — await before use.
  params: Promise<{ metric: string }>;
  searchParams: Promise<{ range?: string | string[] }>;
}) {
  const headerList = await headers();
  const { user } = await requireAuthOrSignin(new Request("http://localhost", { headers: headerList }));
  const { metric } = await params;
  if (!isMetricKind(metric)) notFound();
  const { range } = await searchParams;
  return <MetricHistoryScreen data={loadMetricPage(user, metric, parseWindow(range))} />;
}
