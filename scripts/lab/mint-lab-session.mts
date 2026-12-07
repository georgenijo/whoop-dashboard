// LAB ONLY. Mints a session bearer token for one user of a LAB database, using
// the app's own signSessionToken (the same code /api/auth/apple uses), and
// writes it to a 0600 file. The token is never printed.
//
// Run through scripts/lab/mint-lab-session (bash wrapper), which starts this
// from apps/web with the react-server condition so `server-only` no-ops.
//   mint-lab-session --db <lab db> --user <id> --out <file> [--env <lab env file>]
//
// The JWT is signed with JWT_SIGNING_KEY from the lab env file written by
// run-lab-server (default: <db without extension>.env), so it only validates
// against that lab server; production tokens and keys are unrelated.
import { createRequire } from "node:module";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

// better-sqlite3 lives in apps/web/node_modules, not next to this file.
const webPackage = path.resolve(
  path.dirname(fileURLToPath(import.meta.url)),
  "../../apps/web/package.json",
);
const Database = createRequire(webPackage)("better-sqlite3") as typeof import("better-sqlite3");

function fail(msg: string, code = 1): never {
  console.error(`mint-lab-session: ${msg}`);
  process.exit(code);
}

const callerCwd = process.env.LAB_CALLER_CWD || process.cwd();
const abs = (p: string) => path.resolve(callerCwd, p);

const args = process.argv.slice(2);
const opt: Record<string, string> = {};
for (let i = 0; i < args.length; i += 2) {
  const k = args[i];
  const v = args[i + 1];
  if (!k?.startsWith("--") || v === undefined) fail(`bad arguments near ${k ?? ""}`, 2);
  opt[k.slice(2)] = v;
}
for (const k of Object.keys(opt)) {
  if (!["db", "user", "out", "env"].includes(k)) fail(`unknown argument --${k}`, 2);
}
if (!opt.db || !opt.user || !opt.out) {
  fail("usage: mint-lab-session --db <lab db> --user <id> --out <file> [--env <lab env file>]", 2);
}
if (!/^[1-9][0-9]*$/.test(opt.user)) fail("--user must be a positive integer id", 2);

const dbPath = abs(opt.db);
if (!/lab/i.test(path.basename(dbPath))) {
  fail('refusing: the database filename must contain "lab"');
}
if (!fs.existsSync(dbPath)) fail(`database not found: ${dbPath}`);
const userId = Number(opt.user);

const envPath = opt.env ? abs(opt.env) : dbPath.replace(/\.[^./]+$/, "") + ".env";
if (!fs.existsSync(envPath)) {
  fail(`lab env file not found: ${envPath} (run run-lab-server once, or pass --env)`);
}
let signingKey: string | undefined;
for (const line of fs.readFileSync(envPath, "utf8").split("\n")) {
  const m = /^JWT_SIGNING_KEY=(.*)$/.exec(line.trim());
  if (m) signingKey = m[1];
}
if (!signingKey) fail(`JWT_SIGNING_KEY missing from ${envPath}`);
process.env.JWT_SIGNING_KEY = signingKey;
process.env.WHOOP_DB_PATH = dbPath;

const db = new Database(dbPath, { readonly: true, fileMustExist: true });
try {
  const row = db.prepare("SELECT id FROM users WHERE id = ?").get(userId);
  if (!row) fail(`user ${userId} not found in ${path.basename(dbPath)}`);
} finally {
  db.close();
}

const { signSessionToken } = await import("../../apps/web/src/lib/auth/jwt.ts");
const { token, expiresAt } = await signSessionToken(userId);

const outPath = abs(opt.out);
const fd = fs.openSync(outPath, "w", 0o600);
try {
  fs.fchmodSync(fd, 0o600);
  fs.writeSync(fd, token + "\n");
} finally {
  fs.closeSync(fd);
}
console.log(`session for user ${userId} written to ${outPath} (mode 0600), expires ${expiresAt}`);
