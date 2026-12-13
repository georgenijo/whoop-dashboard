# iOS charts repeat the ridge as fine contour lines

**Date:** 2026-12-13

**Decision:** Draw subtle contour lines inside each existing iOS landform fill. Clip the lines to their own area and keep them behind the data lines, labels and markers. The open ridge supplies the contour shape. The closing sides and bottom of the area never become strokes.

**Rationale:** George chose the contours alone from the Duo design comparison. Repeating the existing ridge preserves the chart geometry and colors. The lines carry no additional readings and take no part in scrubbing or accessibility.

**Status:** active

**References:** `apps/ios/Sources/Shared/Landform.swift`, `docs/design/coach-design-system.md`
