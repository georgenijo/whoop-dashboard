// @vitest-environment node
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";

vi.mock("server-only", () => ({}));

const ADMIN_SUB = "admin-apple-sub";
const auth = vi.hoisted(() => ({ requireAuth: vi.fn() }));
vi.mock("@/lib/auth", () => auth);

import { GET, POST } from "./route";
import { closeConnections, openWrite } from "@/lib/db/connection";
import { readFeatureFlagOverride, writeFeatureFlagOverride } from "@/lib/db/feature-flags";

let dir: string;
const saved: Record<string, string | undefined> = {};

function signedInAs(apple_sub: string | null, source: "ios" | "web" = "ios") {
  auth.requireAuth.mockResolvedValue({
    user: { id: 1, email: null, name: null, apple_sub },
    source,
  });
}

function post(body: unknown, raw = false, headers: Record<string, string> = {}): Request {
  return new Request("http://localhost/api/feature-flags", {
    method: "POST",
    headers: { "Content-Type": "application/json", ...headers },
    body: raw ? (body as string) : JSON.stringify(body),
  });
}

const get = () => new Request("http://localhost/api/feature-flags");

beforeEach(() => {
  for (const k of ["WHOOP_DB_PATH", "ADMIN_APPLE_SUB", "TRAINING_LOAD", "PUBLIC_ORIGIN"]) saved[k] = process.env[k];
  dir = fs.mkdtempSync(path.join(os.tmpdir(), "feature-flags-route-"));
  const dbFile = path.join(dir, "whoop_data.db");
  fs.writeFileSync(dbFile, "");
  process.env.WHOOP_DB_PATH = dbFile;
  process.env.ADMIN_APPLE_SUB = ADMIN_SUB;
  delete process.env.TRAINING_LOAD;
  delete process.env.PUBLIC_ORIGIN;
  openWrite();
  auth.requireAuth.mockReset();
});

afterEach(() => {
  closeConnections();
  for (const [k, v] of Object.entries(saved)) {
    if (v === undefined) delete process.env[k];
    else process.env[k] = v;
  }
  fs.rmSync(dir, { recursive: true, force: true });
});

describe("auth and admin gate", () => {
  it("passes through a 401 from requireAuth on both methods", async () => {
    auth.requireAuth.mockRejectedValue(new Response("Unauthorized", { status: 401 }));
    expect((await GET(get())).status).toBe(401);
    expect((await POST(post({ key: "TRAINING_LOAD", override: "on" }))).status).toBe(401);
    expect(readFeatureFlagOverride("TRAINING_LOAD")).toBeNull();
  });

  it("404s a signed-in non-admin on both methods and writes nothing", async () => {
    signedInAs("someone-else");
    expect((await GET(get())).status).toBe(404);
    expect((await POST(post({ key: "TRAINING_LOAD", override: "on" }))).status).toBe(404);
    expect(readFeatureFlagOverride("TRAINING_LOAD")).toBeNull();
  });

  it("404s a user with no apple_sub", async () => {
    signedInAs(null);
    expect((await GET(get())).status).toBe(404);
  });

  it("fails closed when ADMIN_APPLE_SUB is unset or blank", async () => {
    signedInAs(ADMIN_SUB);
    delete process.env.ADMIN_APPLE_SUB;
    expect((await GET(get())).status).toBe(404);
    process.env.ADMIN_APPLE_SUB = "  ";
    signedInAs("  ");
    expect((await GET(get())).status).toBe(404);
    expect((await POST(post({ key: "TRAINING_LOAD", override: "on" }))).status).toBe(404);
    expect(readFeatureFlagOverride("TRAINING_LOAD")).toBeNull();
  });
});

