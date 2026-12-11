import { headers } from "next/headers";
import CoachWorkspace from "@/components/coach/CoachWorkspace";
import "@/styles/coach.css";
import {
  getChatThreadById,
  getChatThreadContext,
  getChatThreadMessages,
  getChatThreads,
  getUserSettings,
} from "@/lib/db";
import { requireAuthOrSignin } from "@/lib/auth";
import {
  modelPrefForSelection,
  resolveCoachProvider,
  resolveCoachEffort,
} from "@/lib/coach/provider";

export const dynamic = "force-dynamic";

function parseThreadId(value: string | string[] | undefined): number | null {
  if (value === undefined) return null;
  const candidate = Array.isArray(value) ? value[0] : value;
  const parsed = Number(candidate);
  return Number.isInteger(parsed) && parsed > 0 ? parsed : null;
}

export default async function CoachPage({
  searchParams,
}: {
  searchParams: Promise<{ thread?: string | string[] }>;
}) {
  const headerList = await headers();
  const { user } = await requireAuthOrSignin(new Request("http://localhost", { headers: headerList }));
  const { thread } = await searchParams;
  const requestedThreadId = parseThreadId(thread);

  // Coach opens on a blank new chat, as the app does; `?thread=N` opens that
  // conversation. A missing or foreign id opens a blank chat too (the client
  // corrects the address bar). Nothing is created here: the first question of
  // a new chat makes its thread.
  const activeThread =
    requestedThreadId != null ? getChatThreadById(user.id, requestedThreadId) : null;

  // Switching threads after this is client-side, so there is no
  // `key={thread.id}` remount.
  const threads = getChatThreads(user.id);
  const messages = activeThread ? getChatThreadMessages(user.id, activeThread.id) : [];
  const initialContext = activeThread ? getChatThreadContext(user.id, activeThread.id) : null;
  const initialModelPref = modelPrefForSelection(
    resolveCoachProvider(user.id),
  );
  const initialCoachEffort = resolveCoachEffort(user.id);
  const settings = getUserSettings(user.id);
  const initialCursorModelParams = settings?.cursor_model_params ?? {};
  // The same order Today uses: the saved zone, then the account's.
  const timeZone = settings?.tz ?? settings?.timezone ?? undefined;

  return (
    <CoachWorkspace
      initialThreadId={activeThread?.id ?? null}
      initialThreads={threads}
      initialMessages={messages}
      initialContext={initialContext}
      initialModelPref={initialModelPref}
      initialCoachEffort={initialCoachEffort}
      initialCursorModelParams={initialCursorModelParams}
      timeZone={timeZone}
    />
  );
}
