# The iOS plan page reads as a week: weekdays instead of session numbers, and one scroll in one column

**Date:** 2026-12-11

**Decision:** On iPhone and iPhone Duo, a plan's page and its days' pages change in three ways.
1. **The week.** Each day is one line: its weekday in a narrow margin ("Tue", or "Today" on the plan being followed), the day's name without the weekday ("Easy + Strength"), and its effort as a quiet word at the end ("Hard", "Moderate", "Easy" for `reduced`) when the name doesn't already say it. Rest days are regular `ink2`. The session numbers (1–5) in a 28 pt margin column, and the intensity note under every row, are gone. A plan whose days are not named for weekdays has no margin.
2. **Exercises.** Each one is its name with the amount at the end of the line ("Easy run … 3 mi"), or on its own line when the amount is long ("3 × 10 min OR 5 × 1 mi"), then what follows a colon in the name ("Runner strength: split squats, …") and the note, quiet. "1 × 3 mi" reads "3 mi", and ranges take an en dash. The `MarginRow` figure column is not used here: a wide figure ("2 × 10–12") squeezed the name and notes into a narrow column, where a one-line note took four.
3. **One column scrolls as one page.** Folded, on a phone, and at accessibility sizes, the plan's page and a day's page are one scroll over the whole height, and the capsule and its link follow the last day or exercise. A day's page names the day in its title ("Quality") with "Wednesday, hard effort" under it, instead of "Session 2 of 5. Hard intensity."

The plan's why is one paragraph in the note's voice (15 pt `ink2`), without the bold "Why this plan." lead. On the open Duo the two-page layout, the ground and the pinned capsule stay as they were; only the rows change, and the right page opens on today's day when it has exercises.

**Rationale:** George on the folded page, with screenshots of his half-marathon plan: too much text to read, large numbers that mean nothing, and a band at the foot that eats the screen. The pinned capsule's slot, its link and the resting window over it took about 160 pt of a 667 pt display, so the week stopped at Friday with Saturday and Sunday off the page, while a two-exercise day left the middle of its page empty above a capsule held at the foot. A session number says nothing a weekday doesn't say better, because the plan is followed by day of the week. The new week fits a folded display with the head above it and the capsule under it.

**Status:** active. Supersedes, for the plan page and a day's page only, "on a phone and folded, the capsule keeps its pinned slot even under a short list" (Short pages, `docs/design/coach-design-system.md`).

**References:** `apps/ios/Sources/Plans/PlanDetailView.swift` (`PlanDayRow`, `PlanExerciseItem`, `PlanSessionScreen`), `apps/ios/Sources/Plans/PlansPresentation.swift` (`dayTitle`, `dayEffort`, `daySubtitle`, `todayIndex`, `exerciseParts`, `amount`), `docs/decisions/2026-12-10-plan-page-shows-whole-plan.md`
