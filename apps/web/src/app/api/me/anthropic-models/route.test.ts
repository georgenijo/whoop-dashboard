// @vitest-environment node
import { beforeEach, describe, expect, it, vi } from "vitest";
vi.mock("server-only", () => ({}));
const mocks = vi.hoisted(() => ({ auth: vi.fn(), resolve: vi.fn(), list: vi.fn(), failure: vi.fn() }));
vi.mock("@/lib/db", () => ({ getUserSettings: vi.fn(), latestProviderTurnFailure: mocks.failure }));
vi.mock("@/lib/auth", () => ({ requireAuth: mocks.auth }));
vi.mock("@/lib/coach/api-key", async (importOriginal) => ({
  ...await importOriginal<typeof import("@/lib/coach/api-key")>(),
  resolveApiKeyForUser: mocks.resolve,
}));
vi.mock("@/lib/coach/anthropic-models", async (importOriginal) => ({
  ...await importOriginal<typeof import("@/lib/coach/anthropic-models")>(),
  listAnthropicModelsForKey: mocks.list,
}));
import { GET } from "./route";
import { MissingApiKeyError } from "@/lib/coach/api-key";
import { AnthropicModelCatalogError } from "@/lib/coach/anthropic-models";
import { recordKeyAccepted, resetKeyAcceptance } from "@/lib/coach/key-acceptance";

beforeEach(() => {
  Object.values(mocks).forEach((mock) => mock.mockReset());
  mocks.auth.mockResolvedValue({ user: { id: 7 } });
  mocks.resolve.mockReturnValue({ key: "personal", origin: "user" });
  mocks.failure.mockReturnValue(null);
  resetKeyAcceptance();
});

describe("Anthropic catalog endpoint", () => {
  const req = () => new Request("http://localhost/api/me/anthropic-models");
  it("returns the authenticated account's catalog without keys or caching", async () => {
    mocks.list.mockResolvedValue([{ id: "claude-opus-4-6" }]);
    const res = await GET(req());
    expect(await res.json()).toEqual({ status: "ready", models: [{ id: "claude-opus-4-6" }], recent_failure: null });
    expect(mocks.resolve).toHaveBeenCalledWith(7);
    expect(mocks.list).toHaveBeenCalledWith("personal");
    expect(res.headers.get("cache-control")).toBe("private, no-store");
  });
  it.each(["invalid_key", "unavailable"] as const)("reports %s independently of Cursor", async (reason) => {
    mocks.list.mockRejectedValue(new AnthropicModelCatalogError(reason));
    expect(await (await GET(req())).json()).toEqual({ status: reason, models: [], recent_failure: null });
  });
  it("gates an unconfigured provider", async () => {
    mocks.resolve.mockImplementation(() => { throw new MissingApiKeyError(); });
    expect(await (await GET(req())).json()).toEqual({ status: "not_configured", models: [], recent_failure: null });
    expect(mocks.list).not.toHaveBeenCalled();
  });
  it("reports the latest Anthropic turn's actionable failure alongside the catalog", async () => {
    mocks.list.mockResolvedValue([]);
    mocks.failure.mockReturnValue({ reason: "quota", at: "2026-12-09T15:00:00.000Z" });
    expect(await (await GET(req())).json()).toEqual({
      status: "ready", models: [], recent_failure: { reason: "quota", at: "2026-12-09T15:00:00.000Z" },
    });
    expect(mocks.failure).toHaveBeenCalledWith(7, "anthropic");
  });
  it("drops a key rejection once the same key has worked since", async () => {
    mocks.list.mockResolvedValue([]);
    const rejected = { reason: "invalid_key", at: "2026-12-06T20:08:37.136Z" };
    mocks.failure.mockReturnValue(rejected);
    expect((await (await GET(req())).json()).recent_failure).toEqual(rejected);
    recordKeyAccepted("anthropic", "personal", Date.parse(rejected.at) + 1);
    expect((await (await GET(req())).json()).recent_failure).toBeNull();
  });
  it("preserves authentication failures", async () => {
    mocks.auth.mockRejectedValue(new Response("Unauthorized", { status: 401 }));
    expect((await GET(req())).status).toBe(401);
    expect(mocks.resolve).not.toHaveBeenCalled();
  });
});
