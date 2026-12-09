import { execFile } from "node:child_process";
import { randomUUID } from "node:crypto";
import { chmodSync, mkdtempSync, rmSync, statSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { promisify } from "node:util";
import { expect, it } from "vitest";
import {
  exportedRegistrationSchema, readProtectedJson, serverCredentialsSchema, writeProtectedJson,
} from "../src/lib/coach/chatgpt-credentials";
import { CHATGPT_ISSUER, hostId } from "../src/lib/coach/chatgpt-oauth";

const run = promisify(execFile);

it("imports a protected grant without copying the Mac host ID and exports only registration metadata", async () => {
  const directory = mkdtempSync(join(tmpdir(), "whoop-chatgpt-setup-"));
  try {
    const server = join(directory, "credentials.json");
    const incoming = join(directory, "incoming.json");
    const exported = join(directory, "registration.json");
    const ownerAppleSub = "apple-admin-fixture";
    const command = (...args: string[]) => run(process.execPath, ["--import", "tsx", "scripts/chatgpt-setup.ts", ...args], {
      env: { ...process.env, ADMIN_APPLE_SUB: ownerAppleSub }, timeout: 5_000,
    });
    const registration = { issuer: CHATGPT_ISSUER, subject: "account-fixture", clientId: "oaiapp_fixture" };
    const macFile = {
      version: 1, registration, authorizedAt: Date.now(), hostId: `urn:uuid:${randomUUID()}`,
      grant: {
        idToken: "secret-id-fixture", accessToken: "secret-access-fixture", refreshToken: "secret-refresh-fixture",
        expiresAt: Date.now() + 60_000, scopes: ["chatgpt.tokens.use.direct"],
      },
    };
    writeProtectedJson(incoming, macFile);
    await command("init-server", server);
    const serverHost = readProtectedJson(`${server}.host-id`, hostId);
    expect(serverHost).toMatch(/^urn:uuid:/);
    expect(serverHost).not.toBe(macFile.hostId);
    await command("init-server", server);
    expect(readProtectedJson(`${server}.host-id`, hostId)).toBe(serverHost);

    chmodSync(incoming, 0o644);
    await expect(command("import", server, incoming)).rejects.toMatchObject({ stderr: expect.stringContaining("0600") });
    chmodSync(incoming, 0o600);
    const result = await command("import", server, incoming);
    expect(result.stdout + result.stderr).not.toContain("secret-");
    expect(statSync(server).mode & 0o777).toBe(0o600);
    expect(readProtectedJson(server, serverCredentialsSchema)).toEqual({
      version: 1, registration, authorizedAt: macFile.authorizedAt, ownerAppleSub, grant: macFile.grant,
    });
    await expect(command("import", server, incoming)).rejects.toMatchObject({ stderr: expect.stringContaining("already been superseded") });
    await command("export-registration", server, exported);
    expect(readProtectedJson(exported, exportedRegistrationSchema)).toEqual({ registration, hostId: serverHost });
    expect(readProtectedJson(`${server}.host-id`, hostId)).toBe(serverHost);

    writeProtectedJson(incoming, { ...macFile, authorizedAt: macFile.authorizedAt + 1 });
    await expect(command("import", server, incoming)).rejects.toMatchObject({ stderr: expect.stringContaining("exported server registration") });
    writeProtectedJson(incoming, { ...macFile, hostId: serverHost, authorizedAt: macFile.authorizedAt + 1 });
    await command("import", server, incoming);
    expect(readProtectedJson(server, serverCredentialsSchema)?.authorizedAt).toBe(macFile.authorizedAt + 1);
  } finally {
    rmSync(directory, { recursive: true, force: true });
  }
}, 15_000);
