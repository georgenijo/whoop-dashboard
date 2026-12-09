import "server-only";
import { isAbsolute } from "node:path";
import { isAdminUser } from "../admin";
import { getUserById } from "../db/auth";
import { readProtectedJson, serverCredentialsSchema, withCredentialLock, writeProtectedJson } from "./chatgpt-credentials";
import { ChatGptOAuthError, hasPlanScope, refreshChatGptGrant, type ChatGptGrant } from "./chatgpt-oauth";

export class ChatGptAuthError extends Error {
  constructor(readonly reason: "not_configured" | "reauthorization_required" | "unavailable") {
    super({
      not_configured: "ChatGPT plan access is not configured for this user.",
      reauthorization_required: "ChatGPT plan access requires authorization again.",
      unavailable: "ChatGPT plan access is temporarily unavailable.",
    }[reason]);
    this.name = "ChatGptAuthError";
  }
}

function ownerForUser(userId: number): string | undefined {
  if (!Number.isSafeInteger(userId) || userId <= 0 || !process.env.ADMIN_APPLE_SUB?.trim()) return;
  const user = getUserById(userId);
  if (user && isAdminUser(user)) return user.apple_sub ?? undefined;
}

function configuredPath(): string | undefined {
  const path = process.env.COACH_CHATGPT_CREDENTIALS_FILE;
  return path && isAbsolute(path) ? path : undefined;
}

function account(path: string, owner: string) {
  const credentials = readProtectedJson(path, serverCredentialsSchema);
  if (!credentials || credentials.ownerAppleSub !== owner) throw new ChatGptAuthError("not_configured");
  return credentials;
}

function needsRefresh(grant: ChatGptGrant): boolean {
  return grant.expiresAt <= Date.now() + 60_000;
}

export function chatGptConfiguredForUser(userId: number): boolean {
  try {
    const path = configuredPath();
    const owner = path && ownerForUser(userId);
    return !!(path && owner && account(path, owner));
  } catch {
    return false;
  }
}

export async function getChatGptAccessToken(userId: number): Promise<string> {
  try {
    const path = configuredPath();
    const owner = path && ownerForUser(userId);
    if (!path || !owner) throw new ChatGptAuthError("not_configured");
    const { grant } = account(path, owner);
    if (!grant || !hasPlanScope(grant.scopes)) throw new ChatGptAuthError("reauthorization_required");
    if (!needsRefresh(grant)) return grant.accessToken;

    const accessToken = await withCredentialLock(path, async (target) => {
      if (ownerForUser(userId) !== owner) throw new ChatGptAuthError("not_configured");
      const credentials = account(target, owner);
      if (!credentials.grant || !hasPlanScope(credentials.grant.scopes)) {
        throw new ChatGptAuthError("reauthorization_required");
      }
      if (!needsRefresh(credentials.grant)) return credentials.grant.accessToken;
      let replacement: ChatGptGrant;
      try {
        replacement = await refreshChatGptGrant(credentials.registration, credentials.grant);
      } catch (error) {
        if (!(error instanceof ChatGptOAuthError) || error.reason !== "invalid_grant") throw error;
        writeProtectedJson(target, { ...credentials, grant: null });
        throw new ChatGptAuthError("reauthorization_required");
      }
      writeProtectedJson(target, { ...credentials, grant: replacement });
      if (!hasPlanScope(replacement.scopes)) throw new ChatGptAuthError("reauthorization_required");
      return replacement.accessToken;
    });
    if (ownerForUser(userId) !== owner) throw new ChatGptAuthError("not_configured");
    return accessToken;
  } catch (error) {
    if (error instanceof ChatGptAuthError) throw error;
    throw new ChatGptAuthError("unavailable");
  }
}
