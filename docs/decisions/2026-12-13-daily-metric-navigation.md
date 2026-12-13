# Navigate daily readings by calendar day

**Date:** 2026-12-13

**Decision:** On iOS, the arrows step one calendar day at a time and the calendar jumps to a day. The selected date ends the 30- or 90-day window. The headline shows that day's reading, including an explicit gap when there is no reading. Individual workouts, runs and weekly summaries keep their existing navigation.

**Rationale:** A daily measurement can be missing or arrive late. Opening the date of the displayed reading and keeping its data source lets the detail match the original tile or row. The API supplies the current account day and time zone so the client can follow midnight while travelling. Older requests without an end date retain their existing window.

**Status:** active

**References:** `apps/ios/Sources/Activity/MetricHistoryView.swift`, `apps/web/src/lib/ios/range.ts`
