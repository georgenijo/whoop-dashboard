import "server-only";
import { serverFileConnectionStatus } from "@/lib/coach/chatgpt-auth";
import { appConnectionStatus } from "@/lib/coach/chatgpt-connections";

export type ChatGptConnectionPayload = {
  status: "connected" | "reauthorization_required" | "not_connected";
  /** "app": connected from Coach; "server": the operator's server-file setup. */
  source: "app" | "server" | null;
};

export function chatGptConnectionPayload(userId: number): ChatGptConnectionPayload {
  const app = appConnectionStatus(userId);
  if (app !== "none") return { status: app, source: "app" };
  const server = serverFileConnectionStatus(userId);
  if (server) return { status: server, source: "server" };
  return { status: "not_connected", source: null };
}

export const noStore = { "Cache-Control": "private, no-store" };
