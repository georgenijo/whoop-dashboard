# iOS app

- `project.yml` is the source of truth; run `xcodegen generate`, never hand-edit `Coach.xcodeproj`.
- Layout follows size class, never device. Compact width is one column. Regular width (iPhone Duo's inner display) splits with `FoldColumns` in `Sources/Shared/FoldLayout.swift`, with the gutter on the hinge; the screen's `ScrollView` carries `.measuresFold()`. A lone empty or error card uses `.inLeadingFoldColumn()`.
- Use system bars (`.navigationTitle`, `.toolbar`). Don't hide the navigation bar or draw a custom title row; iPhone Duo moves only system components onto its side rail.
- Coach is a `NavigationSplitView` on regular width and a `NavigationStack` on compact, both driven by one `CoachSelection`. Keep `TabView` selection bound so a fold doesn't reset the tab.
- Every font goes through `Theme.FontStyle`. Prefer `ViewThatFits` to `lineLimit(1)` truncation.
- Simulator against a local server (DEBUG only): run `whoop-dev` with a throwaway `JWT_SIGNING_KEY`, mint a JWT with it, launch with `-COACH_API_BASE http://localhost:<port> -COACH_DEBUG_TOKEN <jwt>`. Never mint with the production key.
