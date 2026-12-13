# Let rows scroll under floating controls and keep every Today series visible

**Date:** 2026-12-13

**Decision:** Today puts day navigation below the account button when the system provides a side rail. Other layouts and Fuel retain the header controls. On folded Today and Plans, long content and its chart scroll together. In landscape the right column scrolls under its actions. In portrait both columns on the lower display scroll together, with the chart following the rows and the actions floating on the right. Only controls draw material in Coach’s conversation list.

Today identifies each series even when the curves cross. Sleep and strain lines draw above the fills. The selected day and scrubber share the same visible 30-day span. The header supplies the date and scrubbing shows individual dates.

**Rationale:** George’s Duo screenshots showed clipped actions, a faded recovery link, and a strip across chat history. A scroll margin lets the last row clear the controls without shortening the viewport. A stable chart key keeps the series identifiable where there is no room to label the curves directly.

**Status:** Active. Updates the placement and overflow rules in [Today fits one screen](2026-12-11-today-fits-one-screen.md) and [past days](2026-12-11-today-past-days.md). The short-page fit and calendar behavior remain in place.

**References:** `apps/ios/Sources/Dashboard/TodayScreen.swift`, `apps/ios/Sources/Shared/Landform.swift`, `apps/ios/Sources/Shared/InkCapsule.swift`, `apps/ios/Sources/ThreadListView.swift`
