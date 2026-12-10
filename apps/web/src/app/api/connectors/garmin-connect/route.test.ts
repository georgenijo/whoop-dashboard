// @vitest-environment node
import { beforeEach, describe, expect, it, vi } from "vitest";

vi.mock("server-only", () => ({}));

const requireAuthMock = vi.fn();
const startLoginMock = vi.fn();
const submitMfaMock = vi.fn();
const getStateMock = vi.fn();
const hasPendingMock = vi.fn();
const clearPendingMock = vi.fn();
const removeTokensMock = vi.fn();
const logMock = vi.hoisted(() => ({ debug: vi.fn(), info: vi.fn(), warn: vi.fn(), error: vi.fn(), fatal: vi.fn() }));

vi.mock("@/lib/auth", () => ({ requireAuth: (...a: unknown[]) => requireAuthMock(...a) }));
vi.mock("@/lib/logger", () => ({ forModule: () => logMock }));
vi.mock("@/lib/garmin/connect-web", async () => {
  const actual = await vi.importActual<typeof import("@/lib/garmin/connect-web/errors")>("@/lib/garmin/connect-web/errors");
  return {
    GarminConnectError: actual.GarminConnectError,
    startLogin: (...a: unknown[]) => startLoginMock(...a),
    submitMfaCode: (...a: unknown[]) => submitMfaMock(...a),
    getConnectState: (...a: unknown[]) => getStateMock(...a),
    hasPendingMfa: (...a: unknown[]) => hasPendingMock(...a),
    clearPendingMfa: (...a: unknown[]) => clearPendingMock(...a),
    removeConnectTokens: (...a: unknown[]) => removeTokensMock(...a),
  };
});

import { GarminConnectError } from "@/lib/garmin/connect-web/errors";
import { DELETE, GET, POST } from "./route";
import { POST as MFA_POST } from "./mfa/route";

const SECRET_PASSWORD = "pw-should-never-leak-9f3";
const post = (body: unknown, url = "http://localhost/api/connectors/garmin-connect") =>
  new Request(url, { method: "POST", body: JSON.stringify(body) });

