// @vitest-environment node
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

vi.mock("server-only", () => ({}));

const dispose = vi.hoisted(() => vi.fn(async () => {}));
const listAvailableModels = vi.hoisted(() => vi.fn());
const start = vi.hoisted(() =>
  vi.fn(async () => ({
    listAvailableModels,
    dispose,
  })),
);

vi.mock("./cursor-acp-runtime", () => ({
  CursorAcpRuntime: { start },
}));
vi.mock("./cursor-acp-registry", () => ({
  cursorCredentialFingerprint: vi.fn(() => "credential"),
  cursorPromptFingerprint: vi.fn(() => "prompt"),
}));

describe("ACP-backed Cursor model catalog", () => {
  beforeEach(() => {
    vi.stubEnv("COACH_CURSOR_TRANSPORT", "acp");
    start.mockClear();
    dispose.mockClear();
    listAvailableModels.mockReset();
    vi.resetModules();
  });

  afterEach(() => {
    vi.unstubAllEnvs();
    vi.useRealTimers();
  });

  it("uses cursor/list_available_models from the authenticated ACP runtime", async () => {
    listAvailableModels.mockResolvedValue({
      models: [
        {
          value: "gpt-5.6-luna",
          name: "GPT-5.6 Luna",
          configOptions: [],
        },
      ],
    });
    const { listCursorModelsForKey } = await import("./cursor-models");

    await expect(listCursorModelsForKey("key_personal", 7)).resolves.toEqual([
      {
        id: "gpt-5.6-luna",
        display_name: "GPT-5.6 Luna",
        description: null,
        parameters: [],
        variants: [],
      },
    ]);
    expect(start).toHaveBeenCalledWith(
      expect.objectContaining({
        userId: 7,
        key: "key_personal",
        withMcp: false,
      }),
    );
    expect(dispose).toHaveBeenCalledOnce();
  });

  const catalog = (name: string) => ({
    models: [{ value: name, name, configOptions: [] }],
  });
  const ids = (models: Array<{ id: string }>) => models.map((m) => m.id);

  // Overlapping requests are started one after another: two first-time dynamic
  // imports racing after vi.resetModules can bypass vi.mock.
  it("shares one cursor-agent between overlapping requests and reuses it while fresh", async () => {
    let release!: () => void;
    listAvailableModels.mockImplementationOnce(
      () => new Promise((resolve) => { release = () => resolve(catalog("a")); }),
    );
    const { listCursorModelsForKey } = await import("./cursor-models");

    const firstRequest = listCursorModelsForKey("key", 7);
    await vi.waitFor(() => expect(listAvailableModels).toHaveBeenCalledOnce());
    const secondRequest = listCursorModelsForKey("key", 7);
    release();
    const [first, second] = await Promise.all([firstRequest, secondRequest]);
    const third = await listCursorModelsForKey("key", 7);

    expect(ids(first)).toEqual(["a"]);
    expect(ids(second)).toEqual(["a"]);
    expect(ids(third)).toEqual(["a"]);
    expect(start).toHaveBeenCalledOnce();
  });

  it("serves a stale catalog at once and refreshes it once in the background", async () => {
    vi.useFakeTimers({ toFake: ["Date"] });
    listAvailableModels.mockResolvedValueOnce(catalog("old"));
    const { listCursorModelsForKey } = await import("./cursor-models");
    await listCursorModelsForKey("key", 7);

    vi.setSystemTime(Date.now() + 11 * 60_000);
    let release!: () => void;
    listAvailableModels.mockImplementationOnce(
      () => new Promise((resolve) => { release = () => resolve(catalog("new")); }),
    );
    expect(ids(await listCursorModelsForKey("key", 7))).toEqual(["old"]);
    await vi.waitFor(() => expect(listAvailableModels).toHaveBeenCalledTimes(2));
    // A second request during the refresh gets the old list and no new agent.
    expect(ids(await listCursorModelsForKey("key", 7))).toEqual(["old"]);
    expect(start).toHaveBeenCalledTimes(2);

    release();
    await vi.waitFor(async () =>
      expect(ids(await listCursorModelsForKey("key", 7))).toEqual(["new"]),
    );
    expect(start).toHaveBeenCalledTimes(2);
  });

  it("does not retain a failed probe", async () => {
    listAvailableModels.mockRejectedValueOnce(new Error("boom"));
    listAvailableModels.mockResolvedValueOnce(catalog("a"));
    const { listCursorModelsForKey } = await import("./cursor-models");

    await expect(listCursorModelsForKey("key", 7)).rejects.toMatchObject({
      reason: "unavailable",
    });
    expect(ids(await listCursorModelsForKey("key", 7))).toEqual(["a"]);
    expect(start).toHaveBeenCalledTimes(2);
  });

  it("waits for a live answer when fresh is required", async () => {
    vi.useFakeTimers({ toFake: ["Date"] });
    listAvailableModels.mockResolvedValueOnce(catalog("old"));
    listAvailableModels.mockResolvedValueOnce(catalog("new"));
    const { listCursorModelsForKey } = await import("./cursor-models");
    await listCursorModelsForKey("key", 7);

    vi.setSystemTime(Date.now() + 11 * 60_000);
    expect(ids(await listCursorModelsForKey("key", 7, { fresh: true }))).toEqual(["new"]);
  });
});
