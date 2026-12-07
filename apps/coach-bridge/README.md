# coach-bridge (Coach Lab prototype)

A small Node service that runs Coach's LLM **on your own computer** instead of on the server. It drives the official `claude` CLI through the Claude Agent SDK, signed in with **your own** Claude subscription, and reads your health data through the lab server's MCP endpoint using your existing session token. The phone app talks to the bridge for chat and threads.

```
iPhone app ──HTTPS (tailnet)──▶ bridge (this) ──spawns──▶ claude CLI ──MCP/HTTP──▶ lab server /api/mcp
            X-Bridge-Key +                     your login                 Bearer <your session token>
            Bearer <session token>             (CLAUDE_CONFIG_DIR)
```

> **Lab prototype only.** Anthropic's Agent SDK docs say: *"Unless previously approved, Anthropic does not allow third party developers to offer claude.ai login or rate limits for their products, including agents built on the Claude Agent SDK."* This design has each person run the bridge themselves with their own login, but it has not been approved by Anthropic. Do not merge it to `main`, deploy it, or offer it to other people as a product. It lives on lab branches only.

## Setup (on the computer that will run Coach)

1. Install Node 22.18 or newer (type stripping is used, there is no build step) and [Claude Code](https://docs.claude.com/en/docs/claude-code/setup) so that `claude` is on your `PATH` (or set `CLAUDE_BIN`).
2. Sign the bridge in with your own subscription. The bridge keeps its own login, separate from any `~/.claude` you already have:

   ```sh
   CLAUDE_CONFIG_DIR=~/.coach-bridge/claude claude auth login
   CLAUDE_CONFIG_DIR=~/.coach-bridge/claude claude auth status   # loggedIn should be true
   ```
3. Install and start:

   ```sh
   cd apps/coach-bridge
   npm ci
   LAB_SERVER_URL=http://127.0.0.1:3790 npm start
   ```
4. Create the pairing key file and paste its contents into the app:

   ```sh
   npm run pair
   ```

   This writes the key to `~/.coach-bridge/pairing-key.txt` (mode 0600) and prints only that path, never the key.
5. Expose the bridge on your tailnet (HTTPS, tailnet only):

   ```sh
   tailscale serve --bg --https=8791 http://127.0.0.1:3791
   ```

   Lab example: `https://georges-mac-mini-1.tail1fdfb0.ts.net:8791`.

`npm run typecheck` runs `tsc`; `npm test` runs the suite (`node --test`, no Claude needed).

## Configuration

| Env | Default | Meaning |
| --- | --- | --- |
| `PORT` | `3791` | Listen port |
| `HOST` | `127.0.0.1` | Listen address. Keep it on loopback and let `tailscale serve` front it |
| `LAB_SERVER_URL` | `http://127.0.0.1:3790` | Lab server; MCP is at `<url>/api/mcp` |
| `COACH_BRIDGE_HOME` | `~/.coach-bridge` | Holds `config.json` (pairing key, 0600), `threads.json` (0600), `claude/` (the `CLAUDE_CONFIG_DIR`), `work/` (the agent's empty cwd) |
| `CLAUDE_BIN` | `claude` on `PATH` | Claude CLI to run |
| `CLAUDE_MODEL` | CLI default | Optional model override |
| `COACH_BRIDGE_FAKE_QUERY` | unset | `1` replaces Claude with a canned reply, for smoke tests only |

## HTTP API

- `GET /health` → `{ "ok": true }`. No auth, no details.
- Every other route needs `X-Bridge-Key: <pairing key>` (constant-time compare). Missing or wrong → **403**, never 401, because the iOS client signs the user out on any 401.
- `GET /status` → `{ ok, bridgeVersion, claude: { loggedIn, authMethod, subscriptionType } }`, from `claude auth status` run with the bridge's `CLAUDE_CONFIG_DIR`.
- `/api/*` also needs `Authorization: Bearer <lab session token>`. The bridge checks it against the lab MCP endpoint (a stateless `initialize`, cached for 60 s) and forwards it to the agent's MCP connection. **401** means the lab server rejected the token (or none was sent); an unreachable lab server is **502**.
- `GET /api/threads`, `POST /api/threads`, `GET /api/threads/:id`, `DELETE /api/threads/:id`, `POST /api/chat?stream=true` use the same JSON and SSE shapes as the production server's routes (`text_delta`, `tool_use_start`, `tool_use_end`, `done`, `error`, response header `x-thread-id`). Multipart (image) chat requests get an SSE `error` with kind `unsupported`.
- Error kinds: `claude_not_signed_in` (tells the user to run the login command above), `rate_limited` (plan usage limit), `overloaded`, `unsupported`, `bridge_error`.

## What the agent can do

Only the lab server's read-only `mcp__coach__*` data tools. Each turn runs `query()` with `tools: []` (no built-in tools), every known built-in on `disallowedTools`, `allowedTools: ["mcp__coach__*"]`, a `canUseTool` that denies anything not under `mcp__coach__`, `settingSources: []` (no `~/.claude` settings, memory or CLAUDE.md), `strictMcpConfig`, an empty working directory, and a turn cap. The child process environment is the bridge's environment with every `ANTHROPIC_*`, `CLAUDE_CODE_USE_BEDROCK/VERTEX`, API-key and base-URL variable removed and `CLAUDE_CONFIG_DIR` pointed at the bridge's own login, so only your subscription login can be used. Tokens, keys and message content are never logged.

## Limits of this prototype

- **Single user.** `threads.json` is one shared store; anyone holding the pairing key sees every thread. Run one bridge per person.
- No image attachments, no presentation blocks, no `trigger_whoop_sync` or plan saving (read-only tools only).
- Your computer must be on and the bridge running for Coach to answer.
- Thread history lives in `threads.json`; the model's own context lives in Claude's session files under `~/.coach-bridge/claude` and is resumed by session id (if those files vanish, the thread continues with a fresh model context).

## Dependency

The only runtime dependency is `@anthropic-ai/claude-agent-sdk` (pinned to `0.3.337`). It is the supported way to drive the `claude` CLI programmatically: it speaks the CLI's streaming protocol, gives typed options for tool restrictions and permissions, partial-message streaming, MCP server config and session resume. Re-implementing that by hand against the CLI's stream-json protocol would be more code and more drift risk. The SDK also lists a per-platform bundled CLI as an optional dependency; the bridge always passes `pathToClaudeCodeExecutable`, so `npm ci --omit=optional` works if you do not want that download. `typescript` and `@types/node` are dev-only (type checking; execution uses Node's type stripping).