describe("/api/connectors/garmin-connect", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    requireAuthMock.mockResolvedValue({ user: { id: 7 } });
    getStateMock.mockReturnValue("disconnected");
    hasPendingMock.mockReturnValue(false);
  });

  it("requires authentication on every method", async () => {
    requireAuthMock.mockRejectedValue(new Response("unauthorized", { status: 401 }));
    await expect(GET(new Request("http://localhost/x"))).rejects.toBeInstanceOf(Response);
    await expect(POST(post({ email: "a@b.c", password: "x" }))).rejects.toBeInstanceOf(Response);
    await expect(DELETE(new Request("http://localhost/x", { method: "DELETE" }))).rejects.toBeInstanceOf(Response);
    await expect(MFA_POST(post({ code: "123456" }))).rejects.toBeInstanceOf(Response);
    expect(startLoginMock).not.toHaveBeenCalled();
    expect(submitMfaMock).not.toHaveBeenCalled();
    expect(removeTokensMock).not.toHaveBeenCalled();
  });

  it("GET reports the caller's state and never any token", async () => {
    getStateMock.mockReturnValue("needs_reconnect");
    const res = await GET(new Request("http://localhost/x"));
    expect(await res.json()).toEqual({ provider: "garmin_connect", status: "needs_reconnect", mfa_pending: false });
    expect(getStateMock).toHaveBeenCalledWith(7);
    expect(res.headers.get("cache-control")).toBe("no-store");
  });

  it("POST signs in as the caller and never returns or logs the password", async () => {
    startLoginMock.mockResolvedValue({ status: "connected" });
    const res = await POST(post({ email: " runner@example.test ", password: SECRET_PASSWORD }));
    expect(res.status).toBe(200);
    expect(startLoginMock).toHaveBeenCalledWith({ userId: 7, email: "runner@example.test", password: SECRET_PASSWORD });
    const text = await res.text();
    expect(JSON.parse(text)).toEqual({ provider: "garmin_connect", status: "connected", mfa_pending: false });
    expect(text).not.toContain(SECRET_PASSWORD);
    expect(JSON.stringify(Object.values(logMock).map((m) => m.mock.calls))).not.toContain(SECRET_PASSWORD);
  });

  it("POST answers needs_mfa when Garmin asks for a code", async () => {
    startLoginMock.mockResolvedValue({ status: "needs_mfa" });
    const res = await POST(post({ email: "a@b.c", password: SECRET_PASSWORD }));
    expect(await res.json()).toEqual({ provider: "garmin_connect", status: "needs_mfa", mfa_pending: true });
  });

  it("POST maps a bad password to 400 and a throttle to 429 with Retry-After, without the password", async () => {
    startLoginMock.mockRejectedValueOnce(new GarminConnectError("invalid_credentials", "Garmin did not accept that email and password."));
    let res = await POST(post({ email: "a@b.c", password: SECRET_PASSWORD }));
    expect(res.status).toBe(400);
    expect(await res.json()).toMatchObject({ error: "invalid_credentials" });

    startLoginMock.mockRejectedValueOnce(new GarminConnectError("rate_limited", "Too many sign-in attempts.", { retryAfterS: 600 }));
    res = await POST(post({ email: "a@b.c", password: SECRET_PASSWORD }));
    expect(res.status).toBe(429);
    expect(res.headers.get("retry-after")).toBe("600");
    expect(JSON.stringify(Object.values(logMock).map((m) => m.mock.calls))).not.toContain(SECRET_PASSWORD);
    expect(JSON.stringify(Object.values(logMock).map((m) => m.mock.calls))).not.toContain("a@b.c");
  });

  it("POST rejects missing or oversized fields without calling Garmin", async () => {
    for (const body of [{}, { email: "a@b.c" }, { password: "x" }, { email: "a@b.c", password: "x".repeat(300) }]) {
      const res = await POST(post(body));
      expect(res.status).toBe(400);
    }
    const bad = await POST(new Request("http://localhost/x", { method: "POST", body: "{not json" }));
    expect(bad.status).toBe(400);
    expect(startLoginMock).not.toHaveBeenCalled();
  });

  it("DELETE forgets the caller's tokens and any pending sign-in", async () => {
    removeTokensMock.mockReturnValue(1);
    const res = await DELETE(new Request("http://localhost/x", { method: "DELETE" }));
    expect(await res.json()).toEqual({ ok: true, removed: 1 });
    expect(removeTokensMock).toHaveBeenCalledWith(7);
    expect(clearPendingMock).toHaveBeenCalledWith(7);
  });

  it("MFA: submits the code for the caller, and reports a wrong or expired code", async () => {
    submitMfaMock.mockResolvedValueOnce({ status: "connected" });
    getStateMock.mockReturnValue("connected");
    let res = await MFA_POST(post({ code: "246 810" }, "http://localhost/api/connectors/garmin-connect/mfa"));
    expect(res.status).toBe(200);
    expect(submitMfaMock).toHaveBeenCalledWith({ userId: 7, code: "246810" });
    expect(await res.json()).toEqual({ provider: "garmin_connect", status: "connected", mfa_pending: false });

    submitMfaMock.mockRejectedValueOnce(new GarminConnectError("mfa_invalid", "That code was not accepted."));
    res = await MFA_POST(post({ code: "000000" }));
    expect(res.status).toBe(400);
    submitMfaMock.mockRejectedValueOnce(new GarminConnectError("mfa_expired", "That sign-in expired."));
    res = await MFA_POST(post({ code: "000000" }));
    expect(res.status).toBe(410);

    res = await MFA_POST(post({ code: "no way!" }));
    expect(res.status).toBe(400);
  });
});
