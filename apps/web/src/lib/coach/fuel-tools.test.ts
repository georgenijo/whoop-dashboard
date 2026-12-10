// @vitest-environment node
//
// Coach's Fuel tools against a real temp SQLite file: estimate, ask, log.
import path from "node:path";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import Database from "better-sqlite3";
import { afterAll, beforeAll, describe, expect, it, vi } from "vitest";

vi.mock("server-only", () => ({}));

const estimator = vi.hoisted(() => ({ calls: [] as { note: string | null; photos: number }[] }));
vi.mock("@/lib/fuel/estimate", async () => {
  const actual = await vi.importActual<typeof import("@/lib/fuel/estimate")>("@/lib/fuel/estimate");
  return {
    ...actual,
    estimateFood: vi.fn(async (_userId: number, req: { note: string | null; photos: unknown[] }) => {
      estimator.calls.push({ note: req.note, photos: req.photos.length });
      return {
        place: "Dave's Hot Chicken",
        provider: "anthropic",
        model: "claude-test",
        items: [
          {
            name: "Hot slider", quantity: 2, unit: "slider", step: 1,
            per_unit: { kcal: 680, protein_g: 31, carbs_g: 42, fat_g: 43 },
            source: "published", source_title: "Dave's nutrition", source_url: null, confidence: "high", note: null,
          },
          {
            name: "Dave's Sauce", quantity: 1, unit: "1.5 oz cup", step: 1,
            per_unit: { kcal: 290, protein_g: 0, carbs_g: 3, fat_g: 30 },
            source: "published", source_title: "Dave's nutrition", source_url: null, confidence: "low",
            note: "Seen in the photo; not mentioned in your note",
          },
        ],
      };
    }),
  };
});

const tmpRoot = mkdtempSync(path.join(tmpdir(), "fuel-tools-"));
const dbFile = path.join(tmpRoot, "test.db");
process.env.WHOOP_DB_PATH = dbFile;
new Database(dbFile).close();

let tools: typeof import("./tools");

beforeAll(async () => {
  const { openWrite } = await import("@/lib/db/connection");
  openWrite()?.close();
  const d = new Database(dbFile);
  try {
    d.prepare("INSERT OR IGNORE INTO users (id) VALUES (1)").run();
  } finally {
    d.close();
  }
  tools = await import("./tools");
});

afterAll(() => {
  rmSync(tmpRoot, { recursive: true, force: true });
});

const photo = { id: "p1", mimeType: "image/jpeg" as const, width: 10, height: 10, bytes: Buffer.from("x"), sha256: "x" };

describe("Coach asks before it logs food", () => {
  it("estimates without logging, refuses to log in the same turn, and logs after a yes", async () => {
    const turn1 = tools.newToolTurnState();
    turn1.photos = [photo];
    const estimate = (await tools.executeTool(
      "estimate_food",
      { description: "2 hot sliders", meal: "dinner", date: "", use_photos: true },
      { userId: 1, turnState: turn1 },
    )) as { estimate_id: string; logged: boolean; items: { index: number; total: { kcal: number } }[]; day_after: { kcal: number } };
    expect(estimator.calls.at(-1)).toEqual({ note: "2 hot sliders", photos: 1 });
    expect(estimate.logged).toBe(false);
    expect(estimate.items.map((i) => i.total.kcal)).toEqual([1360, 290]);
    expect(estimate.day_after.kcal).toBe(1650);

    await expect(
      tools.executeTool("log_food", { estimate_id: estimate.estimate_id, changes: [] }, { userId: 1, turnState: turn1 }),
    ).rejects.toMatchObject({ details: { code: "ask_first" } });
    const before = (await tools.executeTool("query_food", { start_date: new Date().toISOString().slice(0, 10), end_date: new Date().toISOString().slice(0, 10) }, { userId: 1, turnState: turn1 })) as { days: unknown[] };
    expect(before.days).toEqual([]);

    // Next turn: "yes, but no sauce".
    const turn2 = tools.newToolTurnState();
    const logged = (await tools.executeTool(
      "log_food",
      { estimate_id: estimate.estimate_id, changes: [{ item: 1, quantity: 0 }] },
      { userId: 1, turnState: turn2 },
    )) as { success: boolean; logged: { name: string }[]; day_totals: { kcal: number } };
    expect(logged.success).toBe(true);
    expect(logged.logged.map((i) => i.name)).toEqual(["Hot slider"]);
    expect(logged.day_totals.kcal).toBe(1360);

    const repeat = (await tools.executeTool(
      "log_food",
      { estimate_id: estimate.estimate_id, changes: [] },
      { userId: 1, turnState: tools.newToolTurnState() },
    )) as { deduped?: boolean; day_totals: { kcal: number } };
    expect(repeat.deduped).toBe(true);
    expect(repeat.day_totals.kcal).toBe(1360);
  });

  it("does not read a photo the model didn't ask for, and needs something to estimate", async () => {
    const turn = tools.newToolTurnState();
    turn.photos = [photo];
    await tools.executeTool("estimate_food", { description: "a banana", meal: "", date: "", use_photos: false }, { userId: 1, turnState: turn });
    expect(estimator.calls.at(-1)).toEqual({ note: "a banana", photos: 0 });
    await expect(
      tools.executeTool("estimate_food", { description: "", meal: "", date: "", use_photos: true }, { userId: 1, turnState: tools.newToolTurnState() }),
    ).rejects.toMatchObject({ details: { code: "nothing_to_estimate" } });
  });
});
