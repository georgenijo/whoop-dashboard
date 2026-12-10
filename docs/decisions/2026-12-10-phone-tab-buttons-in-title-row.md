# On a phone, a tab's buttons sit in its title's row, and What's new puts its title in Done's row

**Date:** 2026-12-10

**Decision:** (1) On a phone (compact width, no side rail, not iPad) Today, Activity and Plans hide the navigation bar. Their buttons (Settings, and Activity's Year) are drawn in the page title's row instead: one glass capsule of 44 pt buttons, centred on the title's first line, ending on the page's trailing text edge (`tabActions`, `TabActionsPlacement`, `PaneReader`). Beside iPhone Duo's side rail, on the open inner display and on iPad they stay system bar items, as before. Pages pushed from a tab keep their system bar, Back and large title. (2) Folded Plans is one scroll like Today: the head, saved plans and the capsule scroll together under the status bar. The ground sinks as the page scrolls, as Today's does; nothing pins. (3) What's new puts its title in Done's row in one column (compact width, below accessibility text sizes) on both devices; Done stays a system bar item, so the `SheetSurface` rule that a sheet never draws its own Done still holds. The launch sheet is as tall as its list.

**Rationale:** The audit of the 18 Pro (artifact `header-and-scroll-audit-iphone-18-pro-vs-4c95d7`) found that a phone's tab bar row held only the Settings button: 54 pt of empty bar under the status bar, the button on the system's 16 pt margin while the page's text edge is 24, and the title a row lower than on iPhone Duo. Folded Plans pinned its head and capsule around a 147 pt window of rows, so it scrolled differently from Today and from Plans on the Duo; at large text the capsule could not be reached. What's new drew its title a row under an otherwise empty Done bar. The decision log's rule that "a text label opens a horizontal bar and pushes the page's title down" is unchanged: tab buttons are symbols.

**Status:** active

**References:** `apps/ios/Sources/Shared/TabActions.swift`, `apps/ios/Sources/Shared/PaneGeometry.swift` (`PaneReader`, `titleRowActionsTop`), `apps/ios/Sources/Plans/PlansScreen.swift` (`foldedPage`), `apps/ios/Sources/Plans/PlansLayout.swift` (`foldedMinContentHeight`), `apps/ios/Sources/WhatsNew/WhatsNewSheet.swift`
