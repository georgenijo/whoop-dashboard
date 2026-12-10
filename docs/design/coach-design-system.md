# Coach design system (2026-12)

This is the visual system for the native Coach app (`apps/ios`). It replaces the Fleet Warehouse look from 2026-11-14 (see `docs/decisions/DECISIONS.md`). The direction was picked from three independent designs, and its rule is that **one distinctive element sits in a quiet system, and warmth comes from the data**. The goal is a product that is fun to use every morning.

## What the system refuses

These are the tells that made earlier rounds read as "vibe coded". Don't reintroduce them.

- Cards, outlined boxes, bento grids of tiles, hairline-ruled ledgers, and every section wrapped in its own surface.
- Several competing accent colors, decorative gradients, and glow.
- Chips, pills used as labels, uppercase tracked eyebrows, and icons in front of every row.
- Density without hierarchy. Each screen has **one** focal point.
- Invented numbers. Every figure is computed from the user's data. Copy states what's true, including "today's reading hasn't arrived yet".

## Tokens

| Token | Light | Dark | Use |
|---|---|---|---|
| `canvas` | `#FFFFFF` | `#1A1918` | The page. Nothing sits on a tinted surface. Dark is a soft warm gray, not black (2026-12-10). |
| `ink` | `#1C1B19` | `#F5F3F0` | Text and numerals (15.6:1 on the dark canvas). |
| `ink2` | `#6D6A66` | `#AAA6A1` | Secondary text (5.3:1 on white, 6.8:1 on the dark canvas, 5.5:1 on dark `ground`). |
| `ink3` | `#1C1B19` at 50% | `#F5F3F0` at 40% | Non-text marks: dotted average lines, rulers. At least 3:1 on the canvas, quieter than `ink2`. |
| `separator` | `#1C1B19` at 14% | `#F5F3F0` at 14% | A hairline between two rows on one surface. |
| `plate` | `#EDECE8` | `#201F1D` | What a route plate is made of under its map. |
| `ground` | `#EDECE8` | `#2B2A28` | Neutral landform, and a grouped surface (a Settings group). |
| `raised` | `#FFFFFF` | `#373533` | A surface lifted off `ground` or the canvas that is not glass. |
| `stateHigh` | `#A4DC80` | same | Recovery 67 and up. Fill only; never text. |
| `stateModerate` | `#FFD257` | same | Recovery 34 to 66. |
| `stateLow` | `#FF9A7E` | same | Recovery 33 and under. |
| `onState` | `#1C1B19` at 74% | same | Labels drawn on a state fill. Stays dark in Dark Mode, because the fill is light. |
| `run` | `#2653D6` | `#4468EC` | Running's identity: the run hill, run row labels (dark text `#8AA5FF`). |
| `zone1`…`zone5` | `#3F9FD8` `#2653D6` `#0B9B72` `#F0850F` `#DE2F5D` | `#4AA6D8` `#4468EC` `#19A67E` `#E2831F` `#EE4A78` | Heart-rate zones, only on a workout's route, heart-rate line and zone rows. Each zone always carries a text label too. |
| `button` / `buttonInk` | ink / white | `#F5F3F0` / `#141312` | The single primary capsule. |

Dark surfaces climb one ladder, each a lighter gray: `canvas` < `plate` < sheet < `ground` < `raised`, then Liquid Glass for system chrome. A sheet's page is `SheetSurface.color` (the canvas one step forward, `#242322` dark; the canvas in Light Mode), which a sheet takes with `sheetSurface()`. Under Increase Contrast `ink2`, `ink3`, `separator` and `ground` strengthen in both appearances. `ThemeTests` holds the ladder and the WCAG AA contrast of `ink` and `ink2` on every step.

Color rules:
- **Recovery state colors** appear only as the fill of a recovery landform.
- **Running blue and zone colors** appear only on workouts.
- **Everything else is ink on canvas.**
- **No gradients.** Liquid Glass is reserved for system chrome: the side rail, the tab bar, nav buttons and the composer field.

## Type

- **Figures and page titles:** SF Pro Rounded (`.rounded` design), with tabular numerals.
- **Words:** SF Pro (system).
- **Retired:** DM Sans and Geist Mono, from content UI. Mono stays only for code in Coach answers.

