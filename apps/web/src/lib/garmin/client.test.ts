// @vitest-environment node
import { describe, expect, it, vi } from "vitest";

vi.mock("server-only", () => ({}));

import {
  exchangePersonalKey,
  GarminApiError,
  jwtExpiryIso,
  listActivities,
  parseTokenResponse,
} from "./client";

function jwt(expSec: number): string {
  const b64 = (o: unknown) => Buffer.from(JSON.stringify(o)).toString("base64url");
  return `${b64({ alg: "RS256" })}.${b64({ exp: expSec, sub: "x" })}.sig`;
}

describe("token parsing", () => {
  it("parses a plain-text JWT body and reads its exp claim", () => {
    const exp = Math.floor(Date.parse("2026-12-04T12:00:00Z") / 1000);
    const token = parseTokenResponse(`${jwt(exp)}\n`);
    expect(token.accessToken).toBe(jwt(exp));
    expect(token.expiresAt).toBe("2026-12-04T12:00:00.000Z");
  });

  it("tolerates quotes, and a token without a readable exp", () => {
    expect(parseTokenResponse(`"abc.def.ghi"`).accessToken).toBe("abc.def.ghi");
    expect(parseTokenResponse("opaque-token").expiresAt).toBeNull();
    expect(jwtExpiryIso("not-a-jwt")).toBeNull();
  });

  it("rejects empty, JSON and HTML bodies", () => {
    expect(() => parseTokenResponse("")).toThrow(GarminApiError);
    expect(() => parseTokenResponse('{"error":"nope"}')).toThrow(GarminApiError);
    expect(() => parseTokenResponse("<html>oops</html>")).toThrow(GarminApiError);
  });
});

describe("exchangePersonalKey", () => {
  it("POSTs the key as an ApiKey header with no body and returns the plain-text token", async () => {
    const exp = Math.floor(Date.now() / 1000) + 86_400;
    const fetchMock = vi.fn(async () => new Response(jwt(exp), { headers: { "content-type": "text/plain" } }));
    const token = await exchangePersonalKey("secret-key", fetchMock as unknown as typeof fetch);
    expect(token.accessToken).toBe(jwt(exp));
    const [url, init] = fetchMock.mock.calls[0] as unknown as [string, RequestInit];
    expect(url).toBe(
      "https://personal.connectapi.garmin.com/personalapitoken-service/personal-api/personal-api-key/token",
    );
    expect(init.method).toBe("POST");
    expect((init.headers as Record<string, string>).Authorization).toBe("ApiKey secret-key");
    expect(init.body).toBeUndefined();
  });

  it("flags a rejected credential and never echoes the key in the error", async () => {
    const fetchMock = vi.fn(async () => new Response("nope", { status: 401 }));
    const err = await exchangePersonalKey("secret-key", fetchMock as unknown as typeof fetch).catch((e) => e);
    expect(err).toBeInstanceOf(GarminApiError);
    expect(err.credentialRejected).toBe(true);
    expect(err.message).not.toContain("secret-key");
  });

  it("does not flag a server error as a rejected credential", async () => {
    const fetchMock = vi.fn(async () => new Response("boom", { status: 500 }));
    const err = await exchangePersonalKey("k", fetchMock as unknown as typeof fetch).catch((e) => e);
    expect(err.credentialRejected).toBe(false);
  });
});

describe("listActivities", () => {
  it("sends a Bearer token and pages until a short page", async () => {
    const page = (n: number, offset: number) =>
      Array.from({ length: n }, (_, i) => ({ activityId: offset + i, startTimeGMT: "2026-11-30 22:51:40" }));
    const fetchMock = vi
      .fn()
      .mockResolvedValueOnce(Response.json(page(2, 0)))
      .mockResolvedValueOnce(Response.json(page(1, 2)));
    const out = await listActivities(
      "tok",
      { startDate: "2026-09-01", pageSize: 2 },
      fetchMock as unknown as typeof fetch,
    );
    expect(out).toHaveLength(3);
    const [url, init] = fetchMock.mock.calls[0] as unknown as [string, RequestInit];
    expect(url).toContain("/activitylist-service/activities/search/activities?");
    expect(url).toContain("startDate=2026-09-01");
    expect(url).toContain("sortOrder=desc");
    expect((init.headers as Record<string, string>).Authorization).toBe("Bearer tok");
    expect(fetchMock).toHaveBeenCalledTimes(2);
  });

  it("throws on a non-array body", async () => {
    const fetchMock = vi.fn(async () => Response.json({ message: "x" }));
    await expect(listActivities("t", {}, fetchMock as unknown as typeof fetch)).rejects.toThrow(GarminApiError);
  });
});
