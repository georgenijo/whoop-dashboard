# Decisions

One file per architectural, scope or process decision: `YYYY-MM-DD-<slug>.md`, where the slug is a few words of the decision (`2026-12-10-one-file-per-decision.md`). Each PR adds its own file, so two PRs that both record a decision never touch the same lines.

`DECISIONS.md` is the closed running log of everything decided up to 2026-12-10, newest first. Read it, but don't add to it. The longer files from before that date (`2026-05-08-api-stack.md`, `2026-11-28-second-provider-runtime.md`) are ADRs that log entries point to.

There is no index to update: `ls docs/decisions` lists the records in date order, and `git grep -l <topic> docs/decisions` finds one.

## Format

```markdown
# <one-line decision in active voice>

**Date:** YYYY-MM-DD

**Decision:** <what was decided, in a few sentences>

**Rationale:** <why this over the alternatives; cite the constraint or evidence>

**Status:** active | deferred | superseded by <file>

**References:** <#issue, #PR, file paths>
```

Keep a record to one screen; put longer rationale in the same file under further headings. To supersede a decision, write a new file and change the old one's **Status** line (or the old entry's, in `DECISIONS.md`) to point at it. Don't otherwise rewrite past records.
