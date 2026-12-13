# The iPhone's Today draws its range in Coach, not only Coach Lab

**Date:** 2026-12-12

**Decision:** Coach's Today draws its 30 days as a range (recovery in front in its state color, sleep and strain behind it), the same range Coach Lab has drawn since 2026-12-10. The `TodayLandform.rangeIsOn()` switch is removed: every build sends the `/api/ios/sleep` and `/api/ios/strain` requests after the dashboard loads and holds the ground back for them, two seconds at most. Everything else is unchanged from the Lab record: a past day older than the window draws the one recovery landform, a failed request draws the other series, and with neither Today draws the one recovery landform.

**Rationale:** George asked (2026-12-12) for the range in Coach after seeing Coach's Today still drawing one hill. The Lab record kept the range inside the one landform's band so it could be switched on for Coach without laying any pose out again; this is that switch. The server sends nothing new.

**Status:** active. Supersedes `2026-12-10-today-range-in-coach-lab.md`.

**References:** `apps/ios/Sources/DashboardView.swift`, `apps/ios/Sources/Dashboard/TodayLandform.swift`, `apps/ios/Tests/TodayRangeTests.swift`, `apps/ios/CI.md`, `docs/design/coach-design-system.md`
