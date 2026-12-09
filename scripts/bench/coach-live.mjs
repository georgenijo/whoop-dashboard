#!/usr/bin/env node
/**
 * Live Coach scorecard: runs real questions through a LOCAL Coach server and
 * records every stream event, so reliability, speed and what the phone would
 * show while streaming can be compared before and after a change.
 *
 *   node scripts/bench/coach-live.mjs --url http://localhost:3100 --db /tmp/bench.db \
 *     --user-id 2 --prompts scripts/bench/prompts/real-questions.txt --runs 2 \
 *     --label baseline --out /tmp/hc/baseline.jsonl
 *
 * Uses the user's own saved model settings (pass --user-id). Refuses
 * non-local URLs: every run is a real model turn and writes chat rows.
 *
 * Per run it records: ok/error, total_ms, ttft_ms (first text), first_tool_ms,
 * answer_ms (first text after the last tool finished), tool calls, the text
 * the phone was sent while streaming, and the saved reply. Derived checks:
 * - glued: sentence boundaries with no space ("now.Loading") in streamed text
 * - pre_tool_chars: streamed text that arrived before the last tool started,
 *   i.e. narration a client would render as the answer unless it folds it
 */
import { createRequire } from "node:module";
import { fileURLToPath } from "node:url";
import { readFileSync, existsSync, appendFileSync } from "node:fs";
import path from "node:path";

const SCRIPT_DIR = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(SCRIPT_DIR, "..", "..");
// COACH_BENCH_WEB_DIR lets a copy of this script drive a checkout elsewhere.
const WEB_DIR = process.env.COACH_BENCH_WEB_DIR ?? path.join(REPO_ROOT, "apps", "web");
const requireFromWeb = createRequire(path.join(WEB_DIR, "package.json"));
const Database = requireFromWeb("better-sqlite3");
const { SignJWT } = requireFromWeb("jose");

function parseArgs(argv) {
  const args = { runs: 1, label: "run" };
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    const next = () => argv[++i];
    if (a === "--url") args.url = next().replace(/\/+$/, "");
    else if (a === "--db") args.db = next();
    else if (a === "--user-id") args.userId = Number(next());
    else if (a === "--prompts") args.prompts = next();
    else if (a === "--runs") args.runs = Number(next());
    else if (a === "--label") args.label = next();
    else if (a === "--out") args.out = next();
    else if (a === "--env") args.env = next();
    else throw new Error(`unknown argument ${a}`);
  }
  for (const k of ["url", "db", "userId", "prompts", "out"]) {
    if (!args[k]) throw new Error(`--${k.replace(/[A-Z]/g, (c) => `-${c.toLowerCase()}`)} is required`);
  }
  const host = new URL(args.url).hostname;
  // URL.hostname keeps IPv6 brackets ("[::1]").
  if (!["localhost", "127.0.0.1", "[::1]"].includes(host)) {
    throw new Error(`refusing non-local --url ${args.url}`);
  }
  return args;
}

function signingKey(envPath) {
  if (process.env.JWT_SIGNING_KEY) return process.env.JWT_SIGNING_KEY;
  for (const p of [envPath, path.join(WEB_DIR, ".env"), path.join(REPO_ROOT, ".env")]) {
    if (!p || !existsSync(p)) continue;
    const m = readFileSync(p, "utf8").match(/^JWT_SIGNING_KEY=(.*)$/m);
    if (m) return m[1].trim().replace(/^["']|["']$/g, "");
  }
  throw new Error("JWT_SIGNING_KEY not found");
}

async function mintToken(userId, rawKey) {
  const now = Math.floor(Date.now() / 1000);
  return new SignJWT({})
    .setProtectedHeader({ alg: "HS256" })
    .setSubject(String(userId))
    .setIssuer("coach-api")
    .setIssuedAt(now)
    .setExpirationTime(now + 3600)
    .sign(new Uint8Array(Buffer.from(rawKey, "base64")));
}

const GLUE = /[a-z0-9)\]][.!?][A-Z]/g;

