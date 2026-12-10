# Environment and deployment

This is the canonical production runbook. Production runs on Fleet node
`opti`; the Oracle VM that used to host it (`whoop-vm`) stopped serving
Whoop Dashboard on 2026-08-10 and is not part of the deploy path (see the legacy appendix at the end of this
document). Never paste secret values into this document, an issue, a pull
request, or a command log.

## Production topology

```text
coach.georgenijo.com ─┐   Cloudflare Access-gated
                      ├─ Cloudflare Tunnel `opti-murmur` ─> opti:127.0.0.1:8501
coach-api.georgenijo.com ─┘   bearer-only, no Access        │
                                                             ├─ Next.js web + API
                                                             ├─ Cursor Agent
                                                             └─ SQLite (local WAL file)
```

- Fleet name: `opti` (Linux Mint, tailnet `opti`, 100.82.135.53 —
  informational only, do not hard-code it into scripts or commands).
- Runtime user: `george`, with passwordless sudo. `whoop-web` is a **system**
  systemd unit (`/etc/systemd/system/whoop-web.service`), not a user unit —
  operations need `sudo` on `opti`.
- Build/runtime Node: NVM `20.20.2` for a stable native-module ABI — pinned
  in the repo root `.nvmrc`, which CI also reads via `node-version-file`
  (issue #500).
- Public ingress: a single shared, box-level Cloudflare Tunnel named
  `opti-murmur` (`dac9359e-51bd-4ad9-8389-dd510127c04e`), configured at
  `/etc/cloudflared/config.yml` and run by the system `cloudflared.service`.
  It also fronts other services on `opti` (e.g. the Murmur log receiver) —
  it is not whoop-dashboard's own tunnel. No nginx, no certbot, no public IP.
- `coach.georgenijo.com` is gated by Cloudflare Access (george.nijo8@gmail.com)
  with a path-scoped bypass app for the Whoop webhook endpoint.
  `coach-api.georgenijo.com` stays bearer-only, with no Access policy.
- `ufw` is default-deny on `opti`; the tailnet is fully trusted, with
  LAN-scoped allows only for unrelated services (Home Assistant, go2rtc).
- GitHub Actions: CI only. Production deploys are operator-triggered.

## Production filesystem

```text
/home/george/Documents/whoop-dashboard/
├── .git                          in-place production checkout (also the deploy source)
├── apps/web                      Next.js app (WorkingDirectory for whoop-web.service)
│   └── .env.local                canonical application secrets (mode 0600)
└── shared/whoop_data.db          canonical SQLite database
```

Production deploys directly in this checkout — there is no separate
`releases/`/`current` symlink tree and no isolated build worktree. The JWT
signing key is not part of `.env.local`; it is injected via a root-owned, mode-600
systemd drop-in at `/etc/systemd/system/whoop-web.service.d/override.conf`,
kept out of this repository.

## Configuration locations

| Location | Tracked | Purpose |
|---|---:|---|
| `.env.example` | yes | Operator-facing application template |
| `/home/george/Documents/whoop-dashboard/apps/web/.env.local` | no | Canonical production application configuration loaded by Next.js |
| `/etc/systemd/system/whoop-web.service.d/override.conf` | no | JWT signing key drop-in (root-owned, mode 600, not in repo) |
| `/etc/cloudflared/config.yml` | no | Shared box-level tunnel config (not whoop-dashboard-specific, not in repo) |
| `systemd/whoop-web.service` | yes | Reference copy of the deployed system unit |
| `systemd/whoop-cloudflared.service` | yes | Historical — superseded by the shared system `cloudflared.service`; not currently deployed |
| `systemd/whoop-web-refresh.{service,timer}` | yes | Reference copy of the refresh-only keepalive units (#273) — not installed by `scripts/deploy`, see "Refresh-only keepalive" below |
| `/etc/whoop-web-refresh.header` | no | `root:george`-owned, mode-640 curl header file (`Authorization: Bearer <secret>`) read by the keepalive unit — kept out of argv, not in repo. Owner group MUST match the unit's `User=` (george), not root-only, or the unit (which deliberately does not run as root) can never read it |

## Application variables

| Variable | Required when | Consumer |
|---|---|---|
| `WHOOP_CLIENT_ID` | Whoop OAuth or sync is enabled | OAuth and sync |
| `WHOOP_CLIENT_SECRET` | Whoop OAuth or sync is enabled | OAuth and sync |
| `WHOOP_STATE_SECRET` | Connect Whoop is enabled | Signed OAuth state |
| `WHOOP_REDIRECT_URI` | Callback differs from the public default | Whoop OAuth |
| `VAULT_KEY` | Encrypted integrations or BYOK keys are used | Token/key vault |
| `JWT_SIGNING_KEY` | Authenticated web or iOS sessions are used | Session JWTs |
| `ANTHROPIC_API_KEY` | Shared Anthropic fallback is wanted | Coach (only for accounts `COACH_SHARED_KEYS` allows) |
| `CURSOR_API_KEY` | Shared Cursor fallback is wanted | Coach (only for accounts `COACH_SHARED_KEYS` allows) |
| `GARMIN_CONNECT_CONSUMER_KEY` / `GARMIN_CONNECT_CONSUMER_SECRET` | Pin Garmin Connect's public app identity instead of fetching it | Optional, set both or neither. Used by "Garmin Connect (workouts to your watch)" sign-in; unset, the server fetches the identity once per process from garth's published `oauth_consumer.json`. Needs `VAULT_KEY` (tokens are stored encrypted). No other config: the daily device-send top-up rides the existing 30-minute keepalive timer on `/api/whoop/refresh` |
| `COACH_SHARED_KEYS` | Someone other than the operator should use the shared keys | Unset/`admin` = only the `ADMIN_APPLE_SUB` account (fails closed when that is unset); `all` = every signed-in account (single-user installs, local dev); anything else = nobody. Everyone else brings their own Anthropic/Cursor key or connects their own ChatGPT plan |
| `COACH_CHATGPT_CREDENTIALS_FILE` | The operator's server-file ChatGPT grant is used | Absolute path to the operator's protected credential file. Not needed for in-app ChatGPT connections |
| `COACH_CURSOR_AGENT_BIN` | Cursor models are enabled | Absolute Cursor Agent launcher path |
| `COACH_CURSOR_TRANSPORT` | Cursor ACP rollout is enabled | `legacy` (default) or `acp`; controls both model discovery and turns |
| `COACH_CURSOR_MIN_AVAILABLE_MB` | Fail fast instead of spawning into a memory-pinned cgroup | Unset = off. Legacy transport only; compares against min(host `MemAvailable`, cgroup `memory.max` minus working set) and fails open when unreadable (#475-A) |
| `COACH_CURSOR_ACP_IDLE_TTL_MS` | ACP session idle lifetime needs tuning | Default 600000 (10 minutes) |
| `COACH_CURSOR_ACP_MAX_SESSIONS` | ACP process capacity needs tuning | Default 4 live sessions |
| `COACH_TURN_ROUTING` | Measuring the #489 turn router | Unset/anything else = off. `shadow` records the router's lane, tool envelope, confidence, features and `router_ms` in `chat_logs.details.routing` (plus `timing.router_ms`) next to the tools the turn actually used (`observed_tools`); execution is unchanged. No enforcing mode exists yet |
| `CURSOR_BACKEND_URL` | Cursor endpoint override is needed | Coach model discovery and turns |
| `PUBLIC_ORIGIN` | Production redirects are generated | Web auth |
| `ADMIN_APPLE_SUB` | Admin tools or personal ChatGPT plan usage are enabled | Operator account binding |
| `WHOOP_REFRESH_SECRET` | Refresh-only keepalive timer is enabled (#273) | `POST /api/whoop/refresh` bearer auth — fails closed (404) when unset |
| `COACH_KEY_PROBE` | Optional; `on` enables the shared-key probe (#525) | Each keepalive tick also checks the shared `CURSOR_API_KEY` against Cursor's `GET /v1/models` (no model turn) and records `ok`/`invalid`/`unreachable` in `credential_health`, shown on `/logs`. Two consecutive rejections open one incident (hook: `registerSharedCredentialIncidentHandler` in `lib/coach/shared-key-probe.ts`). Off by default; requires the keepalive timer |
| `LOG_LEVEL` | Default logging is not wanted | Structured logger |
| `APPLE_BUNDLE_ID` | Native Sign in with Apple is enabled | iOS identity verification |
| `APPLE_SERVICES_ID` | Web Sign in with Apple is enabled | Web Apple OAuth |
| `APPLE_TEAM_ID` | Web Sign in with Apple is enabled | Web Apple OAuth |
| `APPLE_KEY_ID` | Web Sign in with Apple is enabled | Web Apple OAuth |
| `APPLE_PRIVATE_KEY` | Web Sign in with Apple is enabled | Web Apple OAuth |
| `APPLE_REDIRECT_URI` | Apple callback differs from derived origin | Web Apple OAuth |
| `APNS_KEY_ID` | Push delivery is enabled | APNs |
| `APNS_TEAM_ID` | Push delivery is enabled | APNs |
| `APNS_BUNDLE_ID` | Push delivery is enabled | APNs |
| `APNS_PRIVATE_KEY` | Push delivery is enabled | APNs |
| `APNS_ENVIRONMENT` | Push delivery is enabled | APNs |
| `ENABLE_PUSH_DEBUG` | Temporary push diagnostics are explicitly wanted | Debug route |
| `WHOOP_REAUTH_PUSH` | Opting in to the Whoop-disconnected push (`log` = record only, `on` = send); default off | Reauth push (#287) |
| `COACH_FAILURE_ALERTS` | Sustained-failure alerting is wanted: `log` (track + log only) or `push` (also APNs to the `ADMIN_APPLE_SUB` user). Unset = off | Failure alerts (#444) |

`ENABLE_PUSH_DEBUG` must remain unset or `0` during normal production.

## Connect a personal ChatGPT plan

Anyone signed in to Coach can connect their own ChatGPT plan from **Settings →
ChatGPT access** (web) or **Settings → Provider keys → ChatGPT** (iPhone). Each
person's grant is encrypted in their own `user_settings` row
(`chatgpt_connection`) and only ever serves their own replies; nothing on the
server needs configuring beyond `VAULT_KEY`. OpenAI's sign-in only returns to a
`127.0.0.1` address on the signing-in device, so:

- **iPhone**: the app listens on `127.0.0.1` while the sign-in sheet is open and
  finishes automatically.
- **Web**: after approving, the browser lands on a `127.0.0.1` page that does
  not load; paste that page's address into Settings and press **Finish**.

The server keeps the PKCE verifier and exchanges the code
(`lib/coach/chatgpt-connections.ts`), reusing this server's OpenAI host ID (the
`.host-id` file below when configured, otherwise `app_settings.chatgpt_host_id`).
Connecting ChatGPT selects the plan's first model when the person has no other
working provider. An in-app connection takes precedence over the operator's
server-file grant below for the same account.

### Operator server-file grant (original setup)

This uses OpenAI's plan-usage flow for eligible self-hosted apps. The server
sends Coach prompts and relevant tool results to OpenAI when the operator
selects **ChatGPT** in the model picker. Plan usage follows the authorization
you grant in the OpenAI browser step. [OpenAI self-hosted setup](https://developers.openai.com/siwc/token-sharing-open-source/self-hosted-vms)

Run the setup commands from `apps/web` with the repository's Node version and
installed dependencies. Use absolute file paths outside the checkout, inside
dedicated directories with mode `0700`. Run server commands as the web service
user. The import and export steps need that service's `ADMIN_APPLE_SUB` in the
CLI process. The commands below load it from `.env.local`. If your service
sets it elsewhere, load that environment into the CLI process instead.

1. On the server, create a protected directory and run
   `node --import tsx scripts/chatgpt-setup.ts init-server /absolute/path/chatgpt.json`.
2. On the Mac, run
   `node --import tsx scripts/chatgpt-setup.ts authorize /absolute/path/chatgpt-transfer.json`.
   Sign in through the browser and approve ChatGPT plan usage.
3. Transfer the Mac file to the server's protected directory over a secure
   channel that preserves mode `0600`. Run
   `node --env-file=.env.local --import tsx scripts/chatgpt-setup.ts import /absolute/path/chatgpt.json /absolute/path/chatgpt-transfer.json`.
   Remove the transfer copies after import. The web service owns token renewal.
4. Set `COACH_CHATGPT_CREDENTIALS_FILE=/absolute/path/chatgpt.json` in the web
   service environment and restart through the normal release workflow. Sign
   into Coach with the configured Apple admin account, open the model picker,
   select one of the ChatGPT models, and ask a question that reads Whoop data.

Keep the server credential and its adjacent `.host-id` file. For reauthorization,
follow the flow in `node --import tsx scripts/chatgpt-setup.ts --help` and load
the same environment for `export-registration` as for `import`. To disable,
remove `COACH_CHATGPT_CREDENTIALS_FILE` from the web service environment. You can
revoke plan access in ChatGPT settings.

## Normal deployment

Install Cursor Agent once as the runtime user before enabling Cursor models:

```bash
fleet exec opti 'curl https://cursor.com/install -fsS | bash'
fleet exec opti '/home/george/.local/bin/cursor-agent --version'
```

Keep `COACH_CURSOR_AGENT_BIN=/home/george/.local/bin/cursor-agent` in
`apps/web/.env.local`. `scripts/deploy` is the canonical release path. Before
building or restarting, it runs the launcher under the same minimal PATH used
by Coach; a missing binary or an auto-updated launcher that needs a new shell
tool aborts the deploy while the existing service remains running. The canary
checks the standardized launcher path (overridable with
`DEPLOY_CURSOR_AGENT_BIN`); it does not load or validate application variables
or provider credentials from `.env.local`.

Cursor ACP is feature-gated. Leave `COACH_CURSOR_TRANSPORT=legacy` through the
first deploy, run the authenticated no-MCP catalog canary described by the
release/PR, then set it to `acp` and restart through the normal deployment
workflow. The flag controls settings validation and execution together, so the
model picker never accepts a model from one transport and executes it through
another. Rollback is the inverse environment change; it requires no DB change.

Run the ACP canary from the app environment before enabling the flag. Resolve
the same server-side per-user BYOK credential that Coach will use; do not test
only the optional shared `CURSOR_API_KEY` fallback. The canary opens an isolated
ACP session with `mcpServers: []`, so it verifies the authenticated runtime
catalog without starting the Whoop MCP server or spending a model turn:

```bash
fleet exec opti 'cd /home/george/Documents/whoop-dashboard/apps/web && ~/.nvm/versions/node/v20.20.2/bin/node --env-file=.env.local --conditions=react-server --import tsx scripts/check-cursor-acp-user.ts 2 /home/george/.local/bin/cursor-agent gpt-5.6-luna'
```

For real ACP turns, Coach creates a private NDJSON MCP audit file inside each
throwaway Cursor workspace. The MCP subprocess receives its path and a random
runtime ID from the parent; every turn rotates the file and server-controlled
epoch. These are internal per-process variables, not operator configuration.
The parent accepts only matching runtime/epoch events, redacts and bounds them
before persistence, and removes the complete workspace when the session is
disposed.

`chat_logs.details.cursor.mcp_audit.status` is `healthy` when exact app-owned
tool events arrived, `idle` when the turn used no MCP tools, and `fallback`
when Coach had to rely on Cursor's generic `MCP: tool` notifications. Any
`fallback` turn that attempted a tool should be investigated; the associated
`error`, `exact_starts`, and `exact_completions` fields distinguish a silent
writer from malformed, partial, or unavailable channel output. Provider
notifications never add a second work-log entry once exact events are present.

#### Cursor ACP automated coverage (#537 / #552)

Every row runs in `cd apps/web && npm test` against the deterministic fake
agent (`src/lib/coach/__fixtures__/fake-cursor-acp.mjs`, selected by
`FAKE_CURSOR_ACP_SCENARIO`). Nothing calls Cursor or needs a real credential.
Process-level rows also assert that the agent's whole process group is dead
(including a grandchild that ignores SIGTERM) and that the workspace is gone.

| Contract | Scenario / test file |
|---|---|
| Spawn failure, startup exit, bounded and redacted stderr prefix+tail | `startup-error`, `startup-split-secret`: `cursor-acp-runtime`, `cursor-acp-lifecycle` |
| Auth rejected / auth required at `session/new` → `auth`, never `cursor_login` | `auth-error`, `auth-required`: `cursor-acp-lifecycle` |
| Agent exits during model config; config error; config/catalog hang | `config-exit`, `config-error`, `config-hang`, `catalog-hang`: `cursor-acp-runtime`, `cursor-acp-lifecycle` |
| Model removed between catalog and apply; model never advertised | `model-removed`, unadvertised id: `cursor-acp-lifecycle` |
| Exit before first event, crash mid-tool, truncated or malformed frame | `exit-before-event`, `crash-mid-tool`, `truncated-response`, `malformed-response`: `cursor-acp-lifecycle` |
| Stray non-JSON line is tolerated | `garbage-line`: `cursor-acp-lifecycle` |
| Credential split across stderr chunks during a prompt | `prompt-split-secret`: `cursor-acp-lifecycle` |
| Cancel honoured; cancel ignored → SIGKILL escalation | `slow`, `cancel-ignored`: `cursor-acp-runtime`, `cursor-acp-lifecycle` |
| Cumulative usage counter reset | `usage-reset`: `cursor-acp-lifecycle` |
| Startup single-flight, per-thread serialization, cross-thread parallelism | `cursor-acp-registry` |
| Credential / prompt / history fingerprint invalidation | `cursor-acp-registry` |
| LRU capacity eviction skips busy sessions; full capacity rejects; failed start frees its slot | `cursor-acp-registry` |
| Idle TTL deferred during an over-TTL turn, then evicts; no timers left behind | `cursor-acp-registry` (fake timers) |
| Shutdown drains pending starts, disposes active sessions, rejects queued/new turns | `cursor-acp-registry` |
| Turn-epoch reset across two turns of one persistent MCP process | `cursor-acp-mcp-state`, `coach-mcp/turn-state` |
| Attachment manifest rotation; no user/path/epoch crossover | `cursor-acp-mcp-state`, `cursor-acp-workspace` |
| Compiled MCP server required for ACP (fails closed without it) | `cursor-mcp-launch` |
| Text, tools, usage, timings, generic `MCP: tool`, exact audit, tool cap | `cursor-acp-turn` |
| Partial abort rows stay consistent; error classes and process diagnostics pass through | `cursor-acp-turn` |
| Canary env allowlist, split-secret redaction, missing target model | `cursor-acp-canary` |

Production-only by design: the 120 s prompt wall clock (it shares the cancel →
SIGKILL path exercised above), the SIGTERM/SIGINT registry shutdown hooks
(disabled under `NODE_ENV=test`), `session/load` (Coach never uses it), and
the real Cursor catalog and credentials (the authenticated canary above).

```bash
scripts/deploy --check
scripts/deploy --contains <sha>   # exit 0 only if the serving build contains <sha>
scripts/deploy
```

Verify real state directly when diagnosing production:

```bash
fleet exec opti 'sudo systemctl status whoop-web --no-pager'
fleet exec opti 'cd /home/george/Documents/whoop-dashboard && git log -1'
fleet exec opti 'cd /home/george/Documents/whoop-dashboard && ~/.nvm/versions/node/v20.20.2/bin/node scripts/check-cursor-agent.mjs ~/.local/bin/cursor-agent'
curl -fsS https://coach-api.georgenijo.com/api/health
```

No production secret or database is copied into GitHub or a release
directory.

### Concurrent deploys

`scripts/deploy` takes an on-box lock (a directory, `/tmp/whoop-deploy.lock`
by default, overridable with `DEPLOY_LOCK_DIR`) on opti for the snapshot,
sync, install, build and restart phases — the resource being protected is
opti's checkout, not the operator's machine, so two operators on two
different laptops correctly contend for the same lock (issue #469).
`scripts/deploy --check` is read-only and never takes it.

A second deploy started while one is already running fails immediately with:

```
FAILED: another deploy is already running on opti
   holder pid:  <sentinel pid>
   started:     <UTC timestamp>
   ...
```

This is not a queue — the second invocation exits, it does not wait. Re-run
it once the first deploy finishes.

If the named holder is confirmed dead (the box crashed mid-deploy, or the
holder was `kill -9`'d) but the message reappears rather than self-healing,
clear the lock by hand:

```bash
fleet exec opti 'kill <pid> 2>/dev/null; rm -rf /tmp/whoop-deploy.lock'
```

One case deliberately does **not** self-heal automatically and does **not**
release on exit: if a detached `npm ci` or `next build` hits its poll
ceiling, or the poller detects an orphaned holder of the build's own
`.next` lock, `scripts/deploy` leaves the on-box lock HELD rather than
released, because the mutating step may genuinely still be writing to the
checkout — releasing would let a second deploy `reset --hard` and `npm ci`
underneath it. The failure message says the lock was left held and repeats
the same manual-clear recipe; only run it once you have actually confirmed
on opti that nothing is still running (`fleet exec opti 'pgrep -af "next
build|npm ci"'`).

### Staged dependency install (opt-in, #524)

By default, when `package-lock.json` changed, `scripts/deploy` runs `npm ci`
in place in `apps/web`. npm deletes `node_modules` before repopulating it, so
for the install's duration (~15s) the running `whoop-web` service lazily
`require()`s from a tree being rebuilt, and a failed install leaves it on a
half-populated tree.

`DEPLOY_STAGED_INSTALL=1 scripts/deploy` runs `scripts/lib/staged-install.sh`
on opti instead:

1. Clear `<repo>/.deploy-state/install-staging` (left by an earlier failed or
   killed run) and copy `package.json`, `package-lock.json` and `.npmrc` into it.
2. Run `npm ci` there. The live `apps/web/node_modules` is untouched. A failed
   install stops the deploy with the service still serving the old tree.
3. Write the lockfile marker into the staged tree, then swap it in: the old
   live tree becomes `.deploy-state/node_modules.prev` (one kept, rotated each
   time). The swap uses `mv --exchange` (atomic) on coreutils >= 9.5. opti has
   9.4, so there it is two renames, with the live path absent for microseconds.
4. Build. If the build fails, the build script puts back both `.next.prev`
   and `node_modules.prev`.
5. Restart and verify, as before.

`.deploy-state/` sits at the repo root, outside `apps/web`, because
`apps/web/tsconfig.json` includes `**/*.ts` and excludes only `node_modules`,
so a `node_modules.prev` inside `apps/web` would be type-checked by
`next build`. It is gitignored. Disk cost is one extra tree (~820 MB) plus a
second one during the install.

The swap happens **before** the build, not in a stop → swap → start step after
it. `next build` resolves `next`, esbuild and the native `better-sqlite3` from
`apps/web/node_modules`, so it needs the new tree in place, and building in a
separate copy would mean relocating a `.next` built elsewhere. After the swap,
the old server process loads the new versions for any module it has not yet
required, until the restart. That mismatch is not new: the in-place install
already leaves the old server on new modules for the whole build, and the build
moves `.next` aside under the running service. Staging removes the
half-written tree and the outage after a failed install. The restart window
does not get longer.

Rollback after a staged deploy: the printed recipe adds
`bash scripts/lib/staged-install.sh restore <apps/web> <.deploy-state>` to the
build-level step. To make staging the default, change `DEPLOY_STAGED_INSTALL`'s
default in `scripts/deploy` after a few opted-in deploys have succeeded.

## Refresh-only keepalive (#273)

`whoop-web-refresh.timer` hits `POST /api/whoop/refresh` every 30 minutes so
Whoop's ~3h idle refresh-token TTL never lapses between a real
sync/webhook/Coach action. The route is a shared-secret bearer gate
(`WHOOP_REFRESH_SECRET`) that fails closed — 404 — when the secret is unset;
see `docs/decisions/DECISIONS.md` (2026-08-17) for why the route is designed
this way. The unit files are tracked in
`systemd/whoop-web-refresh.{service,timer}`; installing and enabling them on
`opti` is a manual, one-time operator step and is **not** part of
`scripts/deploy` — a normal deploy does not touch this timer.

**The same secret value must be provisioned in TWO separate places.** The
Next.js process reads it from its own environment (`WHOOP_REFRESH_SECRET`
in `apps/web/.env.local`); the systemd timer's curl call reads it from a
separate `root:george`-owned, mode-640 header file. Provisioning only one of
the two leaves the timer *running* but doing nothing useful — every tick
either 404s (app side missing) or fails to authenticate (curl side missing)
— and, short of `systemctl --failed` or reading the journal, nothing
surfaces that. Getting the header file's ownership/mode wrong is its own
silent-failure trap: the unit runs as `User=george` (see the unit file's
comment for why it isn't root), so a root-only file it can't read fails
`curl`'s header-file open on every single invocation — same "timer runs
forever, does nothing" failure, just from a different cause. Step 5 below
exists specifically to catch both classes before walking away.

1. Generate a secret. Never commit it, paste it into an issue/PR, or print
   it in a command log:
   ```bash
   openssl rand -base64 32
   ```
2. **App side.** Add it to `apps/web/.env.local` (mode 0600, not tracked —
   see "Configuration locations" above) alongside the other secrets:
   ```
   WHOOP_REFRESH_SECRET=<paste-generated-secret>
   ```
   Restart the app so it picks it up:
   ```bash
   fleet exec opti 'sudo systemctl restart whoop-web'
   ```
3. **curl side.** Write the SAME value into a header file owned
   `root:george`, mode **640** — readable by root and by the `george` group
   member the unit runs as (`User=george`), unreadable by anyone else. NOT
   `root:root` mode 600: this unit deliberately does not run as root (a
   oneshot curl to localhost has no business with root), so a root-only
   file would be unreadable by the process that needs to read it, and every
   invocation would fail closed forever with no signal louder than a failed
   systemd unit. This is deliberately a file curl reads directly with
   `-H @file`, not an `EnvironmentFile` expanded into `ExecStart` — either
   systemd's native `${VAR}` expansion or a `sh -c` wrapper would put the
   secret into the process's argv, which is world-readable via
   `/proc/<pid>/cmdline` and `ps auxww` for the life of the call, 48 times a
   day:
   ```bash
   printf 'Authorization: Bearer %s\n' '<paste-same-secret>' \
     | sudo tee /etc/whoop-web-refresh.header > /dev/null
   sudo chown root:george /etc/whoop-web-refresh.header
   sudo chmod 640 /etc/whoop-web-refresh.header
   ```
4. Install and enable the unit + timer:
   ```bash
   sudo cp systemd/whoop-web-refresh.service systemd/whoop-web-refresh.timer /etc/systemd/system/
   sudo systemctl daemon-reload
   sudo systemctl enable --now whoop-web-refresh.timer
   ```
5. **Verify with a positive confirmation, not just "it's enabled."** This
   install has two independent silent-failure modes (step 2 vs. step 3
   missing or wrong), and `--fail --silent --show-error` means neither one
   throws anything louder than a failed unit — so don't stop at
   `enable --now`; run one cycle by hand and check its actual result:
   ```bash
   sudo systemctl list-timers whoop-web-refresh.timer
   fleet exec opti 'sudo systemctl start whoop-web-refresh.service; systemctl is-failed --quiet whoop-web-refresh.service && echo FAILED || echo OK'
   ```
   `is-failed --quiet` exits 0 (true) precisely when the unit IS in the
   failed state — the inverse of the usual "0 means success" shell
   convention — so this prints `FAILED`/`OK` explicitly rather than relying
   on a bare exit code, which is easy to misread here in either direction.
   A healthy oneshot run goes back to `inactive` (not "failed", even though
   it's also not sitting "active"), so the correct output is `OK`. Then
   confirm the *route* actually did something, not just that curl saw a
   2xx — read back a real `sync_logs` row:
   ```bash
   fleet exec opti "sqlite3 -readonly /home/george/Documents/whoop-dashboard/shared/whoop_data.db \"SELECT started_at, user_id, status FROM sync_logs WHERE source = 'keepalive' ORDER BY id DESC LIMIT 3;\""
   ```
   Expect at least one row with `status = ok` and a `started_at` from the
   last few minutes. If the unit failed instead, read the journal to tell
   the two failure modes apart:
   ```bash
   sudo journalctl -u whoop-web-refresh.service -n 20 --no-pager
   ```
   A logged HTTP 404 means step 2 didn't take — the app doesn't have
   `WHOOP_REFRESH_SECRET`, or `whoop-web` wasn't restarted after setting it.
   A logged HTTP 401, or curl failing to open the header file at all, means
   step 3 didn't take — check `ls -l /etc/whoop-web-refresh.header` reads
   `root:george` / `-rw-r-----` (640), and that the two secret values
   actually match. Any other non-2xx (curl `--fail` reports it) means the
   route ran and at least one tenant's refresh genuinely failed — the
   `sync_logs` query above will show `status = error` rows; check `/logs`
   (Sync History table, `source = keepalive`) for which user and why.
6. Acceptance from #273: pause the timer for 4h
   (`sudo systemctl stop whoop-web-refresh.timer`), confirm a manual sync
   still works via the existing on-demand refresh path, then re-enable it
   (`sudo systemctl start whoop-web-refresh.timer`).

## Auto-deploy (#763)

Every commit on `main` whose **Web CI** run concludes `success` is deployed by
`scripts/auto-deploy`, a pull-based deployer on opti driven by
`whoop-auto-deploy.timer` (a check every ~2 minutes). It only decides *when*;
the deploy itself is `scripts/deploy --ref <sha>`, using the copy of
`scripts/deploy` at that sha, so the snapshot, detached build, on-box lock,
`.nvmrc` and `/api/health` checks all still apply. Nothing on GitHub can
trigger it, and it holds no new credentials: it uses opti's existing `gh`
login (read CI status, open an issue) and `fleet`.

Rules, in order, each tick:

- `~/.local/state/whoop-auto-deploy/paused` exists: do nothing (kill switch).
- Prod already serves main's HEAD: do nothing.
- HEAD's newest Web CI run is not `completed/success` (queued, running,
  failed, cancelled): do nothing. The older green build stays live. Web CI
  cancels a superseded run on `main`, so two quick merges deploy only the
  newer one.
- HEAD already reached prod once and prod now serves something else: a
  rollback or a stop was deliberate, so leave it until a new sha lands.
- HEAD already failed to deploy (`failed-sha`): do nothing until a new sha
  lands or someone deletes that file. No retry loop.
- Another deploy holds `/tmp/whoop-deploy.lock`: skip this tick.

Every attempt is appended to `~/.local/state/whoop-auto-deploy/deploys.jsonl`
with its full log in `runs/`; `scripts/coach deploys` prints them. A failed
deploy also opens a GitHub issue titled `Auto-deploy failed: <sha>`.

```bash
scripts/coach deploys                                   # history, pause/back-off state
fleet exec opti '~/Documents/whoop-dashboard/scripts/auto-deploy --status'
fleet exec opti 'sudo journalctl -u whoop-auto-deploy -n 50 --no-pager'

fleet exec opti 'touch ~/.local/state/whoop-auto-deploy/paused'   # pause
fleet exec opti 'rm ~/.local/state/whoop-auto-deploy/paused'      # resume
fleet exec opti 'rm ~/.local/state/whoop-auto-deploy/failed-sha'  # retry a failed sha
```

`scripts/deploy` and `scripts/deploy --check` are unchanged and still work by
hand; the shared on-box lock keeps a manual and an automatic deploy from
overlapping. To roll back, use the recipe `scripts/deploy` prints; the
deployer will not redeploy the sha you rolled back from.

Install (once; the units live in `systemd/`):

```bash
fleet exec opti 'cd ~/Documents/whoop-dashboard && sudo install -m 644 systemd/whoop-auto-deploy.service systemd/whoop-auto-deploy.timer /etc/systemd/system/ && sudo systemctl daemon-reload && sudo systemctl enable --now whoop-auto-deploy.timer'
```

## Operations

```bash
# Status
fleet exec opti 'sudo systemctl status whoop-web cloudflared --no-pager'

# Logs
fleet exec opti 'sudo journalctl -u whoop-web -n 100 --no-pager'
fleet exec opti 'sudo journalctl -u cloudflared -n 100 --no-pager'

# Restart
fleet exec opti 'sudo systemctl restart whoop-web'
```

Rollback application code by resetting the checkout to the previous full SHA,
rebuilding, and restarting:

```bash
fleet exec opti 'cd /home/george/Documents/whoop-dashboard && git reset --hard <previous-full-sha>'
fleet exec opti 'sudo systemctl restart whoop-web'
```

Database restoration is deliberately manual because it discards writes made
after the selected backup. Stop the web service, move the current DB and WAL
sidecars aside, install a verified backup, then start and smoke-test. Never
restore a database file while `whoop-web` is running.

## CI

`.github/workflows/ci.yml` runs `npm ci`, tests, and the production build for
pull requests and pushes to `main`. CI does not possess Fleet, Cloudflare,
application-secret, or database credentials and does not deploy production;
the opti-side auto-deployer (above) reads its result and deploys green `main`
commits.

## Legacy: the Oracle VM (`whoop-vm`, now Fleet node `oracle`)

Production ran on an Oracle Cloud free-tier VM (`whoop-vm`, nginx + certbot,
public IP) until it was migrated to `opti` on 2026-08-10. All Whoop Dashboard
data, secrets, and traffic now live on `opti`. A final archive of the VM's
Whoop state (database, env, configs) is retained at
`opti:/home/george/archives/whoop-vm-2026-08-10/`.

The VM itself was **not** terminated. It is still running and enrolled in
Fleet as `oracle` (the old `whoop-vm` Fleet entry is stale and offline). It
now hosts unrelated services — the Margin lesson server
(`margin.georgenijo.com`, which resolves directly to the VM's public IP) and a
T3 Code / CPA worker — and has nothing to do with Whoop Dashboard:

- `whoop-web` is installed but disabled, and no Whoop checkout or database is
  on the box.
- Its nginx still has a `coach` site proxying `coach.georgenijo.com` and
  `coach-api.georgenijo.com` to `localhost:8501`, where nothing listens. It is
  dead config: both hostnames are proxied by Cloudflare to the `opti-murmur`
  tunnel and never reach this VM. Don't mistake it for a live path or a
  fallback.

`infra/terraform/` still describes the original VM for historical/audit
reference only — never `terraform apply` or `destroy` it, since the same
instance now runs other services.

The detailed migration procedure that was originally planned for this cutover
(a `releases/`/`current` symlink deploy under `/home/george/services/`,
user-level systemd, a dedicated `whoop-dashboard-opti` tunnel) is not
reproduced here because it does not match how the migration actually landed —
see "Normal deployment" above for the real, current layout. It is not needed
for any future operation.
