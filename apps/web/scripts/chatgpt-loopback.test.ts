import { randomUUID } from "node:crypto";
import { request } from "node:http";
import { expect, it } from "vitest";
import { beginAuthorization } from "../src/lib/coach/chatgpt-oauth";
import { listenForAuthorization } from "./chatgpt-loopback";

it("accepts only the exact loopback callback and removes the code from the browser location", async () => {
  const listener = await listenForAuthorization((uri) => beginAuthorization(uri, `urn:uuid:${randomUUID()}`));
  try {
    const redirect = new URL(listener.attempt.redirectUri);
    expect(redirect.hostname).toBe("127.0.0.1");
    expect(redirect.pathname).toBe("/auth/callback");
    const params = new URLSearchParams({ state: listener.attempt.state, code: "fixture-code", client_id: "oaiapp_test" });
    const malformed = await fetch(new URL(`/auth/../callback?${params}`, redirect));
    expect(malformed.status).toBe(404);
    const wrongHost = await new Promise<number | undefined>((resolve, reject) => {
      request(`${redirect.href}?${params}`, { headers: { Host: `localhost:${redirect.port}` } }, (response) => {
        response.resume();
        resolve(response.statusCode);
      }).on("error", reject).end();
    });
    expect(wrongHost).toBe(400);
    const response = await fetch(`${redirect.href}?${params}`, { redirect: "manual" });
    expect(response.status).toBe(303);
    expect(response.headers.get("location")).toBe("/auth/complete");
    expect(response.headers.get("referrer-policy")).toBe("no-referrer");
    await expect(listener.callback).resolves.toEqual({ code: "fixture-code", clientId: "oaiapp_test" });
    expect((await fetch(`${redirect.href}?${params}`, { redirect: "manual" })).status).toBe(404);
  } finally {
    listener.close();
  }
});
