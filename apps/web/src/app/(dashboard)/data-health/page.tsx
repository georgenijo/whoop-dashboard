import { headers } from "next/headers";
import { notFound } from "next/navigation";
import DataHealthView from "@/components/data-health/DataHealthView";
import { parseWindow } from "@/lib/analytics/dataHealth";
import { requireAuthOrSignin } from "@/lib/auth";
import { isDataHealthEnabled } from "@/lib/data-health-flag";
import { loadDataHealthSummary } from "@/lib/data-health-summary";

export const dynamic = "force-dynamic";

export default async function DataHealthPage({
  searchParams,
}: {
  searchParams: Promise<Record<string, string | string[] | undefined>>;
}) {
  // Gate first: with DATA_HEALTH unset this route does no auth or DB work.
  if (!isDataHealthEnabled()) notFound();

  const headerList = await headers();
  const { user } = await requireAuthOrSignin(
    new Request("http://localhost", { headers: headerList }),
  );
  const window = parseWindow((await searchParams)?.window);
  // Every read is scoped to this user through `forUser` / `WHERE user_id = ?`.
  const { summary, tz } = loadDataHealthSummary(user.id, window);

  return <DataHealthView summary={summary} tz={tz} />;
}
