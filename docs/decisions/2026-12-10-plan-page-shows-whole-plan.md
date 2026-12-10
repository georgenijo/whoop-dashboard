# A saved plan carries its goal, dated phases and rules, and the web plan page shows all of it at once

**Date:** 2026-12-10

**Decision:** `PlanStructure` gains four optional fields: `goal`, `end_date`, `phases` (name, `start_date`, and each phase's version of the days it changes) and `guidelines` (title and detail: weekly volume, cutbacks, strength, taper, check-ins). `save_workout_plan` takes and validates them, and the Coach prompt says that everything it tells the user about a plan belongs in the saved plan. The web plan page (`/plans?plan=N`) no longer shows one selected day at a time. It shows the goal and where today falls ("Base, week 2 of 4"), every day with its exercises (today marked on the active plan), the current phase's version of each day under that day, then "How it builds" (every phase with its dates) and "Along the way" (the guidelines). The page scrolls as one document, and the weekly-distance ground ends it instead of standing fixed under a scrolling window.

**Rationale:** In thread 216, Coach told George a half-marathon plan with a phase table, weekly mileage, a taper and check-ins. The saved plan could only hold a weekly list of days. Coach packed the phases into Wednesday's exercise names and dropped the rest, and the page showed only one day's exercises (Monday's rest by default). The fixed ground also cut the last day and the capsule off mid-line. The point of the page is to look at it and know what to do, which needs the whole plan, today's place in it, and nothing clipped. The fields are optional and additive, so old plans and the iOS decoder are unaffected. The strict tool budget goes from 6 to 10 optional parameters, against a limit of 24.

**Status:** active. Supersedes "In a plan, sessions are on the left page and exercises on the right" in `docs/design/coach-design-system.md`, for the web only. The iOS plan page does not show the new fields yet.

**References:** `apps/web/src/lib/db/plans.ts`, `apps/web/src/lib/coach/tool-schemas.ts`, `apps/web/src/lib/coach/tools.ts`, `apps/web/src/lib/coach/prompts.ts`, `apps/web/src/lib/plans/guidance.ts`, `apps/web/src/components/plans/PlanDetailScreen.tsx`, `docs/plans-contract.md`
