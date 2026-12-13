# Today's ground on the web is a range: recovery in front, sleep and strain behind it

**Date:** 2026-12-10

**Decision:** The web Today page draws its 30 days as a range of landforms, not one. Recovery stands in front in its state color, with sleep and strain behind it in two quieter neutrals, each on its own scale. While a mouse is on a row, or the keyboard is in it, that row's series (sleep, HRV, resting heart rate, strain or steps) stands in front in a neutral with its own average, and recovery stands directly behind it, still in its state color. A touch changes nothing: on a phone the rows stay links and the range stands still. On two pages in a window at least 810 px tall the ground runs under both pages; in a shorter window it stays under the left page, so the rows keep their room.

The series are read through the main-device seam (`forDaily`), the same readers as the rows, so the range is the same for a Whoop, Apple Health or Garmin main device. A series with no readings in the window is left out and the next row's takes its place. When recovery cannot be drawn, the first series that can leads and its row is marked with a small ink dot.

`Landform` gains `ridges` (up to two series behind the front, nearest first) and the fills `near` and `far`. Without `ridges` it draws exactly as before, so no other screen changes.

**Rationale:** George chose this direction from the Today mock-ups of 2026-12-10 over the single hill, and asked for strain, sleep and recovery to show on every main device. One hill said only how recovery moved; the three together show what moved with it, at no cost in rows. The ridges behind carry a name and no number because their scales are separate: a number there would invite reading one hill against another's line. The state color stays recovery's alone, which is the design system's rule, so a neutral series in front can never be mistaken for a recovery state. Hover is the only way to change the front because every row is already a link; adding a tap target would have taken the row's one action.

**Status:** active. On the iPhone the range was drawn in Coach Lab only (`2026-12-10-today-range-in-coach-lab.md`) and is drawn in Coach too since `2026-12-12-today-range-in-coach.md`. A Garmin main device has a strain series since `2026-12-10-garmin-scores-are-calculated-by-coach.md`.

**References:** `apps/web/src/components/coach-ds/Landform.tsx`, `apps/web/src/lib/coach-ds/landform-shape.ts` (`rangeBands`, `ridgeNamePlacement`), `apps/web/src/lib/coach-ds/today-copy.ts` (`groundSeries`, `arrangeGround`), `apps/web/src/lib/today-page.ts`, `apps/web/src/components/today/TodayRange.tsx`, `apps/web/src/components/today/TodayGround.tsx`, `docs/design/coach-design-system.md`
