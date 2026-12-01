import { headers } from "next/headers";
import { notFound } from "next/navigation";
import TrainingLoadView from "@/components/load/TrainingLoadView";
import { requireAuthOrSignin } from "@/lib/auth";
import { isTrainingLoadEnabled } from "@/lib/training-load-flag";
import { loadSummaryForUser } from "@/lib/training-load-summary";

export const dynamic = "force-dynamic";

export default async function TrainingLoadPage() {
  // Gate first: with TRAINING_LOAD unset this route does no auth or DB work.
  if (!isTrainingLoadEnabled()) notFound();

  const headerList = await headers();
  const { user } = await requireAuthOrSignin(
    new Request("http://localhost", { headers: headerList }),
  );
  const summary = loadSummaryForUser(user.id);

  return <TrainingLoadView summary={summary} />;
}
