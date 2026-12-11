# Coach calculates a Garmin's recovery, strain and sleep scores, the same way as an Apple Watch's

**Date:** 2026-12-10

**Decision:** For a user whose main device is a Garmin, recovery, strain, sleep need, sleep performance and consistency are Coach's own calculations, made with the formulas already used for an Apple Watch (see "Coach calculates its own scores for an Apple Watch main device", 2026-12-09, in `DECISIONS.md`). One module, `apps/web/src/lib/scores/coach-scores.ts` (moved from `lib/healthkit/apple-scores.ts`), scores both devices; only the table names differ. Whoop is unchanged: it supplies its own scores.

Garmin's own figures no longer stand in for a score. Body Battery at wake is not written to `recovery_score`, and Garmin's Sleep Score and sleep need are not written to `performance` and `sleep_need_ms`. All three are kept in the rows' `raw` (`body_battery_at_wake`, `garmin_sleep_score`, `garmin_sleep_need_ms`) and shown nowhere.

Inputs: Garmin's overnight HRV (RMSSD) and resting heart rate for recovery; the day's active calories and the heart rate of the day's workouts for strain; the night's stages and bed and wake times for sleep. A Garmin activity's calories (on `garmin_activities`) are taken out of the day's active calories, so a run is not counted twice. Scores are recalculated after every Garmin pull, from the earliest day written forward, and when a workout lands.

Today (web and iOS) shows the score as recovery, in the same bands and state colors as every device, with the note "Calculated by Coach from Garmin." Until four earlier days exist the hero leads with HRV or resting heart rate and says "Coach's recovery score appears after a few days of Garmin data." The Coach prompt and health context say the scores are Coach's calculations, not Whoop's and not Garmin's.

Days stored before this change are recalculated once, when the database is next opened (`recalculateStoredGarminScores`, guarded by the `app_settings` key `garmin_coach_scores`). The Body Battery and Sleep Score values those rows held are moved into `raw` first, so nothing is lost.

**Rationale:** George's call (2026-12-10): strain, sleep and recovery have to work on every device and be calculated the same way; Whoop gives its own, and Coach calculates whatever Garmin and Apple Health do not. Body Battery at wake is on a different scale from recovery (it usually reads high after any full night), so under the same bands and colors it would say something else, and a Garmin had no strain at all, which left the strain row, the strain target and the third hill of Today's range empty. One set of formulas means a number reads the same whichever watch produced it.

**Known limits:** Garmin's activity calories include resting calories, so everyday activity on a workout day is counted slightly low. A day with a resting heart rate but no overnight HRV is scored from the resting heart rate alone. Steps for a Garmin main device still come from the other sources. An iOS build from before this change still labels a Garmin user's score "Body Battery" until it is updated.

**Status:** active. Supersedes, in `DECISIONS.md` "Garmin can be a main device" (2026-12-09), the rule that nothing is estimated for Garmin and that Body Battery at wake and Garmin's Sleep Score fill the score columns.

**References:** `apps/web/src/lib/scores/coach-scores.ts`, `apps/web/src/lib/garmin/daily.ts`, `apps/web/src/lib/garmin/daily-store.ts`, `apps/web/src/lib/db/connection.ts`, `apps/web/src/lib/devices.ts`, `apps/web/src/lib/today-page.ts`, `apps/web/src/lib/coach/prompts.ts`, `apps/web/src/lib/db/summary.ts`, `apps/ios/Sources/DashboardView.swift`, `apps/ios/Sources/Dashboard/TodayCopy.swift`
