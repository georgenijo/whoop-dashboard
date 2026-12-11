# Today and Fuel step through past days with one capsule in the title row

**Date:** 2026-12-11

**Decision:** Today and Fuel can show any past day. One glass capsule of three 44 pt buttons (previous day, calendar, next day) sits in the title's row, drawn by the page itself in every pose, centred on the title's first line and ending on the trailing text edge (just before the Settings capsule on a phone). The title names the day ("Today", "Yesterday", a weekday for 2 to 6 days back, then the date), with the full date or the weekday under it. A past day shows its own morning: that morning's recovery against the 30 days ending then, that day's sleep, HRV, resting HR, strain, steps and workouts, and its calories from Fuel. Under "Review with Coach" the quiet link is "Back to today", and Review asks about that day. Choosing the calendar button opens a sheet of months (Monday first) coloured by each morning's recovery; a day with no score is still tappable. Today also takes a sideways drag on the page; Fuel does not, because a pushed page already answers a swipe from the leading edge with Back. Past days come from `GET /api/ios/day?date=` and the calendar from `GET /api/ios/calendar`; the app keeps each day it has loaded in memory, loads the day before the one on screen ahead of time, and keeps Today as Today across midnight and a past day on its date.

**Rationale:** George chose this from the mockups ("option B") over a week strip and a date row, because a day is reachable in one tap from either screen and the control takes no room from the page: the page stays one screen when folded. One page for every day (rather than a pushed page per day) keeps the month's ground mounted, so the dot glides along its ridge and its fill eases to the day's colour instead of the ground being redrawn. Fuel stays out of the swipe so that neither gesture hides the other.

**Scope:** Today and Fuel on iPhone and iPhone Duo. Metric history pages and the web app are unchanged. A title too long for its row scales to 0.75 and then falls back to the short date ("Nov 24"); it never wraps or meets the buttons.

**Ground.** The month's ground stays mounted. A day inside the 30 days ending today keeps today's ground, range included in Coach Lab, and only the dot moves to that day; an older day draws its own 30 days ending then, as the one recovery landform (the range's sleep and strain are not loaded for it). The fill takes the day's recovery colour. A finger on the ground scrubs as before, and a day drag never starts there.

**Status:** active

**References:** `apps/ios/Sources/Dashboard/PastDays.swift`, `apps/ios/Sources/Dashboard/TodayDays.swift`, `apps/ios/Sources/Dashboard/DayPickerSheet.swift`, `apps/ios/Sources/Shared/DayCapsule.swift`, `apps/ios/Tests/PastDaysTests.swift`, `apps/ios/UITests/PastDaysUITests.swift`, `docs/design/coach-design-system.md`, `docs/decisions/2026-12-10-phone-tab-buttons-in-title-row.md`
