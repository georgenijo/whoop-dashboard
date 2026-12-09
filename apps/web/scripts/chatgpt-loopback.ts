import { createServer } from "node:http";
import { beginAuthorization, ChatGptOAuthError, readAuthorizationCallback } from "../src/lib/coach/chatgpt-oauth";

const LOOPBACK = "127.0.0.1";
const CALLBACK = "/auth/callback";
const COMPLETE = "/auth/complete";

export async function listenForAuthorization(
  createAttempt: (redirectUri: string) => ReturnType<typeof beginAuthorization>,
) {
  const server = createServer();
  server.setTimeout(5_000, (socket) => socket.destroy());
  await new Promise<void>((resolve, reject) => {
    server.once("error", reject);
    server.listen(0, LOOPBACK, () => {
      server.off("error", reject);
      resolve();
    });
  });
  const address = server.address();
  if (!address || typeof address === "string") {
    server.close();
    throw new ChatGptOAuthError("unavailable");
  }
  const attempt = createAttempt(`http://${LOOPBACK}:${address.port}${CALLBACK}`);
  const authority = `${LOOPBACK}:${address.port}`;
  type Callback = ReturnType<typeof readAuthorizationCallback>;
  let finish!: (value: Callback) => void;
  let fail!: (error: ChatGptOAuthError) => void;
  const callback = new Promise<Callback>((resolve, reject) => { finish = resolve; fail = reject; });
  let accepted = false;

  server.on("request", (request, response) => {
    response.setHeader("Cache-Control", "no-store");
    response.setHeader("Referrer-Policy", "no-referrer");
    response.setHeader("Content-Type", "text/plain; charset=utf-8");
    response.setHeader("X-Content-Type-Options", "nosniff");
    response.setHeader("Connection", "close");
    if (request.method !== "GET" || request.headers.host !== authority || !request.url) {
      response.writeHead(400).end("Invalid loopback request.");
      return;
    }
    const queryStart = request.url.indexOf("?");
    const path = queryStart === -1 ? request.url : request.url.slice(0, queryStart);
    if (path === COMPLETE && accepted) {
      response.end("Browser authorization received. Return to your terminal to finish.");
      return;
    }
    if (path !== CALLBACK || accepted) {
      response.writeHead(404).end("No pending authorization for this path.");
      return;
    }
    try {
      const result = readAuthorizationCallback(new URLSearchParams(queryStart === -1 ? "" : request.url.slice(queryStart + 1)), attempt);
      accepted = true;
      response.writeHead(303, { Location: COMPLETE }).end();
      finish(result);
    } catch (error) {
      response.writeHead(400).end("Authorization did not complete. Return to your terminal.");
      // Ignore unrelated requests with missing or invalid state.
      if (error instanceof ChatGptOAuthError && error.reason !== "invalid_callback") {
        accepted = true;
        fail(error);
      }
    }
  });
  const timeout = setTimeout(() => fail(new ChatGptOAuthError("unavailable")), 5 * 60 * 1000);
  return { attempt, callback, close: () => {
    clearTimeout(timeout);
    server.close();
  } };
}
