# The model sheet's reasoning is a stepped track again, with the level named once

**Date:** 2026-12-11

**Decision:** In the iOS model sheet, a model's reasoning levels are the stepped track (`ReasoningTrack`) from 2026-12-09 again, not the segmented control or pop-up button from 2026-12-10. The chosen level is named once, at the end of the "Reasoning" label's row, and nothing is written under the track's ends. One caption still says what the level means and which model it applies to. A Cursor model on its own default shows no thumb and reads "Model default". An on/off Cursor setting stays a switch. The rest of 2026-12-10 is unchanged: the provider segmented control and its large-text pop-up, the sheet's fixed height, the two pages on iPhone Duo, the sheet host, and thread rename.

**Rationale:** George preferred the slider: it was "nice and minimal". The 2026-12-10 audit's complaint was about the header, not the track: the level, its description and the end labels read as three competing values ("High  Thorough" over "Low … High"). Naming the level once at the row end, with the description in the caption, removes that. Six levels fit on one track, so Anthropic needs no pop-up.

**Status:** active; supersedes the reasoning part of "Coach model sheet uses segmented controls and is two pages on iPhone Duo" (2026-12-10, `DECISIONS.md`).

**References:** `apps/ios/Sources/ReasoningTrack.swift`, `apps/ios/Sources/CoachModelPicker.swift`, `apps/ios/Tests/ReasoningTrackTests.swift`, `apps/ios/UITests/DeviceChecksUITests.swift` (`testModelSheet`), `docs/design/coach-design-system.md`
