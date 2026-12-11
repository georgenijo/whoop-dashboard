# Today fits one screen when folded, and the ground gives up height before the page scrolls

**Date:** 2026-12-11

**Decision:** On every compact width (iPhone Duo's cover display, ordinary iPhones), Today is one screen with no scrolling: title, recovery figure, a one-paragraph caption, a three-across grid of figures (Sleep, HRV, Resting HR; Strain, Steps, Calories), today's workouts on one wrapping line, and the capsule with its link. The grid is figures on the canvas (a figure, a label and a short note per cell), not tiles. The month's ground stays fixed behind and gives up height, down to 40 pt of relief over its foot, before the column scrolls; only a column that still overflows scrolls, in a window above the ground, with a faded bottom edge. The caption drops the drivers sentence and uses the short comparison ("9 below your average."), because the figures and the ground's "Average 58" say both.

**Rationale:** George could not see Strain, Steps, Calories or the Coach button without scrolling on a phone or the folded Duo, and chose this layout from four mockups. The design system bans cards and bento grids; a grid of bare figures with no surface, border, rule or icon keeps that ban. Giving up ground height first keeps the page still in the common case (no workouts, or one or two) and scrolls only when a day has more than that.

**Scope:** Folded poses only. The open-Duo poses (landscape, portrait) and iPad are unchanged. At accessibility text sizes the folded page keeps its one-column scroll of `MarginRow`s with no ground.

**Status:** active

**References:** `apps/ios/Sources/Dashboard/TodayScreen.swift` (`foldedGround`), `apps/ios/Sources/Dashboard/TodayCopy.swift` (cells), `apps/ios/Tests/TodayOneScreenTests.swift`, `docs/design/coach-design-system.md`
