import { execFile } from "node:child_process";
import { chmodSync, linkSync, mkdtempSync, rmSync, statSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { promisify } from "node:util";
import { afterEach, beforeEach, expect, it, vi } from "vitest";
import { closeConnections, openWrite } from "../db/connection";
import { chatGptConfiguredForUser, getChatGptAccessToken } from "./chatgpt-auth";
import { readProtectedJson, serverCredentialsSchema, writeProtectedJson } from "./chatgpt-credentials";
import { CHATGPT_ISSUER } from "./chatgpt-oauth";

vi.mock("server-only", () => ({}));

const run = promisify(execFile);
const registration = { issuer: CHATGPT_ISSUER, subject: "fixture-chatgpt-subject", clientId: "oaiapp_fixture" } as const;
const scopes = ["openid", "offline_access", "resource.invoke", "chatgpt.tokens.use.direct"];
const ownerAppleSub = "fixture-apple-admin";
let dir: string;
let file: string;

function save(expiresAt = Date.now() + 3_600_000) {
  writeProtectedJson(file, {
    ownerAppleSub, version: 1, registration, authorizedAt: Date.now(),
    grant: { idToken: "fixture-id", accessToken: "fixture-access", refreshToken: "fixture-refresh", expiresAt, scopes },
  });
}

beforeEach(() => {
  dir = mkdtempSync(join(tmpdir(), "whoop-chatgpt-auth-"));
  file = join(dir, "credentials.json");
  const dbFile = join(dir, "whoop.sqlite");
  writeFileSync(dbFile, "");
  vi.stubEnv("WHOOP_DB_PATH", dbFile);
  vi.stubEnv("COACH_CHATGPT_CREDENTIALS_FILE", file);
  vi.stubEnv("ADMIN_APPLE_SUB", ownerAppleSub);
  const db = openWrite();
  if (!db) throw new Error("Fixture database could not be opened.");
  db.prepare("UPDATE users SET apple_sub = ? WHERE id = 1").run(ownerAppleSub);
  db.prepare("INSERT INTO users (id, apple_sub) VALUES (2, ?)").run("fixture-other-user");
});

afterEach(() => {
  closeConnections();
  vi.unstubAllEnvs();
  vi.unstubAllGlobals();
  rmSync(dir, { recursive: true, force: true });
});

it("requires both the authenticated Apple admin and the credential's bound owner", async () => {
  save();
  const network = vi.fn();
  vi.stubGlobal("fetch", network);
  expect(chatGptConfiguredForUser(1)).toBe(true);
  await expect(getChatGptAccessToken(1)).resolves.toBe("fixture-access");
  for (const user of [2, 3, 1.5]) {
    expect(chatGptConfiguredForUser(user)).toBe(false);
    await expect(getChatGptAccessToken(user)).rejects.toMatchObject({ reason: "not_configured" });
  }
  vi.stubEnv("ADMIN_APPLE_SUB", "fixture-other-user");
  expect(chatGptConfiguredForUser(2)).toBe(false);
  await expect(getChatGptAccessToken(2)).rejects.toMatchObject({ reason: "not_configured" });
  vi.stubEnv("ADMIN_APPLE_SUB", "");
  await expect(getChatGptAccessToken(1)).rejects.toMatchObject({ reason: "not_configured" });
  expect(network).not.toHaveBeenCalled();
});

it("rejects relative credential paths, unsafe permissions, and linked files", async () => {
  save();
  expect(statSync(file).mode & 0o777).toBe(0o600);
  vi.stubEnv("COACH_CHATGPT_CREDENTIALS_FILE", "credentials.json");
  await expect(getChatGptAccessToken(1)).rejects.toMatchObject({ reason: "not_configured" });
  vi.stubEnv("COACH_CHATGPT_CREDENTIALS_FILE", file);
  chmodSync(file, 0o644);
  expect(chatGptConfiguredForUser(1)).toBe(false);
  await expect(getChatGptAccessToken(1)).rejects.toMatchObject({ reason: "unavailable" });
  chmodSync(file, 0o600);
  const symlink = join(dir, "symlink.json");
  symlinkSync(file, symlink);
  vi.stubEnv("COACH_CHATGPT_CREDENTIALS_FILE", symlink);
  expect(chatGptConfiguredForUser(1)).toBe(false);
  vi.stubEnv("COACH_CHATGPT_CREDENTIALS_FILE", file);
  linkSync(file, join(dir, "hard-link.json"));
  expect(chatGptConfiguredForUser(1)).toBe(false);
  rmSync(join(dir, "hard-link.json"));
  chmodSync(dir, 0o755);
  expect(chatGptConfiguredForUser(1)).toBe(false);
});

it("serializes rotation, rereads after taking the lock, and persists the replacement token pair", async () => {
  save(Date.now() - 1);
  const network = vi.fn(async () => Response.json({
    access_token: "next-access", refresh_token: "next-refresh", token_type: "bearer", expires_in: 3600,
  }));
  vi.stubGlobal("fetch", network);
  await expect(Promise.all(Array.from({ length: 4 }, () => getChatGptAccessToken(1))))
    .resolves.toEqual(Array(4).fill("next-access"));
  expect(network).toHaveBeenCalledTimes(1);
  expect(network).toHaveBeenCalledWith(`${CHATGPT_ISSUER}/api/accounts/oauth/token`, expect.objectContaining({
    method: "POST", redirect: "error", body: new URLSearchParams({
      grant_type: "refresh_token", client_id: registration.clientId, refresh_token: "fixture-refresh",
      resource: "https://api.openai.com/v1",
    }),
  }));
  expect(readProtectedJson(file, serverCredentialsSchema)).toMatchObject({
    ownerAppleSub, registration, grant: { accessToken: "next-access", refreshToken: "next-refresh", scopes },
  });
});

it("serializes rotating refreshes across separate Node processes", async () => {
  save(Date.now() - 1);
  const script = `
    const { openSync, closeSync } = require('node:fs');
    const { setTimeout } = require('node:timers/promises');
    const { getChatGptAccessToken } = require('./src/lib/coach/chatgpt-auth.ts');
    global.fetch = async () => {
      closeSync(openSync(process.env.CHATGPT_TEST_REFRESH_MARKER, 'wx', 0o600));
      await setTimeout(450);
      return Response.json({ access_token: 'cross-process-access', refresh_token: 'cross-process-refresh', token_type: 'Bearer', expires_in: 3600 });
    };
    getChatGptAccessToken(1).then((token) => {
      if (token !== 'cross-process-access') process.exitCode = 1;
    }, () => { process.exitCode = 1; });
  `;
  const child = () => run(process.execPath, ["--conditions=react-server", "--import", "tsx", "--eval", script], {
    env: { ...process.env, CHATGPT_TEST_REFRESH_MARKER: join(dir, "refresh-marker") }, timeout: 10_000,
  });
  await Promise.all([child(), child()]);
  expect(readProtectedJson(file, serverCredentialsSchema)?.grant?.refreshToken).toBe("cross-process-refresh");
}, 12_000);

it("keeps credentials on temporary failures and clears only the unusable grant on terminal rotation failure", async () => {
  save(Date.now() - 1);
  const network = vi.fn()
    .mockResolvedValueOnce(Response.json({ error: "invalid_grant", error_description: "fixture-secret" }, { status: 503 }))
    .mockResolvedValueOnce(Response.json({ error: "refresh_token_reused", error_description: "fixture-secret" }, { status: 400 }));
  vi.stubGlobal("fetch", network);
  await expect(getChatGptAccessToken(1)).rejects.toMatchObject({
    reason: "unavailable", message: "ChatGPT plan access is temporarily unavailable.",
  });
  expect(readProtectedJson(file, serverCredentialsSchema)?.grant?.refreshToken).toBe("fixture-refresh");
  await expect(getChatGptAccessToken(1)).rejects.toMatchObject({
    reason: "reauthorization_required", message: "ChatGPT plan access requires authorization again.",
  });
  expect(readProtectedJson(file, serverCredentialsSchema)).toMatchObject({ registration, grant: null });
  expect(chatGptConfiguredForUser(1)).toBe(true);
  await expect(getChatGptAccessToken(1)).rejects.toMatchObject({ reason: "reauthorization_required" });
  expect(network).toHaveBeenCalledTimes(2);
});

it("never returns an access token after OpenAI removes the direct plan scope", async () => {
  save(Date.now() - 1);
  const network = vi.fn(async () => Response.json({
    access_token: "identity-only", refresh_token: "replacement-refresh", token_type: "Bearer", expires_in: 3600,
    scope: "openid offline_access resource.invoke",
  }));
  vi.stubGlobal("fetch", network);
  await expect(getChatGptAccessToken(1)).rejects.toMatchObject({ reason: "reauthorization_required" });
  await expect(getChatGptAccessToken(1)).rejects.toMatchObject({ reason: "reauthorization_required" });
  expect(network).toHaveBeenCalledTimes(1);
});
