# whoop-dashboard

Whoop and Apple Health data in SQLite, served by a Next.js app and API (`apps/web`) to web and iOS (`apps/ios`) clients, plus an LLM Coach that reads the data through tools.

Checks (CI runs the same): `cd apps/web && npm run lint && npx tsc --noEmit && npm test && npm run build`. Python helpers: `pytest tests/`.

Most repo rules are tests, not prose. A failing one says what to do: `src/repo-invariants.test.ts`, `src/lib/db/scoped.test.ts`, `src/lib/db/schema-convergence.test.ts`, `src/lib/db/connection.test.ts`, `src/coach-mcp/tool-policy.test.ts`.

## Judgment calls the checks can't make

- Next.js is 16.2.4 and differs from what you know. Read the relevant guide in `apps/web/node_modules/next/dist/docs/` before using a Next API.
- Production has several users. Scope every read and write of user data by `user_id`, including new tables.
- Inference runs on the requesting account's own credentials: its Anthropic or Cursor key, or its own ChatGPT connection. The shared server keys serve only accounts `COACH_SHARED_KEYS` allows (default: the `ADMIN_APPLE_SUB` operator, `src/lib/coach/shared-keys.ts`). Never fall back to another account's key or grant.
- The production database is never recreated. Schema changes must be additive and safe to replay on existing rows.
- `streamlit/` is a legacy Python helper library used only by `scripts/` and `tests/`. Don't extend it, and don't add a Python sync path.
- Whoop records count only when `score_state` is `SCORED`. Naps are excluded when querying (`nap = 0`), not when syncing.
- A new top-level dependency is a design decision; justify it in the PR.
- The full Content-Security-Policy is report-only on purpose. Read `src/lib/security-headers.ts` before changing it.
- iOS work (anything under `apps/ios`) is done only when a TestFlight build containing your merged commit has finished processing, not at merge. The build is often a newer one than your commit's own run: Beta cancels superseded runs. After merging, run `scripts/ios-beta.py <merged-sha>` on the Mac mini, where the App Store Connect key lives (`ssh george-mac-mini@100.111.210.10`, `uv run --env-file ~/.appstoreconnect/asc.env scripts/ios-beta.py <sha>` from a checkout of main). It follows the Beta run that contains your commit, counts a cancelled run whose build already shipped, starts Beta only when Xcode Cloud hasn't, and prints the build number. Report that number; if it fails, fix it before calling the work done. A run reported `CANCELED` is not a failure by itself.
- Merging to `main` deploys to production: once Web CI is green, the opti auto-deployer runs `scripts/deploy` for it within minutes (`docs/operations/environment-and-deploy.md`, "Auto-deploy"). Treat merge as release. A merge is verified live when the serving build *contains* your merge commit: `scripts/deploy --contains <sha>` exits 0. Web CI cancels superseded runs, so your sha may never be deployed by name.
- Read `docs/decisions/` (the one-file-per-decision records and the closed `DECISIONS.md` log) before reversing a settled tradeoff. Record a new decision as its own file, `docs/decisions/YYYY-MM-DD-<slug>.md` (`docs/decisions/README.md`); never add to `DECISIONS.md`, which every parallel PR would then conflict on.
- Before starting, check open PRs for the files or screen you'll touch (`gh pr list --state open --json number,title,files`). If one overlaps, wait, coordinate in that PR, or stack on its branch rather than editing the same code in parallel.
- Merge only PRs whose base is `main`; retarget a PR whose base branch already merged. Rebase onto the current `main` right before merging.