describe("admin", () => {
  beforeEach(() => signedInAs(ADMIN_SUB));

  it("lists every flag with its effective value and source", async () => {
    process.env.TRAINING_LOAD = "1";
    writeFeatureFlagOverride("WEEKLY_REVIEW", true);
    const res = await GET(get());
    expect(res.status).toBe(200);
    const { flags } = (await res.json()) as { flags: { key: string }[] };
    expect(flags.find((f) => f.key === "TRAINING_LOAD")).toMatchObject({
      enabled: true, source: "env", env_default: true, override: null,
    });
    expect(flags.find((f) => f.key === "WEEKLY_REVIEW")).toMatchObject({
      enabled: true, source: "override", env_default: false, override: true,
    });
  });

  it("sets an override, resets it, and audits each change", async () => {
    process.env.TRAINING_LOAD = "1";
    let res = await POST(post({ key: "TRAINING_LOAD", override: "off" }));
    expect(res.status).toBe(200);
    expect((await res.json()).flag).toMatchObject({ enabled: false, source: "override", override: false });

    res = await POST(post({ key: "TRAINING_LOAD", override: "default" }));
    expect((await res.json()).flag).toMatchObject({ enabled: true, source: "env", override: null });
    expect(readFeatureFlagOverride("TRAINING_LOAD")).toBeNull();

    const rows = openWrite()!
      .prepare("SELECT module, user_id, details FROM server_logs WHERE module = 'feature-flags' ORDER BY id")
      .all() as { module: string; user_id: number; details: string }[];
    expect(rows).toHaveLength(2);
    expect(JSON.parse(rows[0].details)).toMatchObject({
      user_id: 1, flag: "TRAINING_LOAD", action: "off",
      previous_override: null, new_override: false, previous_enabled: true, new_enabled: false,
    });
    expect(JSON.parse(rows[1].details)).toMatchObject({ action: "default", previous_override: false, new_override: null });
  });

  it.each([
    [{ key: "NOT_A_FLAG", override: "on" }, "unknown_flag"],
    [{ key: "ENABLE_PUSH_DEBUG", override: "on" }, "unknown_flag"],
    [{ key: "__proto__", override: "on" }, "unknown_flag"],
    [{ key: "TRAINING_LOAD", override: true }, "invalid_override"],
    [{ key: "TRAINING_LOAD", override: "toString" }, "invalid_override"],
    [{ key: "TRAINING_LOAD" }, "invalid_override"],
    [["TRAINING_LOAD"], "invalid_body"],
  ])("rejects %j", async (body, error) => {
    const res = await POST(post(body));
    expect(res.status).toBe(400);
    expect(await res.json()).toEqual({ error });
    expect(readFeatureFlagOverride("TRAINING_LOAD")).toBeNull();
  });

  it("rejects malformed JSON", async () => {
    const res = await POST(post("{nope", true));
    expect(res.status).toBe(400);
  });
});

describe("cookie (web) writes need the same origin", () => {
  const body = { key: "TRAINING_LOAD", override: "on" };
  beforeEach(() => signedInAs(ADMIN_SUB, "web"));

  it.each([
    [{ "Sec-Fetch-Site": "same-site", Origin: "https://evil.georgenijo.com" }],
    [{ "Sec-Fetch-Site": "cross-site" }],
    [{ Origin: "https://evil.georgenijo.com" }],
    [{}],
  ])("rejects %j with 403 and writes nothing", async (headers) => {
    process.env.PUBLIC_ORIGIN = "https://coach.georgenijo.com";
    const res = await POST(post(body, false, headers));
    expect(res.status).toBe(403);
    expect(readFeatureFlagOverride("TRAINING_LOAD")).toBeNull();
  });

  it.each([
    [{ "Sec-Fetch-Site": "same-origin" }],
    [{ Origin: "https://coach.georgenijo.com" }],
    [{ Origin: "http://localhost" }],
  ])("accepts %j", async (headers) => {
    process.env.PUBLIC_ORIGIN = "https://coach.georgenijo.com";
    const res = await POST(post(body, false, headers));
    expect(res.status).toBe(200);
    expect(readFeatureFlagOverride("TRAINING_LOAD")).toBe(true);
  });

  it("requires application/json", async () => {
    const req = new Request("http://localhost/api/feature-flags", {
      method: "POST",
      headers: { "Content-Type": "text/plain", "Sec-Fetch-Site": "same-origin" },
      body: JSON.stringify(body),
    });
    expect((await POST(req)).status).toBe(415);
    expect(readFeatureFlagOverride("TRAINING_LOAD")).toBeNull();
  });

  it("does not apply the origin check to bearer (iOS) requests", async () => {
    signedInAs(ADMIN_SUB, "ios");
    expect((await POST(post(body))).status).toBe(200);
  });
});
