import assert from "node:assert/strict";
import { chmodSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { describe, it } from "node:test";
import { createClaudeStatusFn, parseClaudeStatus } from "../src/claude-status.ts";

// Real `claude auth status` output when signed out (captured from claude 2.1.337).
const LOGGED_OUT = `{
  "loggedIn": false,
  "authMethod": "none",
  "apiProvider": "firstParty",
  "analyticsDisabled": false,
  "projectsDirectory": "/tmp/x/projects",
  "configDirectory": "/tmp/x",
  "loginExpiresAt": null,
  "consoleProfileSignInOffered": true
}
`;
// Logged-in output is not capturable here (no subscription on this machine); this fixture
// follows the documented field names.
const LOGGED_IN = `{"loggedIn":true,"authMethod":"claude.ai","apiProvider":"firstParty","subscriptionType":"max","email":"someone@example.com"}`;

describe("parseClaudeStatus", () => {
  it("parses logged-out output", () => {
    assert.deepEqual(parseClaudeStatus(LOGGED_OUT), { loggedIn: false, authMethod: null, subscriptionType: null });
  });

  it("parses logged-in output and never exposes the email", () => {
    const status = parseClaudeStatus(LOGGED_IN);
    assert.deepEqual(status, { loggedIn: true, authMethod: "claude.ai", subscriptionType: "max" });
    assert.ok(!JSON.stringify(status).includes("example.com"));
  });

  it("treats a logged-in session with no subscription type as null", () => {
    assert.deepEqual(parseClaudeStatus(`{"loggedIn":true,"authMethod":"api_key"}`), {
      loggedIn: true,
      authMethod: "api_key",
      subscriptionType: null,
    });
  });

  it("flags unparseable output without claiming a login", () => {
    for (const text of ["", "oops", "{not json}"]) {
      const status = parseClaudeStatus(text);
      assert.equal(status.loggedIn, false);
      assert.equal(status.error, "claude_status_failed");
    }
  });
});

describe("createClaudeStatusFn", () => {
  function fakeClaude(dir: string, exitCode: number, json: string): string {
    const bin = join(dir, "claude");
    writeFileSync(
      bin,
      `#!/bin/sh\nprintf '%s|%s|%s' "$CLAUDE_CONFIG_DIR" "\${ANTHROPIC_API_KEY-unset}" "$*" > "${dir}/seen.txt"\ncat <<'EOF'\n${json}\nEOF\nexit ${exitCode}\n`,
    );
    chmodSync(bin, 0o755);
    return bin;
  }

  it("runs `claude auth status` with the bridge config dir and a scrubbed env; non-zero exit still parses", async () => {
    const dir = mkdtempSync(join(tmpdir(), "bridge-status-"));
    try {
      const status = createClaudeStatusFn(
        { claudeBin: fakeClaude(dir, 1, LOGGED_OUT), claudeConfigDir: join(dir, "claude"), workDir: dir },
        { PATH: "/usr/bin:/bin", ANTHROPIC_API_KEY: "sk-leak" },
      );
      assert.deepEqual(await status(), { loggedIn: false, authMethod: null, subscriptionType: null });
      assert.equal(readFileSync(join(dir, "seen.txt"), "utf8"), `${join(dir, "claude")}|unset|auth status`);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  it("reports logged in", async () => {
    const dir = mkdtempSync(join(tmpdir(), "bridge-status-"));
    try {
      const status = createClaudeStatusFn(
        { claudeBin: fakeClaude(dir, 0, LOGGED_IN), claudeConfigDir: join(dir, "claude"), workDir: dir },
        { PATH: "/usr/bin:/bin" },
      );
      assert.deepEqual(await status(), { loggedIn: true, authMethod: "claude.ai", subscriptionType: "max" });
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  it("reports a missing claude binary", async () => {
    const status = createClaudeStatusFn(
      { claudeBin: "/nonexistent/claude", claudeConfigDir: "/tmp/x", workDir: tmpdir() },
      { PATH: "/usr/bin" },
    );
    assert.deepEqual(await status(), { loggedIn: false, authMethod: null, subscriptionType: null, error: "claude_not_found" });
  });
});
