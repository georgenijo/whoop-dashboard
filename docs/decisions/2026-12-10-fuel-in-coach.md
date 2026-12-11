# Fuel ships in Coach, not only Coach Lab

**Date:** 2026-12-10

**Decision:** Fuel's iOS UI leaves the Lab gate. The Today row, the Fuel page, the Log food sheet and the first-run questions are in Coach for every account, as they already were in Coach Lab. The only gate was `loadFuel()` in `DashboardView` returning early unless `BuildVariant.isLab`. With it gone, Today loads the Fuel summary for everyone and shows "Fuel · Set your targets" until the first run is done. The fixtures stay compiled into Debug and Lab builds only. Nothing else changes: the server had no Lab gate, estimates still run on each account's own model and key, and nothing is logged without a yes. This supersedes item (4) of `2026-12-10-fuel-food-logging.md`.

**Rationale:** George asked to ship Fuel to everyone the same day it reached Coach Lab on his Duo. The server routes and Coach's food tools were already live for every account, so the UI was the only part held back. Shipping it means anyone whose Coach logs food also has a page to see the food on. Estimates are paid by the account's own inference, so a wider rollout adds no operator cost.

**Status:** active. Not yet exercised: a photo estimate against a live model and the camera on a real phone. Both will first run in this release.

**References:** `apps/ios/Sources/DashboardView.swift`, `apps/ios/Sources/Fuel/`, `docs/design/food-logging/CONTRACT.md`, `docs/decisions/2026-12-10-fuel-food-logging.md`, #797
