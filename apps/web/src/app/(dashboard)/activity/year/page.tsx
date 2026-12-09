import { headers } from "next/headers";
import YearScreen from "@/components/activity/YearScreen";
import { loadYearPage } from "@/lib/activity/server";
import { requireAuthOrSignin } from "@/lib/auth";

export const dynamic = "force-dynamic";

/** Year: sessions this year, records with their dates, and weekly sessions as ground. */
export default async function YearPage() {
  const headerList = await headers();
  const { user } = await requireAuthOrSignin(new Request("http://localhost", { headers: headerList }));
  return <YearScreen data={loadYearPage(user)} />;
}