| Role | Spec |
|---|---|
| Page title | Rounded bold 34/41 |
| Date under title | SF Pro medium 17, `ink2` |
| Hero figure | Rounded **regular** 140 (landscape), 168 (portrait), 136 (folded), or 108 on the compact folded first screen. Letter-spacing −4. The unit is 42% size in `ink2`. |
| Hero caption | SF Pro 17/23. The first clause is semibold (e.g. "**Moderate, and earned.** …"); a quiet second line is `ink2`. |
| Row figure | Rounded medium 28/34, tabular; unit SF Pro medium 15 in `ink2` |
| Row label | SF Pro semibold 17/22 |
| Row note | SF Pro 15/20, `ink2` |
| Chart labels | SF Pro medium 13 |
| Status line | SF Pro 13/18, `ink2`: Coach's one working line, beside the pixel wave |

Everything scales with Dynamic Type through `relativeTo:`; the hero figure is capped.

**Density.** The table above is the phone's. A regular-width window under 700 pt tall (iPhone Duo's inner display, 669 pt) is *dense*: every role is set about one step smaller (×0.88, rounded to a whole point, never under 12): page title 30/36, labels and captions 15/19, notes 13/18, row figure 25/30, chart labels 12, and the landscape hero figure 120. Its rhythm tightens to match: first row at 136 with the hero's cap height level with it (hero top 124), rows 56 pt tall, on the 8 pt grid. The room the smaller type gives back goes to the ground, which stands taller (ridge 373…557 of 669 against 452…600), and the capsule follows short rows, 32 pt under them, stopping at its pinned slot once the rows reach it. `Theme.TypeScale` holds the window's density (`tracksTypeDensity()` at the root sets it), so a split-view column or a sheet matches the page beside it; `PaneGeometry` carries it for layout. Dynamic Type applies on top (2026-12-10).

**Spacing.** Gaps come from `Theme.Spacing`: 4, 8, 12, 16, 20, 24, 32.

## Primitives

Build each primitive once in `Shared/` and reuse it everywhere.

1. **`MarginRow`.** A figure in a fixed left column (about 96 pt; 92 pt in portrait), with label and note beside it, aligned on the first baseline and at least 58 pt tall.
   - It has no separators, background or icon.
   - Tapping pushes detail. Show a trailing chevron only where the row is a navigation row in a Settings-style list.
   - Variants:
     - date as the figure (logs and thread lists);
     - several sessions of one sport on one day collapse into one row ("Two runs, 7.21 mi");
     - a bold label marks a hard session (strain ≥ 10).
2. **`Landform`.** A smoothed, flat-filled area chart: the one distinctive shape on a screen.
   - It bleeds off the leading, trailing and bottom edges of its pane and stops at the fold band.
   - It plots a trend, never the raw readings:
     - a Gaussian (reflected at both ends) with sigma 1.9 days for a 30-day window, 2 days for 90 days and 1.3 weeks for a weekly series, with knots at least 9 pt apart;
     - the last four knots are pulled toward the latest reading (weights 1, 0.62, 0.32, 0.12), so the dot sits on the true value;
     - a Catmull-Rom curve runs through the knots;
     - the scale runs from 12% of the range below the lowest knot to 6% above the highest.
   - A dotted average line (`ink3`) carries a small whole-number label ("Average 57"). The label is `ink2` over the canvas and the fill's label color over the fill; where the ridge runs through it, it moves to the nearest clear span, or is drawn twice, clipped along the ridge. Its top is its own height plus 4 pt above the rule (22 pt at the least), measured at the text size in use (`LandformShape.chartLabelSize`); page text, and a run's heart-rate label, are placed against that measured size, never an estimate.
   - A neutral ground is only 1.2:1 against the dark canvas, so in Dark Mode its ridge carries a 1 pt `ink3` rim, which stops short of a label the ridge runs through. Coloured fills, and the neutral ground on a light page, need none.
   - An ink dot with a canvas ring marks "now" or the selected point.
   - Start and end labels sit along the bottom ("Nov 8", "Today").
   - The fill is a state color (recovery), `run` (weekly running distance) or `ground` (anything else).
3. **`InkCapsule`.** The one primary action per screen: 50 pt tall, fully rounded, filled `button` with `buttonInk` text. A quiet `ink2` text link may sit under it ("Previous analysis, Dec 3 ›").
4. **`Lens`.** Filter and range as one row of words under the title. The selected word is semibold ink; the others are regular `ink2`. It has no container or underline. It replaces `RangePicker` and segmented controls inside content.
5. **`RoutePlate`.** The hero of a run.
   - MapKit, muted, sits under the GPS polyline.
   - The polyline is colored per segment by heart-rate zone, with small mile beads (1, 2, 3…) and start and end marks.
   - A heart-rate line runs below it, in zone colors, against the average.
   - The elevation profile is the plate's lower edge, with a mile-pace ruler under it.
   - Without route data, the plate collapses and the page leads with distance.
