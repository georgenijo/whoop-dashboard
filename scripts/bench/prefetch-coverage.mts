/**
 * Offline score for the Cursor Coach's server-side read-ahead
 * (`planRecentPrefetch` in apps/web/src/lib/coach/cursor-loop.ts).
 *
 * Replays every logged Coach question in a database snapshot through the
 * selector and compares its pick with the data tools the model actually called
 * on that turn. No model calls. Point --db at a COPY of a snapshot with
 * credentials scrubbed (the script refuses otherwise): payload sizes are
 * measured by running the picked read against it.
 *
 *   cd apps/web && node --conditions=react-server --import tsx \
 *     ../../scripts/bench/prefetch-coverage.mts --db /tmp/copy.db \
 *     [--since 2026-01-01] [--split 2026-11-15] [--json] [--no-payload]
 *
 * Per turn that logged its tool calls:
 * - needed: the model called at least one data read (query_*).
 * - hit: needed, and the pick is the tool the model called first, or the daily
 *   snapshot when the model's first read is one of the domains it bundles.
 * - range_ok: hit, and the read-ahead's dates cover the model's first call.
 * - wasted: the selector picked a tool but the model read no data at all.
 * - recall = hits / needed; precision = hits / picks.
 * --split reports turns before the date (tuning set) and on/after it (held
 * out) separately, so a vocabulary change can be checked for overfitting.
 */
import { createRequire } from "node:module";
import { fileURLToPath } from "node:url";
import path from "node:path";

// Packages resolve from apps/web, where they are installed.
const webDir = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../../apps/web");
const Database = createRequire(path.join(webDir, "package.json"))(
  "better-sqlite3",
) as typeof import("better-sqlite3");

const args = process.argv.slice(2);
const flag = (name: string) => {
  const i = args.indexOf(name);
  return i >= 0 ? args[i + 1] : undefined;
};
const dbPath = flag("--db");
const since = flag("--since") ?? "2026-01-01";
const split = flag("--split");
const asJson = args.includes("--json");
const measurePayload = !args.includes("--no-payload");
if (!dbPath) {
  console.error("usage: prefetch-coverage.mts --db <snapshot copy> [--since YYYY-MM-DD] [--split YYYY-MM-DD] [--json] [--no-payload]");
  process.exit(2);
}
// Keep any import-time DB access pointed at the copy, never the default DB.
process.env.WHOOP_DB_PATH = dbPath;
// Payload measurement runs the real tools. A replayed read that covers today
// can refresh WHOOP steps, and a refresh rotates the shared OAuth token, so
// the copy must hold no credentials and nothing here may decrypt them.
delete process.env.VAULT_KEY;
{
  const probe = new Database(dbPath, { readonly: true, fileMustExist: true });
  const held = (table: string) => {
    try {
      return (probe.prepare(`SELECT COUNT(*) AS c FROM ${table}`).get() as { c: number }).c;
    } catch {
      return 0; // table absent in this snapshot
    }
  };
  const credentials = held("integrations") + held("tokens");
  probe.close();
  if (credentials > 0) {
    console.error(
      `refusing: ${dbPath} still holds provider credentials. Scrub the copy first:\n` +
        `  sqlite3 ${dbPath} "DELETE FROM integrations; DELETE FROM tokens; DELETE FROM device_tokens; DELETE FROM sessions;"`,
    );
    process.exit(2);
  }
}

const loop = await import("../../apps/web/src/lib/coach/cursor-loop.ts");
type Range = { start_date: string; end_date: string };
// Older revisions only exported a tool picker with a today-only range, so the
// same script scores a baseline checkout too.
const planRecentPrefetch = (loop as Record<string, unknown>).planRecentPrefetch as
  | undefined
  | ((text: string, today: string) => { toolName: string; dateRange: Range } | null);
const plan = (text: string, today: string) =>
  planRecentPrefetch
    ? planRecentPrefetch(text, today)
    : (() => {
        const toolName = loop.selectRecentPrefetchTool(text);
        return toolName ? { toolName, dateRange: { start_date: today, end_date: today } } : null;
      })();
const { executeTool } = await import("../../apps/web/src/lib/coach/tools.ts");
const { newToolTurnState } = await import("../../apps/web/src/lib/coach/tool-turn-state.ts");
const { localDate } = await import("../../apps/web/src/lib/coach/local-time.ts");

const SNAPSHOT_COVERS = new Set([
  "query_recovery",
  "query_sleep",
  "query_strain",
  "query_workouts",
  "query_daily_snapshot",
]);

type Row = { id: number; started_at: string; user_id: number; details: string };
const db = new Database(dbPath, { readonly: true, fileMustExist: true });
const rows = db
  .prepare(
    "SELECT id, started_at, user_id, details FROM chat_logs WHERE status = 'ok' AND started_at >= ? AND details IS NOT NULL ORDER BY id",
  )
  .all(since) as Row[];
