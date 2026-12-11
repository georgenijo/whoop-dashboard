# Every full-screen flow has a close X on every step

**Date:** 2026-12-11

**Decision:** A full-screen cover (Fuel's targets, device setup, and any later one) shows a close X on every step, and the X leaves the whole flow. It does what the flow's quiet leave link does ("Keep my targets", "Not now", "I’ll do this later") and is disabled while the flow is saving or connecting. The link stays. It is placed like a tab's buttons (`TabActionsPlacement`): on a phone the first step keeps its hidden bar and draws the X in the title's row, centred on the title's first line and ending on the page's trailing text edge, as one 44 pt glass circle; beside iPhone Duo's side rail, on the open Duo display and on iPad it is a system bar item (the system's close button from iOS 26), so the first step keeps its bar there. Pushed steps keep the system Back as well. The code is `.coverClose(...)` in `Sources/Shared/CoverClose.swift`; identifiers are `fuel-onboarding-close` and `device-onboarding-close`.

**Rationale:** The first step of both covers hid the navigation bar and disabled the swipe-down dismissal, so the only way out was an `ink2` text link at the end of a list. The owner, on a folded iPhone Duo where the rail shows only the clock, did not recognise it as an exit and was stuck. A flow someone can't leave is worse than one they can leave by mistake, and nothing is lost by leaving: the Fuel cover saves only on its last step and device setup acts on a choice.

**Status:** active

**References:** `apps/ios/Sources/Shared/CoverClose.swift`, `apps/ios/Sources/Fuel/FuelOnboardingView.swift`, `apps/ios/Sources/Devices/DeviceOnboardingView.swift`, `apps/ios/Sources/Shared/TabActions.swift`, `docs/design/coach-design-system.md`
