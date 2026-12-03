// @vitest-environment node
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

vi.mock("server-only", () => ({}));

const requireAuthMock = vi.fn();
const getIntegrationMock = vi.fn();
const getSyncLogsMock = vi.fn();
const saveKeyMock = vi.fn();
const removeKeyMock = vi.fn();
const runSyncMock = vi.fn();

vi.mock("@/lib/auth", () => ({ requireAuth: (...a: unknown[]) => requireAuthMock(...a) }));
vi.mock("@/lib/db/integrations", () => ({ getIntegration: (...a: unknown[]) => getIntegrationMock(...a) }));
vi.mock("@/lib/db", () => ({ getSyncLogs: (...a: unknown[]) => getSyncLogsMock(...a) }));
vi.mock("@/lib/garmin/sync", () => ({
  GARMIN_PROVIDER: "garmin",
  saveGarminKey: (...a: unknown[]) => saveKeyMock(...a),
  removeGarminKey: (...a: unknown[]) => removeKeyMock(...a),
  runGarminSync: (...a: unknown[]) => runSyncMock(...a),
}));

import { GarminApiError } from "@/lib/garmin/client";
import { DELETE, GET, POST } from "./route";

const post = (body: unknown) =>
  new Request("http://localhost/api/connectors/garmin", { method: "POST", body: JSON.stringify(body) });

describe("/api/connectors/garmin", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    process.env.GARMIN = "1";
    requireAuthMock.mockResolvedValue({ user: { id: 7 } });
    getIntegrationMock.mockReturnValue(null);
    getSyncLogsMock.mockReturnValue([]);
    runSyncMock.mockResolvedValue({
      success: true,
      fetched: 3,
      linked: 2,
      created: 1,
      hk_merged: 0,
      backfill: true,
    });
  });
  afterEach(() => {
    delete process.env.GARMIN;
  });

  it("is a 404 before auth when GARMIN is off", async () => {
    delete process.env.GARMIN;
    for (const res of [
      await GET(new Request("http://localhost/api/connectors/garmin")),
      await POST(post({ sync: true })),
      await DELETE(new Request("http://localhost/api/connectors/garmin", { method: "DELETE" })),
    ]) {
      expect(res.status).toBe(404);
    }
    expect(requireAuthMock).not.toHaveBeenCalled();
  });

  it("GET reports disconnected / connected / needs_reconnect for the caller only", async () => {
    let res = await GET(new Request("http://localhost/api/connectors/garmin"));
    expect((await res.json()).status).toBe("disconnected");

    getIntegrationMock.mockReturnValue({ needs_reauth: false, access_token: "secret-key" });
    getSyncLogsMock.mockReturnValue([
      { source: "garmin", status: "ok", started_at: "2026-12-01T00:00:00.000Z", error_message: null },
    ]);
    res = await GET(new Request("http://localhost/api/connectors/garmin"));
    const body = await res.json();
    expect(body).toMatchObject({ status: "connected", last_sync_at: "2026-12-01T00:00:00.000Z" });
    expect(JSON.stringify(body)).not.toContain("secret-key");
    expect(getIntegrationMock).toHaveBeenCalledWith(7, "garmin");

    getIntegrationMock.mockReturnValue({ needs_reauth: true });
    res = await GET(new Request("http://localhost/api/connectors/garmin"));
    expect((await res.json()).status).toBe("needs_reconnect");
  });

  it("POST validates the key with Garmin, saves it, syncs, and never echoes it", async () => {
    getIntegrationMock.mockReturnValue({ needs_reauth: false });
    const res = await POST(post({ api_key: "  my-personal-key  " }));
    expect(res.status).toBe(200);
    expect(saveKeyMock).toHaveBeenCalledWith(7, "my-personal-key");
    expect(runSyncMock).toHaveBeenCalledWith({ userId: 7 });
    const text = await res.text();
    expect(text).not.toContain("my-personal-key");
    expect(JSON.parse(text).sync).toMatchObject({ success: true, fetched: 3, linked: 2, created: 1 });
  });

  it("POST rejects a key Garmin refuses without saving or syncing", async () => {
    saveKeyMock.mockRejectedValue(new GarminApiError("Garmin token exchange failed (HTTP 401)", 401));
    const res = await POST(post({ api_key: "bad" }));
    expect(res.status).toBe(400);
    expect(await res.json()).toEqual({ error: "key_rejected" });
    expect(runSyncMock).not.toHaveBeenCalled();
  });

  it("POST maps a Garmin outage to 502 and malformed input to 400", async () => {
    saveKeyMock.mockRejectedValue(new GarminApiError("down", 503));
    expect((await POST(post({ api_key: "k" }))).status).toBe(502);
    expect((await POST(post({ api_key: "has space" }))).status).toBe(400);
    expect((await POST(post({ api_key: "x".repeat(600) }))).status).toBe(400);
    expect((await POST(post({}))).status).toBe(400);
    expect((await POST(new Request("http://localhost/x", { method: "POST", body: "nope" }))).status).toBe(400);
  });

  it("POST {sync:true} re-syncs without touching the key; DELETE forgets it", async () => {
    getIntegrationMock.mockReturnValue({ needs_reauth: false });
    expect((await POST(post({ sync: true }))).status).toBe(200);
    expect(saveKeyMock).not.toHaveBeenCalled();

    removeKeyMock.mockReturnValue(1);
    const res = await DELETE(new Request("http://localhost/api/connectors/garmin", { method: "DELETE" }));
    expect(await res.json()).toEqual({ ok: true, removed: 1 });
    expect(removeKeyMock).toHaveBeenCalledWith(7);
  });
});