const tzRow = db.prepare("SELECT tz FROM user_settings WHERE user_id = ?");

type Case = {
  id: number;
  started_at: string;
  prompt: string;
  modelTools: string[];
  pick: string | null;
  needed: boolean;
  hit: boolean;
  rangeOk: boolean;
  wasted: boolean;
  payloadChars: number | null;
};

const cases: Case[] = [];
for (const row of rows) {
  let details: {
    full_prompt?: string;
    tools?: Array<{ name?: string; id?: string; input?: { start_date?: string; end_date?: string } }>;
  };
  try {
    details = JSON.parse(row.details);
  } catch {
    continue;
  }
  const prompt = (details.full_prompt ?? "").trim();
  if (!prompt || !Array.isArray(details.tools)) continue;
  const reads = details.tools.filter(
    (tool) => !String(tool.id ?? "").startsWith("prefetch:") && String(tool.name ?? "").startsWith("query_"),
  );
  const modelTools = reads.map((tool) => String(tool.name));
  const tz = (tzRow.get(row.user_id) as { tz?: string } | undefined)?.tz ?? "America/New_York";
  const today = localDate(new Date(row.started_at), tz);
  const planned = plan(prompt, today);
  const pick = planned?.toolName ?? null;
  const range = planned?.dateRange ?? null;
  const needed = modelTools.length > 0;
  const first = modelTools[0];
  const hit =
    needed &&
    pick !== null &&
    (pick === first || (pick === "query_daily_snapshot" && SNAPSHOT_COVERS.has(first)));
  const firstInput = reads[0]?.input;
  const rangeOk =
    hit &&
    !!range &&
    !!firstInput?.start_date &&
    !!firstInput?.end_date &&
    range.start_date <= firstInput.start_date &&
    range.end_date >= firstInput.end_date;

  let payloadChars: number | null = null;
  if (pick && range && measurePayload) {
    try {
      const data = await executeTool(pick, range, { userId: row.user_id, turnState: newToolTurnState() });
      payloadChars = JSON.stringify(data).length;
    } catch {
      payloadChars = null;
    }
  }
  cases.push({ id: row.id, started_at: row.started_at, prompt, modelTools, pick, needed, hit, rangeOk, wasted: pick !== null && !needed, payloadChars });
}

function score(list: Case[]) {
  const needed = list.filter((c) => c.needed).length;
  const picks = list.filter((c) => c.pick !== null).length;
  const hits = list.filter((c) => c.hit).length;
  const rangeOk = list.filter((c) => c.rangeOk).length;
  const wasted = list.filter((c) => c.wasted).length;
  const sizes = list.map((c) => c.payloadChars).filter((n): n is number => n !== null).sort((a, b) => a - b);
  return {
    turns: list.length,
    needed,
    picks,
    hits,
    range_ok: rangeOk,
    wasted,
    recall: needed ? hits / needed : 0,
    range_recall: needed ? rangeOk / needed : 0,
    precision: picks ? hits / picks : 0,
    payload_p50: sizes.length ? sizes[Math.floor(sizes.length / 2)] : null,
    payload_max: sizes.length ? sizes[sizes.length - 1] : null,
  };
}

const groups: Record<string, Case[]> = { all: cases };
if (split) {
  groups.tune = cases.filter((c) => c.started_at < split);
  groups.held_out = cases.filter((c) => c.started_at >= split);
}
const summary = Object.fromEntries(Object.entries(groups).map(([k, v]) => [k, score(v)]));

if (asJson) {
  console.log(JSON.stringify({ summary, cases }, null, 2));
} else {
  const pct = (n: number) => `${(n * 100).toFixed(1)}%`;
  for (const [name, s] of Object.entries(summary)) {
    console.log(
      `${name.padEnd(8)} turns=${s.turns} needed=${s.needed} picks=${s.picks} hits=${s.hits} wasted=${s.wasted} ` +
        `recall=${pct(s.recall)} range_recall=${pct(s.range_recall)} precision=${pct(s.precision)} ` +
        `payload_p50=${s.payload_p50 ?? "-"} payload_max=${s.payload_max ?? "-"}`,
    );
  }
  if (args.includes("--list")) {
    console.log("\nmissed:");
    for (const c of cases.filter((x) => x.needed && !x.hit)) {
      console.log(`  #${c.id} pick=${c.pick ?? "-"} model=${c.modelTools.slice(0, 3).join(",")}  ${JSON.stringify(c.prompt.slice(0, 80))}`);
    }
    console.log("\nwasted:");
    for (const c of cases.filter((x) => x.wasted)) {
      console.log(`  #${c.id} pick=${c.pick}  ${JSON.stringify(c.prompt.slice(0, 80))}`);
    }
  }
}
process.exit(0);
