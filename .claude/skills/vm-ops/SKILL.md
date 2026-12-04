---
name: vm-ops
description: Operate Whoop production on the Optiplex Fleet node opti (legacy skill name) — deploys, systemd, logs, SQLite, backups, Cloudflare Tunnel, and firewall.
---

# Whoop production ops

There is no VM any more; production is Fleet node `opti`. The runbook is
`docs/operations/environment-and-deploy.md`; read it before provisioning,
redeploying, restoring, or touching the retired Oracle archive. Deploy only
with `scripts/deploy` (`--check` is read-only); its header explains each
guarantee. Inspect Coach state with `scripts/coach`.

## Boundaries that are easy to get wrong

- Reach the box with `fleet exec opti '<command>'`. Never target an IP.
- `whoop-web` is a **system** unit: `sudo systemctl ...`, `sudo journalctl -u whoop-web`.
- The DB is WAL with a live writer. Never `cp` it; snapshot with SQLite's
  backup API or `VACUUM INTO`, and open it read-only for inspection.
- Restoring a snapshot: stop `whoop-web`, delete the `-wal`/`-shm` sidecars
  first (a leftover WAL replays onto the restored file), then copy, then start.
- The build rollback (`.next.prev`) is single-step; the next deploy overwrites it.
- Never print or copy `.env`, the JWT drop-in
  (`/etc/systemd/system/whoop-web.service.d/override.conf`), cloudflared
  credentials, or provider tokens, and never propose committing them.
- The Cloudflare tunnel `opti-murmur` is shared with other services on the box;
  restart `cloudflared` only when its config changed.
- `infra/terraform/` describes the retired Oracle VM. Never apply it.
