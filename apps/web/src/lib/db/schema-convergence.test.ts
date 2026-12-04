// @vitest-environment node
import path from "node:path";
import { mkdtempSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import Database from "better-sqlite3";
import { afterAll, beforeAll, describe, expect, it, vi } from "vitest";

vi.mock("server-only", () => ({}));

// Production databases are never recreated: they only ever reach the current
// schema by replaying openWrite()'s PRAGMA-gated ALTERs on top of whatever
// they already have. This test applies openWrite() to a frozen copy of an
// earlier schema and requires the result to match a freshly bootstrapped DB.
// A column added only to a CREATE TABLE (with no gated ALTER) passes every
// fresh-DB test but never reaches production; this is the test that catches it.

const tmpRoot = mkdtempSync(path.join(tmpdir(), "schema-convergence-"));
let conn: typeof import("./connection");

beforeAll(async () => {
  conn = await import("./connection");
});

afterAll(() => {
  conn.closeConnections();
  rmSync(tmpRoot, { recursive: true, force: true });
});

type Shape = Record<string, string[]>;

function bootstrap(file: string): void {
  process.env.WHOOP_DB_PATH = file;
  conn.openWrite();
  conn.closeConnections();
}

function shape(file: string): Shape {
  const db = new Database(file, { readonly: true });
  try {
    const out: Shape = {};
    const objects = db
      .prepare(
        "SELECT type, name, tbl_name FROM sqlite_master " +
          "WHERE name NOT LIKE 'sqlite_%' ORDER BY name",
      )
      .all() as { type: string; name: string; tbl_name: string }[];
    for (const o of objects) {
      if (o.type === "table") {
        const cols = db.prepare(`PRAGMA table_info("${o.name}")`).all() as {
          name: string;
          type: string;
          notnull: number;
          pk: number;
        }[];
        out[`table ${o.name}`] = cols
          .map((c) => `${c.name} ${c.type}${c.notnull ? " NOT NULL" : ""}${c.pk ? ` pk${c.pk}` : ""}`)
          .sort();
      } else {
        out[`${o.type} ${o.name}`] = [o.tbl_name];
      }
    }
    return out;
  } finally {
    db.close();
  }
}

describe("schema convergence", () => {
  it("openWrite() on the frozen baseline schema yields the fresh-DB schema", () => {
    const fresh = path.join(tmpRoot, "fresh.db");
    new Database(fresh).close();
    bootstrap(fresh);

    const legacy = path.join(tmpRoot, "legacy.db");
    const seed = new Database(legacy);
    seed.exec(
      readFileSync(path.join(__dirname, "__fixtures__", "schema-baseline.sql"), "utf8"),
    );
    seed.close();
    bootstrap(legacy);

    expect(
      shape(legacy),
      "A schema change reached fresh DBs but not existing ones. Add a " +
        "PRAGMA table_info-gated ALTER (or CREATE ... IF NOT EXISTS) in " +
        "openWrite() in src/lib/db/connection.ts. Do not edit the baseline fixture.",
    ).toEqual(shape(fresh));
  });
});
