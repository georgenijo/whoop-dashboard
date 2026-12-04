# whoop-dashboard

Whoop and Apple Health data in SQLite, served by a Next.js app and API (`apps/web`) to web and iOS (`apps/ios`) clients, plus an LLM Coach that reads the data through tools.

Checks (CI runs the same): `cd apps/web && npm run lint && npx tsc --noEmit && npm test && npm run build`. Python helpers: `pytest tests/`.

Most repo rules are tests, not prose. A failing one says what to do: `src/repo-invariants.test.ts`, `src/lib/db/scoped.test.ts`, `src/lib/db/schema-convergence.test.ts`, `src/lib/db/connection.test.ts`, `src/coach-mcp/tool-policy.test.ts`.

## Judgment calls the checks can't make

- Next.js is 16.2.4 and differs from what you know. Read the relevant guide in `apps/web/node_modules/next/dist/docs/` before using a Next API.
- Production has several users. Scope every read and write of user data by `user_id`, including new tables.
- The production database is never recreated. Schema changes must be additive and safe to replay on existing rows.
- `streamlit/` is a legacy Python helper library used only by `scripts/` and `tests/`. Don't extend it, and don't add a Python sync path.
- Whoop records count only when `score_state` is `SCORED`. Naps are excluded when querying (`nap = 0`), not when syncing.
- A new top-level dependency is a design decision; justify it in the PR.
- The full Content-Security-Policy is report-only on purpose. Read `src/lib/security-headers.ts` before changing it.
- Read `docs/decisions/DECISIONS.md` before reversing a settled tradeoff, and log new ones there.
