# Coach's work log shows what it read and found, and the working line opens it

**Date:** 2026-12-11

**Decision:** Each tool call in Coach's work log carries a digest (the days it covered, one sentence about them, and the series), and the log shows that instead of timings. A line reads "13 days, Strain, Nov 26 to Dec 10, Averaged 10.3…"; a call with a series opens its data in a sheet; the turn's time appears once as "Worked for 14s". While Coach works, the pixel wave and its status line are a button that opens the same lines for the steps so far.

**Rationale:** The opened log was "— Food 10ms": a dash, a topic and a time, which says nothing about what Coach looked at. Per-call milliseconds are noise to a reader, so the turn's total replaces them. The digest is computed on the server from the full result because the phone only ever receives a row count, never the rows, so it cannot compute an average or a highest day itself. The server states the range, the average and the highest day, and the app only formats them. A digest is optional and decoded leniently, so logs from before it, and a digest of an unknown shape, still read as label and count and never cost the message. The pixel wave was the one part of a running turn that looked interactive and wasn't; opening it answers "what is it doing" while it is happening, using the finished log's own lines, so there is one language for both.

**Status:** active

**References:** `apps/ios/Sources/CoachWorkLogView.swift`, `apps/ios/Sources/CoachReadDataSheet.swift`, `apps/ios/Sources/CoachReadSummary.swift`, `docs/design/coach-design-system.md` (Coach)
