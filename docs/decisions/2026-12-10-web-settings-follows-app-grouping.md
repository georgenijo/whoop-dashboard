# Web Settings follows the app's groups, on surfaces

**Date:** 2026-12-10

**Decision:** The web's Settings page uses the app's groups, in the app's order: Devices, Data, Preferences, Coach, Provider keys, Account. They sit on inset surfaces on `ground` (radius 16), with a label above each group and hairlines between rows, as in the 2026-12-09 iOS decision. This replaces the web's "plain rows, no surfaces" Settings.
- **Devices** has one row per device, stating where it stands ("Main", "Connected", "Reconnect needed") or offering its verb ("Connect", "Add key"). It absorbs the old Connections section, so Whoop is listed once, with Disconnect and the latest-update line. "Main device" shows only when there is a choice to make.
- **Data** is "Sync now", which syncs in place and says what came of it.
- **Preferences** holds the distance unit, chosen with the app's segmented control (`ChoiceControl`, now shared from `components/coach-ds`).
- **Coach** holds Instructions, whose row quotes the saved text, and Model.
- **Provider keys** gives each provider's two-word state and whose key it uses.
- **Account** names how the person signed in and their masked email ("a•••@icloud.com", or "Your email is hidden from Coach" for Hide My Email), then Sign out in the danger colour.

Where the app opens a page, the web opens the row in place under it (Instructions, each provider's key). A link to a row (`/settings#coach-byok`, `#coach-cursor-byok`, `#coach-chatgpt`, `#coach-instructions`) opens it.

The "Line of best fit" toggle is gone: nothing read its `trendline` setting. About has no web row: the app's Version has no web counterpart, and the running build's sha is deliberately shown only to on-box callers of `/api/health`.

**Rationale:** George asked for the web to be brought up to the app. The web follows the same design system as the app (2026-12-07), and the app moved Settings onto surfaces because an undivided column was hard to find your way around. On the web, Whoop appeared twice (Connections at the top, Devices at the bottom), Devices came last, nothing said which account was signed in, and a rejected key or an exhausted plan was visible only after a send failed. Opening rows in place keeps every editor on one page, where a wide window has room, without inventing web-only pages.

**Status:** active

**References:** `apps/web/src/app/(dashboard)/settings/` (`page.tsx`, `layout.tsx`, `DevicesCard.tsx`, `controls.tsx`, `settings.module.css`), `apps/web/src/lib/settings-format.ts`, `apps/web/src/components/coach-ds/ChoiceControl.tsx`, `apps/ios/Sources/SettingsView.swift`, `docs/design/coach-design-system.md` ("Settings"), the 2026-12-09 Settings entry in `DECISIONS.md`
