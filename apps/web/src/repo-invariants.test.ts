// @vitest-environment node
import path from "node:path";
import { existsSync, readdirSync, readFileSync, statSync } from "node:fs";
import { describe, expect, it } from "vitest";

// Rules that used to live only as prose in CLAUDE.md / AGENTS.md / skills.
// Each one is checked here so an agent learns about it from a failing test
// instead of from instructions it may never read.

const WEB = path.resolve(__dirname, "..");
const ROOT = path.resolve(WEB, "../..");

function walk(dir: string, keep: (file: string) => boolean, out: string[] = []): string[] {
  if (!existsSync(dir)) return out;
  for (const entry of readdirSync(dir)) {
    if (entry === "node_modules" || entry === ".next" || entry === "dist" || entry === "venv") continue;
    const full = path.join(dir, entry);
    if (statSync(full).isDirectory()) walk(full, keep, out);
    else if (keep(full)) out.push(full);
  }
  return out;
}

const rel = (file: string) => path.relative(ROOT, file);
const isTest = (file: string) => /\.test\.tsx?$/.test(file);
const SOURCES = walk(path.join(WEB, "src"), (f) => /\.tsx?$/.test(f) && !isTest(f));

function stripComments(source: string): string {
  return source.replace(/\/\*[\s\S]*?\*\//g, "").replace(/(^|[^:"'`])\/\/.*$/gm, "$1");
}

function offenders(pattern: RegExp, allow: string[] = []): string[] {
  return SOURCES.filter((f) => !allow.includes(rel(f)))
    .filter((f) => pattern.test(stripComments(readFileSync(f, "utf8"))))
    .map(rel);
}

describe("source invariants", () => {
  it("Claude model IDs are single-sourced in model-defaults.ts", () => {
    expect(
      offenders(/["'`]claude-(opus|sonnet|haiku|fable)-\d/, [
        "apps/web/src/lib/coach/model-defaults.ts",
      ]),
      "Import the default from src/lib/coach/model-defaults.ts instead of hard-coding a model ID",
    ).toEqual([]);
  });

  it("Claude is called through @anthropic-ai/sdk, never raw HTTP", () => {
    expect(offenders(/api\.anthropic\.com/), "Use the Anthropic SDK client").toEqual([]);
  });

  it("nothing reads the legacy tokens.json at runtime", () => {
    expect(
      offenders(/["'`][^"'`]*tokens\.json["'`]/),
      "Whoop tokens live in the integrations table (src/lib/db/integrations.ts)",
    ).toEqual([]);
  });

  it("the unauthenticated surface is exactly the reviewed list", () => {
    const proxy = readFileSync(path.join(WEB, "src/proxy.ts"), "utf8");
    const block = proxy.match(/AUTH_EXEMPT_PREFIXES[^=]*=\s*\[([\s\S]*?)\];/);
    expect(block).not.toBeNull();
    const prefixes = [...stripComments(block![1]).matchAll(/"([^"]+)"/g)].map((m) => m[1]);
    expect(
      prefixes,
      "Changing AUTH_EXEMPT_PREFIXES widens or narrows the unauthenticated surface. " +
        "That is a policy change: record it in docs/decisions/DECISIONS.md, then update this list.",
    ).toEqual([
      "/signin",
      "/api/auth/",
      "/api/whoop/webhook",
      "/api/whoop/refresh",
      "/api/admin/",
      "/api/health",
    ]);
  });

  it("Python never writes the Whoop domain tables (Next.js owns them)", () => {
    const allow = [
      // One-shot historical backfills that ran once against production.
      "scripts/backfill_sleep_local_times.py",
      // Seeds a throwaway tempfile DB to test the read-only scripts/coach CLI;
      // never opens the app's database.
      "tests/test_coach_cli.py",
    ];
    const write =
      /\b(INSERT|UPDATE|DELETE|REPLACE)\b[^;]{0,120}\b(recovery|cycles|sleep|workouts|daily_summary|body_measurements)\b/i;
    const bad = ["streamlit", "scripts", "tests"]
      .flatMap((d) => walk(path.join(ROOT, d), (f) => f.endsWith(".py")))
      .filter((f) => !allow.includes(rel(f)))
      .filter((f) => write.test(readFileSync(f, "utf8")))
      .map(rel);
    expect(bad, "Write domain tables from apps/web (src/lib/sync.ts or src/lib/db/*)").toEqual([]);
  });
});

// Agent-facing instruction files. Every file path and function name they cite
// in backticks must exist, so instructions cannot silently drift from the code.
const AGENT_DOCS = [
  ...["CLAUDE.md", "AGENTS.md"].map((f) => path.join(ROOT, f)),
  ...walk(path.join(ROOT, "apps"), (f) => /\/apps\/[^/]+\/(AGENTS|CLAUDE)\.md$/.test(f)),
  // .agents, .codex and .cursor symlink their skills/agents to .claude.
  ...[".claude/skills", ".claude/agents", "prompts", "docs/agent-context"].flatMap((d) =>
    walk(path.join(ROOT, d), (f) => f.endsWith(".md")),
  ),
  // Living architecture and runbook docs. Dated records (decisions log,
  // post-mortems, verification reports, scoping docs, docs/archive) are left
  // as written.
  ...[
    "README.md",
    "apps/web/README.md",
    "apps/ios/CI.md",
    "docs/operations/environment-and-deploy.md",
    "docs/operations/frame-morning-brief.md",
    "docs/plans-contract.md",
    "docs/data-export.md",
    "docs/vault-key-operations.md",
  ].map((f) => path.join(ROOT, f)),
].filter((f) => existsSync(f));

// Gitignored or machine-local paths that docs may legitimately name.
const NOT_IN_GIT = new Set(["shared/whoop_data.db", "tokens.json", ".env", ".env.local", "apps/web/.env.local"]);

function resolveDocPath(token: string): string[] {
  if (token.startsWith("src/")) return [path.join(WEB, token), path.join(ROOT, token)];
  if (token.startsWith("Sources/")) return [path.join(ROOT, "apps/ios", token)];
  return [path.join(ROOT, token)];
}

describe("agent docs reference things that exist", () => {
  const haystack = [
    ...SOURCES,
    ...walk(path.join(ROOT, "scripts"), () => true),
    ...walk(path.join(ROOT, "streamlit"), (f) => f.endsWith(".py")),
    ...walk(path.join(ROOT, "apps/ios/Sources"), (f) => f.endsWith(".swift")),
  ]
    .map((f) => readFileSync(f, "utf8"))
    .join("\n");

  it.each(AGENT_DOCS.map((f) => [rel(f), f]))("%s", (_name, file) => {
    const text = readFileSync(file, "utf8");
    const missing: string[] = [];
    for (const [, token] of text.matchAll(/`([^`\n]+)`/g)) {
      const pathLike = token.match(
        /^(?:apps|src|scripts|docs|shared|streamlit|systemd|infra|tests|prompts|Sources|\.github)\/[\w./@[\]-]*$/,
      );
      if (pathLike) {
        const clean = token.replace(/\/$/, "");
        if (NOT_IN_GIT.has(clean)) continue;
        if (!resolveDocPath(clean).some((p) => existsSync(p))) missing.push(token);
        continue;
      }
      const call = token.match(/^([a-z_]\w*)\(/); // Capitalised calls are agent tools (Skill, Agent).
      if (call && !new RegExp(`\\b${call[1]}\\b`).test(haystack)) missing.push(token);
    }
    expect(missing, `${rel(file)} cites paths or functions that no longer exist`).toEqual([]);
  });
});
