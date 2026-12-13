# Today's range is on the iPhone in Coach Lab first

**Date:** 2026-12-10

**Decision:** The iPhone's Today draws its 30 days as a range (recovery in front in its state color, sleep and strain behind it in the two neutrals) in Coach Lab only. Coach keeps the one recovery landform until the range has been tried in Lab. `TodayLandform.rangeIsOn()` is the switch, and it follows `BuildVariant.isLab`.

The server sends nothing new. Sleep (hours in bed) and strain are the same `/api/ios/sleep` and `/api/ios/strain` requests the Sleep and Strain pages make, sent after the dashboard loads. Lab holds the ground back until they answer, two seconds at most, so the ground draws in once instead of as one ridge that then re-forms. If one fails Today draws the other; with neither it draws the one recovery landform.

How it differs from the web's range (`2026-12-10-today-ground-is-a-range.md`):

- Nothing brings another series forward. The rows are links, as on a phone browser, and a finger on the ground reads the series in front.
- The range stands inside the one landform's own band (`LandformShape.Layout.ridge(depth:)`), so no pose of the page is laid out again and the ground is no taller than before.
- Only sleep and strain stand behind recovery. HRV, resting heart rate and steps are not drawn.
- When recovery cannot be drawn (a watch in its first days) sleep leads in a neutral with its own average ("Average 7.4 h"), and its row carries a small dot, as on the web (the folded page that fits one screen has figures in a grid and no row to carry it).
- In Dark Mode every neutral ridge carries the landform's 1 pt rim, since the neutrals are nearly the canvas there.

Lab's demo answers the two requests with a made-up month, and its Garmin shows a recovery score with "Calculated by Coach from Garmin.", so the range can be seen for each kind of main device with no account.

**Rationale:** George asked (2026-12-10) for the range and the same scores on every device to go onto Coach Lab before they reach Coach. Coach Lab is the iPhone app on the production API, so what can be tried there is the app's side: the range itself, and the wording for a Garmin. The scores a Garmin gets are calculated on the server (`2026-12-10-garmin-scores-are-calculated-by-coach.md`) and reach Lab and Coach together when that is deployed. Reading the two existing routes keeps the Lab build independent of any server change. Holding the ground inside its old band keeps every measured layout (the folded first screen, the capsule over portrait's ridge) as it was, which is what makes this safe to switch on for Coach later with one line.

**Status:** superseded by `2026-12-12-today-range-in-coach.md` (the range is on in Coach too). Extends "Today's ground on the web is a range" (2026-12-10) to the iPhone, in Coach Lab only. What a finger on the range reads is revised by "A finger on the range reads every hill" (2026-12-11), and the average line is taken off the range by "The iPhone's range has no average line" (2026-12-11).

**References:** `apps/ios/Sources/Dashboard/TodayLandform.swift`, `apps/ios/Sources/Dashboard/TodayScreen.swift`, `apps/ios/Sources/DashboardView.swift`, `apps/ios/Sources/Shared/Landform.swift`, `apps/ios/Sources/Shared/LandformShape.swift`, `apps/ios/Sources/Shared/Theme.swift`, `apps/ios/Sources/Shared/MarginRow.swift`, `apps/ios/Sources/Demo/DemoMode.swift`, `apps/ios/CI.md`, `docs/design/coach-design-system.md`
