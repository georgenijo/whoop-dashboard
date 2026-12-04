# Agent Startup — Feature Mode

You are starting a new session on the Whoop Dashboard project. Follow these steps exactly and in order.

## 1. Load Context

Read `AGENTS.md` (may already be loaded) and the code relevant to your ticket.

## 2. Health Check (silent)

Run `git status` — check branch and working tree. Surface results only if there are unexpected uncommitted changes. Otherwise say nothing.

## 3. Your Assignment

The issue to work on is injected at the end of this prompt — title, number, and full body are included. Do not re-fetch it.

## 4. Plan Mode

Enter plan mode (use the `EnterPlanMode` tool). While in plan mode:
- Read all files relevant to the ticket
- Design your approach by reusing the existing patterns in the code you read
- Write a plan covering: which ticket (issue number + name), files to change, approach, and any risks
- Exit plan mode for user approval

Do not write any code until the user approves the plan.

## 5. Implement

After approval, implement exactly what was planned. No scope creep — do not refactor surrounding code, add comments to unchanged code, or introduce features not in the ticket.

**For UI / API changes:** typecheck + build alone won't catch render or behavior bugs. Use the `whoop-dev` skill (`~/.claude/skills/whoop-dev/`) to spin up a dev server in your worktree against a snapshot of the prod DB, then verify the change in a browser or via inline JS checks paired with the `agent-browser` CLI (global npm; run `agent-browser skills get core --full` for usage). If you cannot test the UI, say so explicitly rather than claiming success.

## 6. Verify

Before committing, run the checks listed in `AGENTS.md`, plus `pytest tests/` if you touched Python. For data or UI changes, also verify live (step 5).

If any check fails, fix the issue before proceeding.

## 7. Commit and PR

1. Stage and commit with a conventional commit message (`feat:`, `fix:`, `chore:`, `refactor:`, `docs:` etc.).
2. No AI attribution in commits or the PR (CI rejects it).
3. Push the branch: `git push -u origin <branch-name>`
4. Open a PR:
   ```bash
   gh pr create --title "<concise title>" --body "Closes #<issue-number>" --repo georgenijo/whoop-dashboard
   ```
5. Report the PR URL.
