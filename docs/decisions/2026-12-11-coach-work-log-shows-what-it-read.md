# Coach's work log shows what it read and found, and the working line opens it

**Date:** 2026-12-11

**Decision:** Each tool call in Coach's work log carries a digest (the days it covered, one sentence about them, and the series), and the log shows that instead of timings. A line reads "13 days, Strain, Nov 26 to Dec 10, Averaged 10.3…"; a call with a series opens its data in a sheet; the turn's time appears once as "Worked for 14s". While Coach works, the pixel wave and its status line are a button that opens the same lines for the steps so far.

**Rationale:** The opened log was "— Food 10ms": a dash, a topic and a time, which says nothing about what Coach looked at. Per-call milliseconds are noise to a reader, so the turn's total replaces them. The digest is computed on the server from the full result because the phone only ever receives a row count, never the rows, so it cannot compute an average or a highest day itself. The server states the range, the average and the highest day, and the app only formats them. A digest is optional and decoded leniently, so logs from before it, and a digest of an unknown shape, still read as label and count and never cost the message. The pixel wave was the one part of a running turn that looked interactive and wasn't; opening it answers "what is it doing" while it is happening, using the finished log's own lines, so there is one language for both.

**Status:** active

**References:** `apps/ios/Sources/CoachWorkLogView.swift`, `apps/ios/Sources/CoachReadDataSheet.swift`, `apps/ios/Sources/CoachReadSummary.swift`, `docs/design/coach-design-system.md` (Coach)

## Revised 2026-12-11

TestFlight build 382 showed the first shape broken: the figure column of a `MarginRow` could not hold "23 daily snapshots", so the figure was pushed off the left edge, the topic collided with the range, a summary rendered bold as if it were a label, and what Coach said was dumped after the tools. The work log now copies the T3 Code agent transcript. The collapsed line is "Worked for 14s ›" ("Stopped after 4s" when the turn ended early); opened, it shows the work in the order it happened, with Coach's sentences as plain paragraphs between tool lines, each tool line one sentence ("Read 13 days of strain, Nov 26 to Dec 10") that opens to its digest, and "Show the data" for a series.

The `MarginRow` figure column was dropped for this: it fits a short figure over a short unit, and a tool call's count and unit are neither short nor always present ("Read workout plans" has no count), so a column sized for one case breaks the other. A sentence wraps at any text size and needs no special case for a missing count.

To keep the order, each stored tool activity carries an optional `notes_before`, the number of `notes` Coach had said when the tool started (`CoachWorkLogCollector`). It is additive: logs without it show the notes first, then the calls. Live, the app counts the folded notes at `tool_use_start`, so the working line opens to the same order. The "Worked for" line at the foot is gone (it is the header now), and the cap is twelve tool lines.
