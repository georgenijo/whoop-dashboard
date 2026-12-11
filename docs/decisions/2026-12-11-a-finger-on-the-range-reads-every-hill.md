# A finger on the range reads every hill

**Date:** 2026-12-11

**Decision:** In Coach Lab, a finger on Today's range reads recovery, sleep and strain for the day under it in one line just above the hills, and each reading is tied to its hill by a hue.

- **The line.** On the leading text edge, each hill's reading is led by a small dot and followed by its name: "● 74% Recovery ● 7.7 h Sleep ● 12.4 Strain". The day stands on a line of its own over it ("Tue, Nov 24"). Where one line holds all of it the day ends the line instead. Where the page's text leaves no height for two lines, the line gives up the front name, then its gaps, to keep the day on it (`RangeScrubLayout.line`). How it is set is decided from the widest it can be over the 30 days, so it is the same on every day. A hill with no reading that day (today's strain, still being earned) is left out.
- **The hues.** Recovery's is its state color. Sleep and strain have one each (`rangeSleep`, a violet; `rangeStrain`, a blue), chosen well away from the three state colors. While a finger is down a hill's hue is on three things: the dot beside its reading, the dot that rides its ridge on the hairline, and 1.5 pt along its ridge. At rest the hills behind are neutral, as before. The hues are marks, never text: the figures stay ink and the names `ink2`.
- **The names step aside.** The names on the hills ("Sleep", "Strain") fade while a finger is down, as a ground's labels do on one landform. The line names every hill, and a name left on the ground next to a figure reads as that figure's caption.
- Every hill with a reading that day carries its dot on the hairline (8 pt in a 12 pt canvas ring behind, 14 in 18 in front), and the hairline starts at the highest dot. A hill in front that stands over a ridge there hides its dot as it hides the ridge, and where two ridges meet the dot in front covers the one behind; the reading is in the line all the same.
- A reading written above a range is the row figure's face at 20 pt instead of 28, so that three of them and their names stand in one line.
- In portrait the line keeps to the leading column (`readoutTrailing`): the trailing column's capsule and link run down to the ground.

One landform (Coach, and Lab with no sleep or strain to draw) scrubs as before.

**Rationale:** George tried the range on his phone (2026-12-11). With a finger down he saw only recovery, and asked for versions that show all three together, small and neat. Three were built in Lab to be tried in the hand: a line above the hills, readings beside the dots, and readings after the hills' names. He picked the line the same day, and the other two were removed. He then could not tell which reading was sleep, which strain and which recovery: the dots on the hairline said nothing about whose they were, and a hill's name on the ground under a figure read as that figure's. He asked for the names to hide while scrubbing and for the readings to be colour coded. The design system keeps colour for state. Here a hue does a job nothing else on the page can, tying three numbers to three hills at a glance, and only for as long as a finger is down, so the resting page keeps its one colour.

**Status:** active, a trial in Coach Lab. Revises the scrub in "Today's range is on the iPhone in Coach Lab first" (2026-12-10), where a finger read the series in front alone.

**References:** `apps/ios/Sources/Shared/Landform.swift`, `apps/ios/Sources/Shared/LandformScrub.swift`, `apps/ios/Sources/Shared/Theme.swift`, `apps/ios/Sources/Dashboard/TodayLandform.swift`, `apps/ios/Sources/Dashboard/TodayScreen.swift`, `apps/ios/Tests/TodayRangeTests.swift`, `apps/ios/Tests/TodayRenderTests.swift`, `apps/ios/Tests/ThemeTests.swift`, `docs/design/coach-design-system.md`
