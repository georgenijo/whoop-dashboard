import { execFile } from "node:child_process";
import type { BridgeConfig } from "./config.ts";
import { buildClaudeEnv } from "./env.ts";

export interface ClaudeStatus {
  loggedIn: boolean;
  authMethod: string | null;
  subscriptionType: string | null;
  /** Present only when `claude` could not be run at all. */
  error?: "claude_not_found" | "claude_status_failed";
}

function nonEmptyString(value: unknown): string | null {
  return typeof value === "string" && value.trim() !== "" && value !== "none" ? value : null;
}

/** Parses the JSON that `claude auth status` prints (logged in or out). */
export function parseClaudeStatus(stdout: string): ClaudeStatus {
  const start = stdout.indexOf("{");
  const end = stdout.lastIndexOf("}");
  if (start < 0 || end < start) return { loggedIn: false, authMethod: null, subscriptionType: null, error: "claude_status_failed" };
  let parsed: Record<string, unknown>;
  try {
    parsed = JSON.parse(stdout.slice(start, end + 1)) as Record<string, unknown>;
  } catch {
    return { loggedIn: false, authMethod: null, subscriptionType: null, error: "claude_status_failed" };
  }
  const loggedIn = parsed.loggedIn === true;
  return {
    loggedIn,
    authMethod: loggedIn ? nonEmptyString(parsed.authMethod) : null,
    subscriptionType: loggedIn ? nonEmptyString(parsed.subscriptionType) : null,
  };
}

export type ClaudeStatusFn = () => Promise<ClaudeStatus>;

/** Runs `claude auth status` with the bridge's CLAUDE_CONFIG_DIR and scrubbed environment. */
export function createClaudeStatusFn(
  config: Pick<BridgeConfig, "claudeBin" | "claudeConfigDir" | "workDir">,
  parentEnv: NodeJS.ProcessEnv = process.env,
): ClaudeStatusFn {
  return () =>
    new Promise((resolve) => {
      execFile(
        config.claudeBin,
        ["auth", "status"],
        {
          env: buildClaudeEnv(parentEnv, config.claudeConfigDir),
          cwd: config.workDir,
          timeout: 15_000,
          maxBuffer: 256 * 1024,
        },
        (error, stdout) => {
          // `claude auth status` exits non-zero when logged out but still prints JSON.
          if (stdout && stdout.includes("{")) {
            resolve(parseClaudeStatus(stdout));
            return;
          }
          const missing = (error as NodeJS.ErrnoException | null)?.code === "ENOENT";
          resolve({
            loggedIn: false,
            authMethod: null,
            subscriptionType: null,
            error: missing ? "claude_not_found" : "claude_status_failed",
          });
        },
      );
    });
}
