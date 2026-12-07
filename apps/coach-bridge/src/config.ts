import { randomBytes } from "node:crypto";
import {
  accessSync,
  chmodSync,
  constants,
  existsSync,
  mkdirSync,
  readFileSync,
  renameSync,
  statSync,
  writeFileSync,
} from "node:fs";
import { homedir } from "node:os";
import { delimiter, join, resolve } from "node:path";

export const BRIDGE_VERSION = "0.1.0";

export interface BridgeConfig {
  port: number;
  host: string;
  labServerUrl: string;
  /** Directory holding config.json, threads.json, claude/ and work/. */
  home: string;
  /** Used as CLAUDE_CONFIG_DIR for every Claude child process. */
  claudeConfigDir: string;
  /** Empty working directory for the agent. */
  workDir: string;
  claudeBin: string;
  /** Optional model override; undefined means the CLI default. */
  model: string | undefined;
  pairingKey: string;
}

export function expandHome(path: string): string {
  if (path === "~") return homedir();
  if (path.startsWith("~/")) return join(homedir(), path.slice(2));
  return path;
}

function parsePort(raw: string | undefined, fallback: number): number {
  if (raw === undefined || raw.trim() === "") return fallback;
  const port = Number(raw);
  if (!Number.isInteger(port) || port < 1 || port > 65535) {
    throw new Error(`PORT must be an integer between 1 and 65535 (got "${raw}")`);
  }
  return port;
}

/** Resolve a bare command name on PATH; names containing a slash are used as given. */
export function resolveBinary(name: string, env: NodeJS.ProcessEnv): string {
  if (name.includes("/")) return resolve(expandHome(name));
  for (const dir of (env.PATH ?? "").split(delimiter)) {
    if (!dir) continue;
    const candidate = join(dir, name);
    try {
      accessSync(candidate, constants.X_OK);
      if (statSync(candidate).isFile()) return candidate;
    } catch {
      // keep looking
    }
  }
  return name;
}

export function bridgeHome(env: NodeJS.ProcessEnv): string {
  return resolve(expandHome(env.COACH_BRIDGE_HOME?.trim() || join(homedir(), ".coach-bridge")));
}

function writePrivateFile(path: string, contents: string): void {
  const tmp = `${path}.${process.pid}.tmp`;
  writeFileSync(tmp, contents, { mode: 0o600 });
  chmodSync(tmp, 0o600);
  renameSync(tmp, path);
}

/** Read the pairing key from config.json, generating it (mode 0600) on first use. */
export function loadOrCreatePairingKey(home: string): string {
  const path = join(home, "config.json");
  if (existsSync(path)) {
    const parsed = JSON.parse(readFileSync(path, "utf8")) as { pairingKey?: unknown };
    if (typeof parsed.pairingKey === "string" && parsed.pairingKey.length >= 32) {
      chmodSync(path, 0o600);
      return parsed.pairingKey;
    }
  }
  const pairingKey = randomBytes(32).toString("base64url");
  writePrivateFile(path, `${JSON.stringify({ pairingKey }, null, 2)}\n`);
  return pairingKey;
}

export function ensureHome(home: string): { claudeConfigDir: string; workDir: string } {
  const claudeConfigDir = join(home, "claude");
  const workDir = join(home, "work");
  for (const dir of [home, claudeConfigDir, workDir]) {
    mkdirSync(dir, { recursive: true, mode: 0o700 });
  }
  return { claudeConfigDir, workDir };
}

export function loadConfig(env: NodeJS.ProcessEnv = process.env): BridgeConfig {
  const home = bridgeHome(env);
  const { claudeConfigDir, workDir } = ensureHome(home);
  return {
    port: parsePort(env.PORT, 3791),
    host: env.HOST?.trim() || "127.0.0.1",
    labServerUrl: (env.LAB_SERVER_URL?.trim() || "http://127.0.0.1:3790").replace(/\/+$/, ""),
    home,
    claudeConfigDir,
    workDir,
    claudeBin: resolveBinary(env.CLAUDE_BIN?.trim() || "claude", env),
    model: env.CLAUDE_MODEL?.trim() || undefined,
    pairingKey: loadOrCreatePairingKey(home),
  };
}

/** Write the pairing key to a fresh 0600 file under the bridge home; returns its path. */
export function writePairingKeyFile(home: string, pairingKey: string): string {
  const path = join(home, "pairing-key.txt");
  writePrivateFile(path, `${pairingKey}\n`);
  return path;
}