async function runTurn(url, token, prompt) {
  const t0 = performance.now();
  const at = () => Math.round(performance.now() - t0);
  const events = [];
  let resp;
  try {
    resp = await fetch(`${url}/api/chat?stream=true`, {
      method: "POST",
      headers: { "Content-Type": "application/json", Authorization: `Bearer ${token}` },
      body: JSON.stringify({ messages: [{ role: "user", content: prompt }], thread_id: null }),
    });
  } catch (error) {
    return { events, threadId: null, transportError: String(error), totalMs: at() };
  }
  const threadId = Number(resp.headers.get("x-thread-id")) || null;
  if (!resp.ok || !resp.body) {
    return { events, threadId, transportError: `HTTP ${resp.status}`, totalMs: at() };
  }
  const reader = resp.body.getReader();
  const decoder = new TextDecoder();
  let buffer = "";
  for (;;) {
    const { value, done } = await reader.read();
    if (done) break;
    buffer += decoder.decode(value, { stream: true });
    let idx;
    while ((idx = buffer.indexOf("\n\n")) >= 0) {
      const raw = buffer.slice(0, idx);
      buffer = buffer.slice(idx + 2);
      if (!raw || raw.startsWith(":")) continue;
      let name = "message";
      let data = null;
      for (const line of raw.split("\n")) {
        if (line.startsWith("event:")) name = line.slice(6).trim();
        else if (line.startsWith("data:")) data = line.slice(5).trim();
      }
      if (data === null) continue;
      try {
        events.push({ at: at(), name, data: JSON.parse(data) });
      } catch {
        events.push({ at: at(), name, data: { raw: data } });
      }
    }
  }
  return { events, threadId, transportError: null, totalMs: at() };
}

function summarize(prompt, label, run, turn, db) {
  const { events } = turn;
  const done = events.find((e) => e.name === "done");
  const error = events.find((e) => e.name === "error");
  const texts = events.filter((e) => e.name === "text_delta");
  const toolStarts = events.filter((e) => e.name === "tool_use_start");
  const toolEnds = events.filter((e) => e.name === "tool_use_end");
  const streamed = texts.map((e) => e.data.text ?? "").join("");
  const lastToolStart = toolStarts.at(-1)?.at ?? -1;
  const lastToolEnd = toolEnds.at(-1)?.at ?? -1;
  const preTool = texts.filter((e) => e.at <= lastToolStart).map((e) => e.data.text ?? "").join("");
  const answerStart = texts.find((e) => e.at > lastToolEnd);
  const reply = done?.data?.reply ?? null;
  let detail = null;
  if (turn.threadId) {
    const row = db
      .prepare("SELECT status, duration_ms, details, error_message FROM chat_logs WHERE thread_id = ? ORDER BY id DESC LIMIT 1")
      .get(turn.threadId);
    if (row?.details) {
      try {
        const d = JSON.parse(row.details);
        detail = {
          status: row.status,
          provider: d.provider,
          model: d.model,
          effort: d.effort,
          error: row.error_message,
          prefetch: d.cursor?.prefetch ?? null,
          tools: (d.tools ?? []).map((t) => t.name),
          first_tool_ms: d.cursor?.timing?.first_tool_ms ?? null,
          first_text_ms: d.cursor?.timing?.first_text_ms ?? null,
          turn_ms: d.cursor?.timing?.turn_ms ?? null,
        };
      } catch {}
    }
  }
  return {
    label,
    prompt,
    run,
    thread_id: turn.threadId,
    ok: Boolean(done) && !error && !turn.transportError,
    error: error?.data?.message ?? turn.transportError ?? null,
    total_ms: done?.at ?? error?.at ?? turn.totalMs,
    ttft_ms: texts[0]?.at ?? null,
    first_tool_ms: toolStarts[0]?.at ?? null,
    answer_ms: answerStart?.at ?? null,
    tool_calls: toolStarts.length,
    tools: toolStarts.map((e) => e.data.name),
    glued: (streamed.match(GLUE) ?? []).length - ((reply ?? "").match(GLUE) ?? []).length,
    pre_tool_chars: preTool.length,
    streamed,
    reply,
    detail,
  };
}

async function main() {
  const args = parseArgs(process.argv.slice(2));
  const prompts = readFileSync(args.prompts, "utf8")
    .split("\n")
    .map((l) => l.trim())
    .filter((l) => l && !l.startsWith("#"));
  const db = new Database(args.db, { readonly: true });
  const token = await mintToken(args.userId, signingKey(args.env));
  console.log(`coach-live: ${prompts.length} prompts x ${args.runs} runs, label=${args.label}`);
  for (let run = 1; run <= args.runs; run++) {
    for (const prompt of prompts) {
      const turn = await runTurn(args.url, token, prompt);
      const row = summarize(prompt, args.label, run, turn, db);
      appendFileSync(args.out, `${JSON.stringify(row)}\n`);
      console.log(
        `${row.ok ? "ok " : "ERR"} ${String(row.total_ms).padStart(7)}ms tools=${row.tool_calls} ` +
          `glued=${row.glued} pre=${row.pre_tool_chars} prefetch=${row.detail?.prefetch?.tool_name ?? "-"} ` +
          `${JSON.stringify(prompt)}${row.error ? `  ${row.error}` : ""}`,
      );
    }
  }
  db.close();
}

main().catch((error) => {
  console.error(`coach-live: ${error instanceof Error ? error.message : error}`);
  process.exit(1);
});
