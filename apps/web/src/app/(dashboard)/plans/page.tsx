import { headers } from "next/headers";
import { redirect } from "next/navigation";
import { getUserSettings } from "@/lib/db";
import { requireAuthOrSignin } from "@/lib/auth";
import { loadPlansPage } from "@/lib/plans/page-data";
import PlansScreen from "@/components/plans/PlansScreen";
import PlanDetailScreen from "@/components/plans/PlanDetailScreen";

export const dynamic = "force-dynamic";

export default async function PlansPage({ searchParams }: { searchParams: Promise<{ plan?: string | string[] }> }) {
  const headerList = await headers();
  const { user } = await requireAuthOrSignin(new Request("http://localhost", { headers: headerList }));

  // Onboarding gate — same contract as the overview page. redirect() throws
  // NEXT_REDIRECT; keep it out of any try/catch.
  const userSettings = getUserSettings(user.id);
  if (userSettings === null || userSettings.onboarded_at === null) {
    redirect("/welcome");
  }

  // One read of everything the page stands on, every query scoped to this user.
  const data = loadPlansPage(user.id, userSettings);

  const { plan: planParam } = await searchParams;
  const requested = Number(Array.isArray(planParam) ? planParam[0] : planParam);
  // The lookup is inside the user's own plans: another user's id is just not found.
  const plan = Number.isInteger(requested) ? data.plans.find((p) => p.id === requested) : undefined;

  if (plan) {
    return <PlanDetailScreen plan={plan} buildContext={data.buildContext} distanceUnit={data.distanceUnit} today={data.today} />;
  }
  return <PlansScreen data={data} />;
}