6. **Week heading.** "November 23 to 29", then one sentence of totals (**semibold** clause, then plain), then a quiet recovery and sleep line.
7. **`LoadFailureView`** (`Shared/LoadFailureView.swift`). The one way a failed load looks, and the one way to try again.
   - Two sentences set like a hero caption: a semibold lead that says what is missing ("Couldn’t load your recovery history."), then a quiet `ink2` line that says what to do ("Check your connection and try again."). Then one `InkCapsule` titled **Try Again** (`LoadFailure.retryTitle`), 20 pt under the sentence. On a page with nothing else on it, trying again is the primary action, so it takes the capsule.
   - It is never a card, never carries an icon, and never shows a status code, an error name or the system's own error text.
   - Errors become sentences in one place, `LoadFailure(error)`. A page passes only its subject, as it reads after "load" ("your plans", "today’s readings", "this workout"):

     | Reason | When | Lead | What to do |
     |---|---|---|---|
     | `offline` | the request never got a response | Couldn’t load *subject*. | Check your connection and try again. |
     | `timeout` | it timed out (also 408, 504) | Couldn’t load *subject*. | It’s taking too long. Try again in a moment. |
     | `server` | any other status, or an unreadable answer | Couldn’t load *subject*. | Coach isn’t answering. Try again in a moment. |
     | `notFound` | 404, 410, on a page that can be missing | Couldn’t load *subject*. | It isn’t available on Coach yet. (Or the page's own sentence: a workout says "It may have been deleted.") **No button.** |
     | `signedOut` | 401 (the app returns to sign-in by itself) | You’ve been signed out. | Sign in again to see *subject*. |

   - `notFound` has no button, because asking again cannot change the answer and Back is the way out. A page every account has (Today, Plans, Activity) passes `canBeMissing: false`, so a 404 there reads as `server` and can be tried again. Sign-in uses the same words for the same reasons (`AuthFailure.advice`). "in a moment." is bound with no-break spaces, so a narrow column breaks before it and the sentence never ends on "a moment." alone.
   - **Trying again always visibly does something.** The view owns the retry (`LoadRetry`): it awaits the page's `retry`, and meanwhile the capsule keeps its exact size, shows a spinner in place of its title (VoiceOver reads "Trying Again…") and takes no taps, for at least 0.6 s (`LoadRetry.minimumAttempt`, the same as sign-in). A retry that fails ends with the error haptic and VoiceOver is told the sentence again. The page must keep the failure on screen until `retry` returns: it never swaps in its loading page for a retry, or an instant failure (no connection) would put the same sentence back before the next frame, as if the button did nothing.
   - A whole page that failed uses `LoadFailurePage`: the page's own title (and Today's date, or a history page's range `Lens`) exactly where the loaded page draws it, then the failure 24 pt under the title block's last line, whatever that line is (no empty subtitle row is held under a bare title). Every failed page has a title: a pushed page whose title comes with its data names what it is ("Workout"), so the sentence never floats under an empty band. A control that only makes sense with the data is not offered on the failed page (Activity's Year button shows once the log has loaded). It is at most 356 pt wide, the hero caption's measure, so on iPhone Duo's open display it stays on the leading page; it scrolls at accessibility text sizes; VoiceOver reads the two sentences as one element, and is told them once when the failure first shows and again each time a retry fails, not each time the tab comes back.
   - A refresh that fails while the page already shows data keeps the data and adds one quiet line under the title, with no chevron (a chevron means "go somewhere"). The line is a sentence that is also the link, so it is in sentence case and says why when the reason is the connection: "You’re offline. Try again." or "Couldn’t refresh. Try again." (`LoadFailure.refreshLine`).
   - Today, Plans, Activity, metric history and run detail use it. **Still to follow** (each in its own lane's file): the bold "Retry" text in a chat turn (`ChatSendFailure.swift`) and in the thread list (`ThreadListView.swift`), "Retry" in the model sheet (`CoachModelPicker.swift`), and the circular-arrow "Retry" rows in Settings (`CoachAccountSettings.swift`, `ChatGPTConnection.swift`, `Devices/DevicesView.swift`). Inside a list or a transcript the capsule is too heavy, so those keep a quiet control, but they should take the same title ("Try Again"), the same sentences from `LoadFailure`, and no chevron or status code. The places that still build a status-code string or a bare "Retry", all of which should take their sentence from `LoadFailure(error)`:
     - `ChatView.swift:533`: "Retry" when a thread’s history fails to load (and :491 after a failed send), and at :1198 `loadError = "Server error (code)"`.
     - `ThreadListView.swift:177`: the list’s "Retry", and at :476 `phase = .error("Server error (code)")`.
     - `ChatSendFailure.swift:437`: the turn’s "Retry", and at :103 "Server error (status)".
     - `CoachModelPicker.swift:570`: "Retry" in the model sheet.
     - Settings: `CoachAccountSettings.swift`, `ChatGPTConnection.swift`, `Devices/DevicesView.swift`.

## Geometry (iPhone Duo)

Every pane has exactly two text edges, and nothing crosses the fold band.

| Pose | Size (pt) | Text edges |
|---|---|---|
| Inner, landscape | 952 × 670 | left page 32…431, fold band 455…495 (empty), right page 519…843, system rail 867…952 |
| Inner, portrait | 662 × 941 | 36…626. Two columns, 36…319 and 343…626. Bottom glass tab bar. |
| Outer (folded) | 458 × 667 | 24…362, then the rail |

- **Vertical rhythm:** title top at 28 (landscape and portrait) or 22 (folded). Hero top at 138 in landscape. The right page's first row starts at the hero figure's cap height.
- **Top edge:** every page is laid out by `PaneReader`, which measures from under the status bar. Beside iPhone Duo's rail there is none, and the inline navigation bar is empty (its items are on the rail), so the pane starts at the display's top edge; before, a tab with toolbar items sat 23 pt lower than one without.
- **Row figures:** a figure keeps 8 pt clear of the label column and shrinks to do so ("15,418" used to touch "Most steps").
- **Bottom alignment:** the `InkCapsule` bottom-aligns 32 pt above the pane bottom, with its one link line (82 pt in all) reserved under it whether or not there is a link.
- **Canvas everywhere:** a screen whose content is clear (a scroll view with its background hidden, sign-in) uses `canvasBackground()`, and the launch screen is the `LaunchCanvas` asset, so nothing falls back to the system's black.
- **Under a bottom bar:** on an iPhone the tab bar floats over the pane's foot. `PaneGeometry.bottomBar` measures it and a folded ground rises with its axis labels (`groundLift`), so the labels rest 8 pt above the glass while the fill still bleeds under it. Beside iPhone Duo's rail there is no bar and nothing moves. A pinned capsule's slot ends 16 pt above the bar. In Dark Mode the glass's white glyphs need help over a ground's light fill, and the page gives it without a band of colour beneath its controls (`ChromeScrim` in `PaneReader`): behind a floating tab bar the page dims 60% toward the canvas inside the bar's own footprint only, soft at the outline, so it reads as the glass's tint and the ground keeps its colour beside and below the bar (white labels keep 4.5:1); beside iPhone Duo's folded rail, which carries glyphs only, the ground eases 35% toward the canvas over a 48 pt smoothstep (3:1). The tab bar's icon and title colors are left to the system. Every root tab carries the Settings button in its top bar, so the page title sits at the same height on each tab of a phone.
- **Folded first screens are measured, not clipped:** Activity's window rests on the last whole row or week heading when that gives up no more than one row pitch, and otherwise keeps its height and ends in a 20 pt fade. Plans carries two rows of evidence, or one, whichever leaves the capsule and link whole 16 pt above the ridge.
- **Large text:** at accessibility sizes nothing is pinned and the ground is left out; landscape keeps its two pages (`FlowingPane`), each scrolling on its own.
- **Short pages:** on a phone and folded, the capsule keeps its pinned slot even under a short list (a three-session plan leaves the middle of the page empty): the primary action stays where the thumb expects it on every page. Only the dense landscape pane lets it follow the rows. A rest day in a plan takes a quiet dash where a session's number goes and the standard row pitch, so it reads as a day of its own. At accessibility text sizes the capsule's title keeps its size and wraps to a second line; the capsule grows from 50 pt.
- **Pinning:** the capsule and its link are pinned outside the scroll view, rows scroll above them, and a `Landform` is fixed to the pane bottom; it never scrolls with the rows. Folded, the ground sinks away as the page scrolls and the rows are clipped above it, so no band of ground sits between two groups of rows.
- **Line height:** each type role sets its line height (caption 23, label 22, note 20), half above and half below, so the pitch matches the spec.
- **Pinning:** pin the sidebar or pane widths to the hinge (`hinge.upperBound`) instead of a flexible range.
- **Insets:** use the same horizontal inset for chat content, composer and lists. No 12/16/20 mixing.
- **Chart plots:** run edge to edge of the text column. Axis labels go inside the plot, never on a trailing axis.

## Screens (summary)

- **Today.** Hero recovery figure with its caption. Rows: sleep (against need), HRV and RHR (against the 30-day average), yesterday's strain, steps so far. The 30-day recovery `Landform` in the state color. The capsule "Review with Coach".
- **Activity is one training log.**
  - The hero is the current calendar week (Monday to Sunday), or last week when this week has nothing yet. The figure is running distance when the week has runs, otherwise training time.
  - The `Landform` is 12 weeks of running distance in `run`, with a "Previous best" dotted line.
  - The week's sessions are `MarginRow`s, newest first.
  - Scrolling down is history, one week heading at a time.
  - The `Lens` offers All sessions, Runs, Walks and Other.
  - A calendar button on the rail opens Year.
  - Merged away: the Workouts table, the donut, zone and distance charts, Weekly, Training load, Progress, Records and Year review.
- **Run detail.** `RoutePlate` on the left page. On the right page: distance hero and a sentence, then rows for pace (fastest mile), heart rate (name the source when Whoop and Garmin disagree) and strain, then zone minutes as one-line rows, then the capsule "Ask Coach about this run".
- **Metric history** (recovery, sleep, strain, steps, HRV, RHR). One template: average as the figure, days as the `Landform`, then best and lowest days and related vitals as rows. The `Lens` offers 30 days, 90 days and Year. It opens from the figure itself on Today, in a week heading, or on Year.
- **Year.** Sessions this year as the hero, records with dates as rows, and weekly sessions as a `ground` `Landform` with a month ruler.
- **Coach.**
  - Threads on the left page, with the day as the margin figure. The conversation is on the right.
  - The reader's question sits in one quiet bubble: regular weight on `ground`, against the trailing edge, with 20 pt continuous corners. It is the one bubble in the app and adds no color: `ground` is one step up the surface ladder on the dark canvas. A bold question on the left edge read as one of Coach's own headings, and a long transcript as one document. The answer has no surface: regular ink straight on the page (2026-12-10).
  - A conversation says which one it is: its title is in the phone's top bar, between Threads and New chat, and on iPhone Duo (bars on the side rail) it is one `ink2` line pinned to the top of the conversation's page, where it stays when the keyboard is up. The line's height is kept from the first question, so the name arriving moves nothing. A new chat shows no title. A transcript held while the next one loads keeps its own name until both change. The Duo's line sits in a band of canvas of its own (6 pt above the name, 12 pt below), as a bar would hold it: nothing of the transcript shows inside the band, and below it lines fade in over about one line, so no passing sentence is read against the name. The name grows with the text size as far as `accessibility1`, as a bar's title does; past that the large content viewer has it. "Hide keyboard" is a bar item only beside the rail; a phone's bar keeps its two buttons so the name stays centred while typing, and there a scroll or VoiceOver's escape puts the keyboard away. Every history opens covered: the transcript being left (or the canvas) stays up until the new one has come to rest at its end, and a conversation's first frame is laid out from what the last one measured (`ChatChrome.last`, `ChatColumn.last`), so no frame is ever drawn off its end. "Thinking…" leaves without a fade the moment the answer's first words take its place.
  - A failed turn carries its reason and Retry only while it is the conversation's last reply. Earlier ones, and one the conversation has since moved on from, are one `ink2` line, "Reply didn't finish".
  - While Coach works, one line says what it is doing: the pixel wave (`CoachPixelWave`, see Motion) and, beside it, the current status in the status-line role (13 pt `ink2`): what Coach says it is doing ("Pulling this week’s recovery, sleep and strain first."), else the step running ("Reading sleep…"), else "Thinking…". Each new status replaces the last; nothing stacks. The status is never set like the answer: the server holds text that comes before a tool back from the answer and sends it as `status` (`lib/coach/status-stream.ts`), and the answer starts only once the text is clearly an answer.
  - When the answer's first words arrive, the wave and the line go, and what Coach read becomes the `ink2` sentence above the answer. Opened, it lists one line per call and then what Coach said while it worked.
  - The transcript fades into the canvas where it meets the top of the page and across the top of the composer's glass, so nothing readable sits behind the title, the placeholder or a draft, and nothing shows again below the composer.
  - A button that already asks the question ("Review with Coach") sends it on the tap; one that offers a starting point ("Ask Coach about this run") leaves a draft.
  - What Coach read is one `ink2` sentence ("Read 30 days of recovery, 7 nights of sleep and 2 workouts") that expands to one line per tool call.
  - Inline charts are `Landform`s.
  - The composer is a glass field where the capsule would sit.
- **Plans.**
  - The hero is today's guidance sentence. It must account for yesterday's strain and sleep debt, not just the band.
  - Saved plans are rows marked "By Coach" or "By you". The empty state shows what a plan would build on.
  - In a plan, sessions are on the left page and exercises on the right.
- **Settings.** The one page whose sections sit on surfaces: inset groups on `ground` (radius 16), a header above each, hairline dividers between rows. Each row has its title and value on one line and a sentence under it; when the two don't fit (large type, a narrow column) the value drops under the title, which is never squeezed. A row that opens something ends in its accessory (a chevron for a page in the app, an up-right arrow for one outside it, a circular arrow for an action done in place) and those values share one column; a row that opens nothing (Version) has no accessory and its value ends on the row's trailing text edge. A fixed choice is made in place with the app's segmented control (the distance unit), never a system menu; at accessibility sizes it is one row per choice with a check. The groups, in one order in every pose: Devices (one row per device, each row its device's one action, then "Main device" when there is a choice to make), Data, Preferences, Coach, Provider keys, About, Account (how this person signed in, with the masked email when the server sends one, then Sign out). Unfolded, the first three are the left page and the rest the right, so reading down one page and then the other is the folded order. A row whose value is a verb it performs in place or in a sheet (Apple Health "Connect", Garmin "Add key", never "Connect" beside "Garmin", which reads as Garmin Connect) is a button: the verb is medium ink and the row has no chevron (`Accessory.action`); the mark's place is kept, so a spinner takes it without the row changing height. A row that opens a page states where things stand ("Not connected"), never a verb. A provider's row keeps to its two-word state and whose key it uses; the whole sentence about what is wrong is said once, on the provider's page, and the Model row only marks an affected model with the warning glyph before its name (VoiceOver hears the problem as the row's hint). A row is as tall as its text and never gives a line up to a column offered too little. A failed sync shows "Couldn't sync" with the warning glyph as the row's value and keeps the last successful sync under it. "What's new" is a link on the title's line, or the bar's trailing item where the system draws the title. Pages opened from Settings use the same parts (`SettingsPage`): the page title (see "Page titles"), the same text edge, the one primary action as the ink capsule, Save in the system bar on a page that takes typed input (bar actions are symbols with spoken names, so on iPhone Duo they sit on the side rail and the title does not move), a destructive action alone on its own surface in `danger`, last on the page in one column (a page with an `aside` places it with `SettingsAside`, as the Whoop page does: what Coach reads comes before Disconnect folded and is the right page unfolded); never a system `Form`. A secret key is typed into the one `KeyField` (`Shared/KeyField.swift`: the group's title is its visible label, an `ink2` "Paste your key" prompt, the system Paste button tinted `pasteFill`, an opaque mid grey its white label clears at 4.5:1 and which stays quieter than the prominent action), and what came of it is a `KeyFieldNote` straight under the field, before any standing note, with the warning glyph in `danger` when it failed, cleared as soon as the key changes; after a failure in a sheet the field takes the caret back. A row's detail that is one phrase has no full stop ("Last data Dec 7"); two or more are sentences. Unsaved Instructions are saved by leaving the page; a draft that could not be saved comes back on the next visit with "Discard changes", is sent only by Save or a new edit (once edited, the "unsaved changes are back" note gives way to "Saved when you leave this page", so the page never says both), and is forgotten when the account changes. A row and the page it opens say the same thing about state. Settings is pushed onto the stack of the tab it was opened from, Coach included (over the list when the list is in front); Today, Activity and Plans carry the account button in one fixed slot (`TabBarActions`): the first item on iPhone Duo's rail and the trailing item of an iPhone's top bar, with the tab's own actions (Activity's Year) after it. Coach reaches Settings from its sidebar or drawer and has no account button. Provider keys show each provider's state as the value ("Working", "Key rejected", "Out of usage") with the fix one tap away. A settings list is a lookup page, not a morning read, and without surfaces it read as one undivided column (2026-12-09 and 2026-12-10, see `docs/decisions/DECISIONS.md`).
- **Page titles.** A pushed page is named with `.pageTitle("Name")` (`Shared/PageTitle.swift`), and whoever has the room draws the name. Where the bars are along the top (an iPhone, iPhone Duo's inner display held portrait, iPad) the system draws it as a large title that collapses into the bar, so a scrolled page still has a name and rows pass under the bar's scroll edge effect instead of under a floating Back. Where the bars are on iPhone Duo's side rail there is no bar over the page, so the page draws the title itself on its text edge. A page adopts it in one line: replace `.modifier(PageDrawnTitle(title: "Year"))` with `.pageTitle("Year")`, and draw the page's own title with `PageTitleText("Year")` (it draws nothing where the system has the title), or put an existing header behind `@Environment(\.drawsPageTitle)`. Under a system title a one-column page takes the title's 16 pt edge. The system's large title follows Dynamic Type like a drawn one (`AppAppearance.largeTitleFont`, 34 pt growing to 52 pt), so the title still leads the page at accessibility sizes. Settings and its pages use it; Run detail, Year, metric history and Plan detail still draw their own title everywhere and can adopt it this way. `PageDrawnTitle` stays for surfaces that always draw their own title: sheets and the conversation.
- **Model sheet.** Opened from the chat's model line and from Settings. A `Lens` of provider words over one list of that provider's models: 44 pt rows, no dividers or surfaces, the maker's mark in one column, and the chosen model in semibold with a check. A broken provider marks its word and opens its list with the reason and the fix; a working one says nothing. Reasoning for the chosen model is a stepped track pinned to the bottom of the sheet, and it never opens inside the list. Search lists every match across providers (2026-12-09, see `docs/decisions/DECISIONS.md`).
- **Sheets.** Every sheet takes `sheetSurface()` (`Shared/SheetSurface.swift`) on its root view and paints no background of its own. Light, the surface is the canvas and depth is the dimming behind it. Dark, it is the canvas one step forward, so a sheet has an edge on a dark page. Text starts 16 pt from the sheet's edge, the edge of the system bar's own title and buttons. **Buttons:** a sheet's actions are system bar items with words for labels, in the bar of the sheet's own `NavigationStack`, never a capsule or link drawn in the content. A sheet that only shows something has "Done" (`.sheetDone(identifier:)`, a `.confirmationAction`); a sheet that takes input has "Cancel" (`.cancellationAction`) and the verb that commits, "Connect" or "Save" (`.sheetActions(confirm:cancel:)`), which says "Connecting…" while it runs. Beside a Cancel the committing verb is the sheet's one prominent button (`.glassProminent`, applied by `SheetActions`), the same emphasis as a page's Save; a lone "Done" stays plain. Words, not symbols: on iPhone Duo a symbol item moves to the side rail, away from the sheet it acts on, while a worded item stays in the sheet's bar. What's new, the analysis sheet and the Garmin key sheet use these; the model sheet's Done is the same placement and should move to `.sheetDone`. On the folded iPhone Duo the bar's trailing item sits clear of the clock and status items, which the system keeps over the sheet's top corner, so it is inset from the sheet's edge there; that is the system's placement. A page pushed inside a sheet (a provider's key from the model sheet) is a page: its Back and its Save symbol are on the rail, and it stands on the sheet's surface (`SettingsPane` detects the sheet). On iPhone Duo's open display a centred sheet straddles the hinge, so its content goes in `SheetPages`: the title on the page before the crease and the body on the page after it. What's new and the analysis sheet are built this way. `SheetPages` is the sheet's scroll view: the title page stays put while the body scrolls, unless the title page is itself taller than the sheet. Side by side, the body's first line starts its capitals level with the title's (`firstLines`). The title page is for reading only: pinned, it takes no touches, so controls go on the body page or in the toolbar. The Garmin key sheet is built on `SheetPages` too: what the key is on the leading page; the labelled field with Paste, and the link to Garmin's page, on the trailing one, with the field focused on open. Known exceptions, each waiting on the lane that owns its file: the recovery guide (`PlansView.swift`) has the surface and a grabber but keeps 28 pt margins and a bottom Done; the Provider keys sheet (`ChatView.swift`) is a system `Form` on the system's own sheet background.
- **Sign-in.** The first screen is set like Today: the name as the hero figure (96 pt folded and open, pulled back by its side bearing so the "C" starts on the text edge), then a sentence whose first clause carries it and a second that says the coach is AI. The mark is the app icon itself (`Mark` image set), in its own colors in both appearances, with a hairline edge in Dark Mode. Sign in with Apple is the page's capsule (white in Dark Mode, black in light; Apple's black button has no edge on a dark page). Unfolded, the name is on the left page and the button on the right, its middle level with the middle of the name's capitals. A failure sits directly above the button in both poses, set as every failure is (a semibold sentence that says what happened, then a quiet one that says what to do: "Couldn’t save your sign-in on this iPhone." / "Sign in again."), and VoiceOver speaks it. The button is the page's only control: after a failure that spared Apple's token (connection, Coach not answering, storage) it sends that token again without opening Apple's sheet, and otherwise it starts a new sign-in. There is no second "Try again" control. The sentence moves nothing where there is room; at large text sizes the page scrolls rather than let anything overlap or leave the display (`AuthLayout.column`, `AuthLayout.spread`). Every attempt shows "Signing you in…" for at least 0.6 s and a failed one ends with the error haptic, so trying again always visibly does something.
- **Two pages side by side** (`SheetPages`, `DevicePages`, sign-in). Each page is one accessibility group and the leading page is read first, so VoiceOver finishes one page before the next instead of reading across the hinge.
- **Device setup ("What do you wear?").** A navigation stack inside the cover, so the Garmin key step is a pushed page with the system's Back. The key field has its name above it ("Garmin API key"), sits on a `ground` surface with a system Paste button, and its prompt is `ink2`. Unfolded, the question is on the left page and the choices on the right. A link that dismisses or goes back carries no chevron.

