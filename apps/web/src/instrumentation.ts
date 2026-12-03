// Runs once per server instance before it handles requests (Next.js
// instrumentation convention). Importing lib/feature-flags registers the
// DB-backed Settings → Features override reader on globalThis, so the
// env-style gates in pure modules (lib/analytics/*) honor overrides even on
// routes that never import lib/feature-flags themselves.
export async function register() {
  if (process.env.NEXT_RUNTIME === "nodejs") {
    await import("./lib/feature-flags");
  }
}
