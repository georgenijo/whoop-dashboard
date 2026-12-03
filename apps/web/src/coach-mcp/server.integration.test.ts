// @vitest-environment node
import { spawn } from "node:child_process";
import { mkdir, mkdtemp, readFile, rm, writeFile } from "node:fs/promises";
import path from "node:path";
import { build } from "esbuild";
import { afterEach, describe, expect, it } from "vitest";
import { formatLocalIso } from "../lib/coach/local-time";
import { parseCoachMcpAuditEvent } from "./audit-events";

const dirs: string[] = [];

afterEach(async () => {
  await Promise.all(dirs.splice(0).map((dir) => rm(dir, { recursive: true })));
});

describe("compiled Coach MCP server", () => {
  it("emits exact bounded audit events without exposing image bytes", async () => {
    const dir = await mkdtemp(path.join(process.cwd(), ".coach-mcp-server-"));
    dirs.push(dir);
    const outputPath = path.join(dir, "server.mjs");
    const epochPath = path.join(dir, "epoch");
    const auditPath = path.join(dir, "audit.ndjson");
    const manifestPath = path.join(dir, "manifest.json");
    const dbFile = path.join(dir, "test.db");
    const attachmentId = "11111111-1111-4111-8111-111111111111";
    const attachmentDir = path.join(dir, "attachments");
    const attachmentPath = path.join(attachmentDir, `${attachmentId}.jpg`);
    await mkdir(attachmentDir);
    await Promise.all([
      writeFile(epochPath, "turn-1"),
      writeFile(auditPath, ""),
      writeFile(manifestPath, JSON.stringify({ [attachmentId]: attachmentPath })),
      writeFile(attachmentPath, Buffer.from([0xff, 0xd8, 0xff, 0xd9])),
    ]);
    await build({
      entryPoints: [path.resolve("src/coach-mcp/server.ts")],
      bundle: true,
      platform: "node",
      format: "esm",
      packages: "external",
      tsconfig: path.resolve("tsconfig.json"),
      outfile: outputPath,
      logLevel: "silent",
    });

    const child = spawn(
      process.execPath,
      ["--conditions=react-server", outputPath],
      {
        cwd: process.cwd(),
        env: {
          ...process.env,
          COACH_MCP_USER_ID: "7",
          COACH_MCP_ATTACHMENT_MANIFEST: manifestPath,
          COACH_MCP_TURN_EPOCH_PATH: epochPath,
          COACH_MCP_AUDIT_PATH: auditPath,
          COACH_MCP_AUDIT_RUNTIME_ID: "runtime-1",
          WHOOP_DB_PATH: dbFile,
        },
        stdio: ["pipe", "pipe", "pipe"],
      },
    );
    const exited = new Promise<void>((resolve) => {
      child.once("exit", () => resolve());
    });
    const response = new Promise<Record<string, unknown>>((resolve, reject) => {
      let stdout = "";
      let stderr = "";
      const timer = setTimeout(() => {
        reject(new Error(`MCP response timed out: ${stderr}`));
      }, 5_000);
      child.stderr.on("data", (chunk: Buffer) => {
        stderr += chunk.toString("utf8");
      });
      child.stdout.on("data", (chunk: Buffer) => {
        stdout += chunk.toString("utf8");
        const lines = stdout.split("\n");
        stdout = lines.pop() ?? "";
        for (const line of lines) {
          const message = JSON.parse(line) as Record<string, unknown>;
          if (message.id === 1) {
            clearTimeout(timer);
            resolve(message);
          }
        }
      });
      child.once("error", (error) => {
        clearTimeout(timer);
        reject(error);
      });
      child.once("exit", (code) => {
        if (code && code !== 0) {
          clearTimeout(timer);
          reject(new Error(`MCP server exited ${code}: ${stderr}`));
        }
      });
    });
    child.stdin.write(
      `${JSON.stringify({
        jsonrpc: "2.0",
        id: 1,
        method: "tools/call",
        params: {
          name: "view_chat_image",
          arguments: { attachment_id: attachmentId },
        },
      })}\n`,
    );

    const message = await response;
    child.stdin.end();
    await exited;
    expect(message).toMatchObject({
      id: 1,
      result: { isError: false },
    });
    const events = (await readFile(auditPath, "utf8"))
      .trim()
      .split("\n")
      .map(parseCoachMcpAuditEvent);
    expect(events).toHaveLength(2);
    expect(events).toEqual([
      expect.objectContaining({
        phase: "start",
        tool_name: "view_chat_image",
        turn_epoch: "turn-1",
      }),
      expect.objectContaining({
        phase: "end",
        tool_name: "view_chat_image",
        status: "ok",
        response: { reviewed: true, mime_type: "image/jpeg" },
      }),
    ]);
    expect(JSON.stringify(events)).not.toContain("base64");
  });
  // The MCP server reuses the app's executeTool, so every result must carry
  // the `*_local` siblings the Cursor prompt tells the model to quote.
  it("returns *_local timestamps in the user's timezone for tool results", async () => {
    const dir = await mkdtemp(path.join(process.cwd(), ".coach-mcp-server-"));
    dirs.push(dir);
    const outputPath = path.join(dir, "server.mjs");
    const epochPath = path.join(dir, "epoch");
    const auditPath = path.join(dir, "audit.ndjson");
    const manifestPath = path.join(dir, "manifest.json");
    await Promise.all([
      writeFile(epochPath, "turn-1"),
      writeFile(auditPath, ""),
      writeFile(manifestPath, "{}"),
      // openWrite() only opens an existing file; an empty one is a valid,
      // empty SQLite database that gets its schema lazily.
      writeFile(path.join(dir, "test.db"), ""),
    ]);
    await build({
      entryPoints: [path.resolve("src/coach-mcp/server.ts")],
      bundle: true,
      platform: "node",
      format: "esm",
      packages: "external",
      tsconfig: path.resolve("tsconfig.json"),
      outfile: outputPath,
      logLevel: "silent",
    });

    const child = spawn(
      process.execPath,
      ["--conditions=react-server", outputPath],
      {
        cwd: process.cwd(),
        env: {
          ...process.env,
          COACH_MCP_USER_ID: "7",
          COACH_MCP_ATTACHMENT_MANIFEST: manifestPath,
          COACH_MCP_TURN_EPOCH_PATH: epochPath,
          COACH_MCP_AUDIT_PATH: auditPath,
          COACH_MCP_AUDIT_RUNTIME_ID: "runtime-1",
          WHOOP_DB_PATH: path.join(dir, "test.db"),
        },
        stdio: ["pipe", "pipe", "pipe"],
      },
    );
    const exited = new Promise<void>((resolve) => {
      child.once("exit", () => resolve());
    });
    const response = new Promise<Record<string, unknown>>((resolve, reject) => {
      let stdout = "";
      let stderr = "";
      const timer = setTimeout(() => {
        reject(new Error(`MCP response timed out: ${stderr}`));
      }, 10_000);
      child.stderr.on("data", (chunk: Buffer) => {
        stderr += chunk.toString("utf8");
      });
      child.stdout.on("data", (chunk: Buffer) => {
        stdout += chunk.toString("utf8");
        const lines = stdout.split("\n");
        stdout = lines.pop() ?? "";
        for (const line of lines) {
          const message = JSON.parse(line) as Record<string, unknown>;
          if (message.id === 1) {
            clearTimeout(timer);
            resolve(message);
          }
        }
      });
      child.once("error", (error) => {
        clearTimeout(timer);
        reject(error);
      });
    });
    child.stdin.write(
      `${JSON.stringify({
        jsonrpc: "2.0",
        id: 1,
        method: "tools/call",
        params: {
          name: "save_workout_plan",
          arguments: {
            title: "Local time check",
            days: [{ name: "Rest", intensity: "rest", exercises: [] }],
          },
        },
      })}\n`,
    );

    const message = await response;
    child.stdin.end();
    await exited;
    const result = message.result as {
      isError: boolean;
      content: Array<{ type: string; text: string }>;
    };
    expect(result.isError, result.content[0]?.text).toBe(false);
    const payload = JSON.parse(result.content[0].text) as {
      success: boolean;
      plan: { created_at: string; created_at_local: string };
    };
    expect(payload.success).toBe(true);
    // The UTC stamp is kept; the sibling is the same instant in New York (the
    // fallback zone: user 7 has no settings row in this fresh database).
    expect(payload.plan.created_at).toMatch(/^\d{4}-\d{2}-\d{2}T.*Z$/);
    expect(payload.plan.created_at_local).toBe(
      formatLocalIso(payload.plan.created_at, "America/New_York"),
    );
    expect(payload.plan.created_at_local).not.toBeNull();
  });
});