## Motion

There's one moment on first appearance: the landform's ridge draws in and the figure settles. Nothing loops or pulses afterwards, with one exception: while Coach works, its pixel wave loops (3 × 3 ink squares of 4 pt with a 1.5 pt gap; a wave from the middle-left square to the right corners every 650 ms, each square delayed (column + |row − 1|) × 90 ms, easing between 16% at 88% size and 92% at full size). It is on screen only while Coach works and stops when the answer starts; with Reduce Motion it is a still glyph. Coach's status line rises in as the last one leaves (cross-fades with Reduce Motion) (2026-12-10). Reduce Motion is respected: with it on, nothing slides, scales or draws in. A change of state may still cross-fade, and a pressed control may dim. Any `withAnimation`, `.animation` or moving `.transition` reads `accessibilityReduceMotion` and passes `nil` (or an opacity-only transition) when it is on.

## Accessibility

- **One element per thing.** A row, a caption or a list item is one element (`.accessibilityElement(children: .combine)`), and a decorative glyph (a bullet, a chevron) is removed from it. Nothing that is not a control on screen is in the tree: keyboard shortcuts are scene commands (`KeyboardCommands`), not hidden buttons, and they go to the window in front through a focused scene value (`KeyboardCommandTarget`).
- **A combined element reads as sentences.** `.combine` joins its lines with ", ", which after a full stop is spoken as "readings., Check". A caption sets its own label instead: `HeroCaptionView.spoken` puts a space after a line that ends its sentence and a comma after one that does not. A page heading is its own element; the sentences under it are a second one (sign-in's "Coach").
- **Still to follow** (each in its own lane's file):
  - `Dashboard/TodayScreen.swift:389`: the Today hero caption is a hand-built `.combine`, read "High recovery., 7 above your 30-day average." Use `HeroCaptionView` or `HeroCaptionView.spoken`.
  - `Shared/MarginRow.swift:145` and `:244`, fed by `Dashboard/TodayCopy.swift:266`, `:287`, `:306-311`, `:333-344`: a row with no reading speaks its placeholder figure ("—, Sleep, Not recorded yet", "—, Latest strain", "—, Steps"). Hide a "—" figure from accessibility; the note already says what is missing.
  - `Dashboard/TodayScreen.swift:351-362`: the hero is listed twice, as "Recovery, 71 percent" and again as a button "71, %". Make it one button element with the first label.
- **Fixture runs match the shipped tree.** The UI tests' probes (`ui-stall`, `ui-probe-*`, a ground's inner labels) are mounted only with `-COACH_UI_PROBES 1`, which the UI tests pass. A plain `-COACH_UI_FIXTURES` run, the one used for audits and screenshots, has the accessibility tree the app ships with and nothing that ticks.
- **Failure states are staged, not waited for.** `-COACH_UI_LOAD_FAILURE offline|server|missing` (fixtures on) fails every read under `-COACH_UI_LOAD_FAILURE_PATH` (default `/api/ios/`), and `-COACH_UI_SIGN_IN_FAILURE apple|connection|server|rejected|storage` opens sign-in on a failure. Both stay on the device.
- **Fixture runs are offline.** Every client uses the in-process session, the Keychain is left alone, and `FixtureOfflineGuard` refuses and logs ("CoachFixture blocked …") anything else sent through `URLSession.shared`. Run detail's map is the one exception: MapKit fetches its tiles itself.
