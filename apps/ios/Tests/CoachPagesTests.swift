import XCTest
@testable import Coach

/// The words on Coach, Plans and Settings. Every one is a pure function of
/// plain values, with synthetic inputs only.
final class CoachPagesTests: XCTestCase {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    private let us = Locale(identifier: "en_US")

    private var context: TodayCopyContext { TodayCopyContext(locale: us, calendar: calendar) }

    private func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
    }

    // MARK: What Coach read

    private func call(_ name: String, _ rows: Int?, failed: Bool = false, ms: Int? = nil) -> CoachReadSummary.Call {
        .init(name: name, rows: rows, durationMs: ms, failed: failed)
    }

    func testReadSentenceNamesWhatWasRead() {
        let sentence = CoachReadSummary.sentence([
            call("query_recovery", 30), call("query_sleep", 7), call("query_workouts", 2),
        ])
        XCTAssertEqual(sentence, "Read 30 days of recovery, 7 nights of sleep and 2 workouts.")
    }

    func testReadSentenceAddsUpCallsOfOneTool() {
        XCTAssertEqual(CoachReadSummary.sentence([call("query_workouts", 2), call("query_workouts", 1)]),
                       "Read 3 workouts.")
    }

    func testReadSentenceSingularsAndNothingFound() {
        XCTAssertEqual(CoachReadSummary.sentence([call("query_recovery", 1)]), "Read 1 day of recovery.")
        XCTAssertEqual(CoachReadSummary.sentence([call("query_workouts", 0)]), "Read no workouts.")
        XCTAssertEqual(CoachReadSummary.sentence([call("query_sleep", nil)]), "Read sleep.")
    }

    func testReadSentenceCapsAtThreeAndSaysHowManyMore() {
        let sentence = CoachReadSummary.sentence([
            call("query_recovery", 30), call("query_sleep", 7), call("query_strain", 7), call("query_workouts", 2),
        ])
        XCTAssertEqual(sentence, "Read 30 days of recovery, 7 nights of sleep, 7 days of strain and 1 more.")
    }

    func testReadSentenceSaysWhatItDidAndWhatFailed() {
        XCTAssertEqual(CoachReadSummary.sentence([call("query_recovery", 1), call("save_workout_plan", nil)]),
                       "Read 1 day of recovery. Saved a workout plan.")
        XCTAssertEqual(CoachReadSummary.sentence([call("query_sleep", nil, failed: true)]), "Couldn’t read sleep.")
        XCTAssertEqual(CoachReadSummary.sentence([call("trigger_whoop_sync", nil, failed: true)]),
                       "Syncing Whoop failed.")
        XCTAssertNil(CoachReadSummary.sentence([]))
    }

    func testReadLinesAreCappedWithTheRemainder() {
        let calls = (0..<8).map { call("query_recovery", $0 + 1, ms: 400) }
        let built = CoachReadSummary.lines(calls)
        XCTAssertEqual(built.lines.count, 6)
        XCTAssertEqual(built.more, 2)
        XCTAssertEqual(built.lines[0], .init(figure: "1", unit: "day", label: "Recovery", note: "400ms"))
        XCTAssertEqual(built.lines[1].unit, "days")
    }

    func testReadDurationsAndRunningText() {
        XCTAssertEqual(CoachReadSummary.duration(400), "400ms")
        XCTAssertEqual(CoachReadSummary.duration(1_500), "1.5s")
        XCTAssertEqual(CoachReadSummary.duration(12_400), "12s")
        XCTAssertEqual(CoachReadSummary.duration(65_000), "1m 5s")
        XCTAssertEqual(CoachReadSummary.runningText("query_workouts"), "Reading workouts…")
        XCTAssertEqual(CoachReadSummary.runningText("trigger_whoop_sync"), "Syncing Whoop…")
    }

    func testChartLandformPieces() {
        XCTAssertEqual(CoachLandformData.samples([1, nil, 3]).map(\.day), [0, 2])
        let ends = CoachLandformData.ends(["Nov 24", "Dec 1", "Today"])
        XCTAssertEqual(ends.start, "Nov 24")
        XCTAssertEqual(ends.end, "Today")
        XCTAssertNil(CoachLandformData.ends(["Only"]).end)
    }

    // MARK: Plans guidance

    private func facts(strain: Double?, sleep: Double?, need: Double? = 8) -> TodayFacts {
        TodayFacts(score: 52, sleepHours: sleep, sleepNeedHours: need, strain: strain,
                   strainDay: day(2026, 12, 6), hardest: .since(day(2026, 3, 9)), hasBrief: true)
    }

    func testGuidanceAccountsForYesterdaysStrainAndSleepDebt() {
        // A 52 after a 17.2-strain day and 6.1 of a needed 8.4 hours of sleep.
        let tired = facts(strain: 17.2, sleep: 6.1, need: 8.4)
        let hero = PlansGuidance.hero(score: 52, band: .mid, facts: tired, context: context)
        XCTAssertEqual(hero.sentence, "Keep it easy.")
        XCTAssertEqual(hero.lead, "Moderate recovery.")
        XCTAssertEqual(hero.rest, "Sunday was your hardest day since Mar 9 and you slept 6.1 of a needed 8.4 hours.")
    }

    func testGuidanceStepsDownOneBandStepPerLoad() {
        let rested = facts(strain: 8, sleep: 8, need: 8)
        let hardDay = facts(strain: 16, sleep: 8, need: 8)
        let shortNight = facts(strain: 8, sleep: 5.5, need: 8)
        XCTAssertEqual(PlansGuidance.sentence(band: .mid, load: PlansGuidance.load(rested)), "A steady session is a good call.")
        XCTAssertEqual(PlansGuidance.sentence(band: .mid, load: PlansGuidance.load(hardDay)), "Keep it light today.")
        XCTAssertEqual(PlansGuidance.sentence(band: .mid, load: PlansGuidance.load(shortNight)), "Keep it light today.")
        XCTAssertEqual(PlansGuidance.sentence(band: .high, load: PlansGuidance.load(rested)), "Green light for a hard session.")
        XCTAssertEqual(PlansGuidance.sentence(band: .high, load: PlansGuidance.load(hardDay)),
                       "Recovered, so a steady session is a good call.")
        XCTAssertEqual(PlansGuidance.sentence(band: .low, load: PlansGuidance.load(rested)), "Keep it to mobility or rest.")
        XCTAssertEqual(PlansGuidance.sentence(band: .low, load: PlansGuidance.load(hardDay)), "Rest today.")
    }

    func testGuidanceWithoutFactsFallsBackToTheBand() {
        XCTAssertEqual(PlansGuidance.load(nil).flags, 0)
        let hero = PlansGuidance.hero(score: 52, band: .mid, facts: nil, context: context)
        XCTAssertEqual(hero.sentence, "A steady session is a good call.")
        XCTAssertEqual(hero.lead, "Moderate recovery.")
    }

    func testGuidanceSaysWhenThereIsNoReading() {
        let hero = PlansGuidance.hero(score: nil, band: nil, facts: nil, context: context)
        XCTAssertEqual(hero.sentence, "Plans follow your recovery.")
        XCTAssertEqual(hero.lead, "No reading yet.")
    }

    func testSleepWithoutANeedUsesSixHours() {
        XCTAssertEqual(PlansGuidance.load(facts(strain: nil, sleep: 5.5, need: nil)).sleep, .short)
        XCTAssertEqual(PlansGuidance.load(facts(strain: nil, sleep: 6.5, need: nil)).sleep, .enough)
        XCTAssertEqual(PlansGuidance.load(facts(strain: nil, sleep: nil)).sleep, .unknown)
    }

    // MARK: What a plan would build on

    private func buildContext() throws -> PlanBuildContext {
        let json = """
        {
          "weeks": [
            {"start": "2026-11-30", "is_current": true, "totals": {"run_distance_m": 8000}},
            {"start": "2026-11-23", "is_current": false, "totals": {"run_distance_m": 40233.6}}
          ],
          "run_distance_by_week": [
            {"start": "2026-10-26", "distance_m": 0},
            {"start": "2026-11-02", "distance_m": 16093.44},
            {"start": "2026-11-09", "distance_m": 24140.16},
            {"start": "2026-11-16", "distance_m": 32186.88},
            {"start": "2026-11-23", "distance_m": 40233.6},
            {"start": "2026-11-30", "distance_m": 8000}
          ],
          "records": {
            "longest_run": {"date": "2026-11-30", "distance_m": 16093.44},
            "biggest_run_week": {"start": "2026-11-23", "distance_m": 40233.6}
          }
        }
        """
        return try JSONDecoder().decode(PlanBuildContext.self, from: Data(json.utf8))
    }

    func testBuildOnRowsInMiles() throws {
        let rows = PlansBuildOn.rows(try buildContext(), miles: true, locale: us, calendar: calendar)
        XCTAssertEqual(rows.map(\.label), ["Running last week", "Longest run yet", "Building"])
        XCTAssertEqual(rows[0].figure, .value("25", unit: "mi"))
        XCTAssertEqual(rows[0].note, "Biggest running week this year")
        XCTAssertEqual(rows[1].figure, .value("10", unit: "mi"))
        XCTAssertEqual(rows[1].note, "Nov 30, 3.1 mi short of a half")
        XCTAssertEqual(rows[2].figure, .value("4", unit: "weeks"))
        XCTAssertEqual(rows[2].note, "10, 15, 20, 25 mi")
    }

    func testBuildOnRowsInKilometers() throws {
        let rows = PlansBuildOn.rows(try buildContext(), miles: false, locale: us, calendar: calendar)
        XCTAssertEqual(rows[0].figure, .value("40.2", unit: "km"))
    }

    func testBuildOnLeavesOutWhatItDoesNotHave() throws {
        var context = try buildContext()
        context.records.longestRun = nil
        context.runDistanceByWeek = []
        XCTAssertEqual(PlansBuildOn.rows(context, miles: true, locale: us, calendar: calendar).map(\.label),
                       ["Running last week"])
    }

    // MARK: A session's exercises

    func testSchemeSplitsTheFigureFromTheRest() {
        XCTAssertEqual(PlanScheme.split("5x5 @ 80%"), .init(figure: "5 × 5", unit: nil, rest: "@ 80%"))
        XCTAssertEqual(PlanScheme.split("3x12/leg"), .init(figure: "3 × 12", unit: nil, rest: "per leg"))
        XCTAssertEqual(PlanScheme.split("30 min"), .init(figure: "30", unit: "min", rest: nil))
        XCTAssertEqual(PlanScheme.split("4x8"), .init(figure: "4 × 8", unit: nil, rest: nil))
    }

    func testLongSchemesWrapToTheNote() {
        let words = "Until the heart rate settles"
        XCTAssertEqual(PlanScheme.split(words), .init(figure: nil, unit: nil, rest: words))
        let wide = "10-12x10-12 reps"
        XCTAssertNil(PlanScheme.split(wide).figure)
        XCTAssertEqual(PlanScheme.split(wide).rest, wide)
    }

    func testExerciseRowJoinsTheSchemeRemainderAndNote() {
        let exercise = WorkoutPlan.Exercise(name: "Back Squat", scheme: "5x5 @ 80%", note: "Reset between reps")
        let row = PlanScheme.row(exercise)
        XCTAssertEqual(row.figure, .value("5 × 5", unit: nil))
        XCTAssertEqual(row.label, "Back Squat")
        XCTAssertEqual(row.note, "@ 80%. Reset between reps")
        let bare = PlanScheme.row(.init(name: "Walk", scheme: "Easy", note: nil))
        XCTAssertEqual(bare.figure, .value(""))
        XCTAssertEqual(bare.note, "Easy")
    }

    func testSavedPlansSayWhoMadeThem() throws {
        let plan = try XCTUnwrap(PlansSample.plans.first)
        XCTAssertTrue(PlansPresentation.savedNote(plan).hasPrefix("By Coach"))
    }

    func testRecoveryLandformIsOneReadingPerDay() throws {
        let week = (1...7).map { PlanRecovery.Day(date: "2026-12-0\($0)", recoveryScore: Double(40 + $0 * 4)) }
        let built = try XCTUnwrap(PlansLandform.samples(week: week, today: "2026-12-07", context: context))
        XCTAssertEqual(built.days, 7)
        XCTAssertEqual(built.samples.map(\.day), Array(0..<7))
        XCTAssertEqual(built.end, "Today")
        XCTAssertEqual(built.labels, ["Tue", "Wed", "Thu", "Fri", "Sat", "Sun", "Today"])
        XCTAssertNil(PlansLandform.samples(week: Array(week.prefix(2)), today: nil, context: context),
                     "two readings are not a landform")
    }

    // MARK: Distance unit

    func testUnsetUnitFollowsTheLocale() {
        XCTAssertEqual(DistanceUnitPreference.localeDefault(us), .miles)
        XCTAssertEqual(DistanceUnitPreference.localeDefault(Locale(identifier: "en_GB")), .kilometers)
        XCTAssertEqual(DistanceUnitPreference.localeDefault(Locale(identifier: "de_DE")), .kilometers)
        // The server says "km" for an unset unit; the app reads that as unset.
        XCTAssertEqual(DistanceUnitPreference.effective(serverValue: "km", isSet: false, locale: us), .miles)
        XCTAssertEqual(DistanceUnitPreference.effective(serverValue: "km", isSet: false, locale: Locale(identifier: "de_DE")), .kilometers)
    }

    func testASavedUnitWinsOverTheLocale() {
        XCTAssertEqual(DistanceUnitPreference.effective(serverValue: "km", isSet: true, locale: us), .kilometers)
        XCTAssertEqual(DistanceUnitPreference.effective(serverValue: "mi", isSet: true, locale: Locale(identifier: "de_DE")), .miles)
    }

    func testAnOlderServerWithoutTheFlagIsTakenAsSaved() {
        XCTAssertEqual(DistanceUnitPreference.effective(serverValue: "mi", isSet: nil, locale: Locale(identifier: "de_DE")), .miles)
        XCTAssertEqual(DistanceUnitPreference.effective(serverValue: nil, isSet: nil, locale: us), .miles)
    }

    func testTheLastKnownUnitIsRememberedOnTheDevice() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "coach.tests.distance-unit"))
        defaults.removePersistentDomain(forName: "coach.tests.distance-unit")
        XCTAssertEqual(DistanceUnitPreference.current(defaults: defaults, locale: us), .miles)
        DistanceUnitPreference.remember(.kilometers, defaults: defaults)
        XCTAssertEqual(DistanceUnitPreference.current(defaults: defaults, locale: us), .kilometers)
        XCTAssertFalse(DistanceUnitPreference.usesMiles(defaults: defaults, locale: us))
        defaults.removePersistentDomain(forName: "coach.tests.distance-unit")
    }

    func testSettingsDecodeWhetherAUnitWasSaved() throws {
        let unset = try JSONDecoder().decode(InstructionSettings.self,
            from: Data(#"{"system_prompt":"","distance_unit":"km","distance_unit_set":false}"#.utf8))
        XCTAssertEqual(unset.distanceUnitSet, false)
        let older = try JSONDecoder().decode(InstructionSettings.self, from: Data(#"{"system_prompt":""}"#.utf8))
        XCTAssertNil(older.distanceUnitSet)
    }

    // MARK: Settings

    func testConnectionLabels() {
        XCTAssertEqual(SettingsFormat.connectionLabel(.connected), "Connected")
        XCTAssertEqual(SettingsFormat.connectionLabel(.needsReconnect), "Reconnect needed")
        XCTAssertEqual(SettingsFormat.connectionLabel(.disconnected), "Not connected")
        XCTAssertEqual(SettingsFormat.connectionLabel(nil), "")
    }

    // MARK: Conversation layout

    private let portrait = PaneGeometry.resolve(size: CGSize(width: 662, height: 941), band: 451 ... 491, isRegular: true)
    private let landscape = PaneGeometry.resolve(size: CGSize(width: 867, height: 670), hinge: 455 ... 495, isRegular: true)
    private let folded = PaneGeometry.resolve(size: CGSize(width: 386, height: 667), isRegular: false)

    private func message(_ id: Int, _ role: ChatMessage.Role, _ content: String,
                         status: ChatMessage.Status = .complete) -> ChatView.ChatRow {
        .persisted(ChatMessage(id: id, role: role, content: content, createdAt: day(2026, 12, 7), status: status))
    }

    func testGreetingFollowsTheTimeOfDayAndTheFirstName() {
        XCTAssertEqual(ChatGreeting.line(hour: 5, firstName: "George"), "Morning, George.")
        XCTAssertEqual(ChatGreeting.line(hour: 11, firstName: "George"), "Morning, George.")
        XCTAssertEqual(ChatGreeting.line(hour: 12, firstName: "George"), "Afternoon, George.")
        XCTAssertEqual(ChatGreeting.line(hour: 17, firstName: "George"), "Evening, George.")
        XCTAssertEqual(ChatGreeting.line(hour: 22, firstName: "George"), "Up late, George?")
        XCTAssertEqual(ChatGreeting.line(hour: 4, firstName: "George"), "Up late, George?")
        XCTAssertEqual(ChatGreeting.line(hour: 9, firstName: "  Mary Ann  "), "Morning, Mary.", "the first word only")
    }

    func testGreetingWithoutANameNeverLeavesAHole() {
        XCTAssertEqual(ChatGreeting.line(hour: 8, firstName: nil), "Good morning.")
        XCTAssertEqual(ChatGreeting.line(hour: 14, firstName: ""), "Good afternoon.")
        XCTAssertEqual(ChatGreeting.line(hour: 19, firstName: "   "), "Good evening.")
        XCTAssertEqual(ChatGreeting.line(hour: 1, firstName: nil), "Up late?")
        let nine = calendar.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 9))!
        XCTAssertEqual(ChatGreeting.line(at: nine, calendar: calendar, firstName: "George"), "Morning, George.")
    }

    func testGreetingSitsJustAboveTheMiddleOfTheSpaceOverTheComposer() {
        let center = ChatGreetingLayout.centerY(height: 600, block: 90)
        XCTAssertEqual(center, 300 - 600 * ChatGreetingLayout.opticalLift)
        XCTAssertLessThan(center, 300, "optically centered: a little above the true middle")
        XCTAssertEqual(ChatGreetingLayout.centerY(height: 60, block: 90), 45, "never off the top of a short space")
    }

    func testPortraitGreetingKeepsOffTheFold() {
        let band: ClosedRange<CGFloat> = 451 ... 491
        let block: CGFloat = 90
        let center = ChatGreetingLayout.centerY(height: 900, block: block, band: band)
        XCTAssertEqual(center + block / 2, band.lowerBound - ChatGreetingLayout.bandClearance,
                       "moved up onto the upper page")
        let clear = ChatGreetingLayout.centerY(height: 400, block: block, band: band)
        XCTAssertEqual(clear, 200 - 400 * ChatGreetingLayout.opticalLift, "already clear of the band: left alone")
    }

    func testConversationKeepsToTheRightPageWhenItHasTheWholePane() throws {
        let page = try XCTUnwrap(landscape.rightPage)
        let hinge: ClosedRange<CGFloat> = 455 ... 495
        let edges = CoachInsets.chat(pane: landscape)
        // Beside the list the column already starts after the fold.
        XCTAssertEqual(ChatLayoutRules.columnStart(hinge: hinge, width: 372), 0)
        // Alone it is given the whole pane, so it starts where the hinge ends
        // and its text is on the right page, exactly as beside the list.
        let start = ChatLayoutRules.columnStart(hinge: hinge, width: 867)
        XCTAssertEqual(start, 495)
        XCTAssertEqual(start + edges.leading, page.lowerBound)
        XCTAssertLessThanOrEqual(867 - edges.trailing, page.upperBound)
        // No hinge (folded, iPad, held portrait): nothing to keep clear of.
        XCTAssertEqual(ChatLayoutRules.columnStart(hinge: nil, width: 386), 0)
        XCTAssertEqual(ChatLayoutRules.columnStart(hinge: nil, width: 1024), 0)
    }

    func testOneReadingColumnForTextChartsAndComposer() {
        XCTAssertEqual(ChatLayoutRules.readingColumn,
                       ChatLayoutRules.readingMeasure + 2 * CoachInsets.fallback.leading,
                       "the composer's edges are the text's edges")
        XCTAssertLessThanOrEqual(ChatLayoutRules.readingMeasure, 672, "inside the system's readable width")
    }

    func testComposerControlsShareTheFirstLinesCenter() {
        // At the default size a 17 pt line is about 20.3 pt tall: the row is a 44 pt target.
        XCTAssertEqual(ChatComposerRules.rowHeight(lineHeight: 20.29), 44)
        // At a large text size the row grows with the line, so the centers still agree.
        XCTAssertEqual(ChatComposerRules.rowHeight(lineHeight: 40.2), 41 + 2 * ChatComposerRules.fieldPadding)
        for lineHeight: CGFloat in [18, 20.29, 28, 40.2, 63.5] {
            let row = ChatComposerRules.rowHeight(lineHeight: lineHeight)
            XCTAssertGreaterThanOrEqual(row, ChatComposerRules.controlHeight)
            XCTAssertGreaterThanOrEqual(row, lineHeight + 2 * ChatComposerRules.fieldPadding)
        }
    }

    func testModelButtonShowsOneStatusGlyph() {
        XCTAssertEqual(CoachModelPickerStatus.resolve(hasProblem: false, disabled: false, compact: false), .chevron)
        XCTAssertEqual(CoachModelPickerStatus.resolve(hasProblem: false, disabled: true, compact: false), .none)
        XCTAssertEqual(CoachModelPickerStatus.resolve(hasProblem: false, disabled: false, compact: true), .none)
        XCTAssertEqual(CoachModelPickerStatus.resolve(hasProblem: true, disabled: false, compact: false), .warning)
        XCTAssertEqual(CoachModelPickerStatus.resolve(hasProblem: true, disabled: true, compact: true), .warning,
                       "a provider that can't answer is always said")
    }

    func testThinkingCueOnlyForAnOwedReplyWithNothingShowingIt() {
        let waiting = [message(1, .user, "Why?"), message(2, .assistant, "Sleep."), message(3, .user, "And?")]
        XCTAssertTrue(ChatThinkingCue.isNeeded(rows: waiting, awaitingReply: true))
        XCTAssertFalse(ChatThinkingCue.isNeeded(rows: waiting, awaitingReply: false))
        XCTAssertFalse(ChatThinkingCue.isNeeded(rows: waiting + [.typing], awaitingReply: true))
    }

    func testPortraitSplitsColumnsOnlyForAShortFinishedAnswer() {
        let question = message(1, .user, "Why is my recovery 52% today?")
        XCTAssertTrue(ChatTurnLayout.splitsColumns([question, message(2, .assistant, "Mostly the night. You slept 6.1 hours.")]))
        let long = """
        Your recovery is **52%**. Two things explain it:

        - Yesterday’s strain was 17.2.
        - You slept 6.1 of the 8.4 hours you needed.

        Keep today easy.
        """
        XCTAssertFalse(ChatTurnLayout.splitsColumns([question, message(2, .assistant, long)]), "more than four lines")
        XCTAssertFalse(ChatTurnLayout.splitsColumns([question, message(2, .assistant, String(repeating: "word ", count: 50))]),
                       "more than 220 characters")
        XCTAssertFalse(ChatTurnLayout.splitsColumns([question]), "an unanswered question is one column")
        XCTAssertFalse(ChatTurnLayout.splitsColumns([question, .typing]))
        XCTAssertFalse(ChatTurnLayout.splitsColumns([question, .streaming(id: UUID(), content: "Mostly")]))
    }

    func testInlineChartClearsThePortraitFold() {
        let band: ClosedRange<CGFloat> = 451 ... 491
        XCTAssertEqual(FoldClearanceRules.clearance(top: 393, height: 130, band: band), 114, "moves to 507, the lower page")
        XCTAssertEqual(FoldClearanceRules.clearance(top: 460, height: 130, band: band), 47)
        XCTAssertEqual(FoldClearanceRules.clearance(top: 200, height: 130, band: band), 0, "above the fold")
        XCTAssertEqual(FoldClearanceRules.clearance(top: 321, height: 130, band: band), 0, "ends at the band")
        XCTAssertEqual(FoldClearanceRules.clearance(top: 507, height: 130, band: band), 0, "below the fold")
        XCTAssertEqual(FoldClearanceRules.clearance(top: 400, height: 0, band: band), 0, "not measured yet")
    }

    // MARK: Thread list

    func testThreadListTextEdgesFollowThePaneAndStopBeforeTheFold() {
        let hinge: ClosedRange<CGFloat> = 455 ... 495
        XCTAssertEqual(ThreadListEdges.resolve(pose: .landscape, width: 495, hinge: hinge),
                       ThreadListEdges(leading: 32, trailing: 64), "text runs 32…431 on the left page")
        XCTAssertEqual(ThreadListEdges.resolve(pose: .landscape, width: 360, hinge: hinge),
                       ThreadListEdges(leading: 32, trailing: 24), "a sidebar that ends before the fold needs no extra inset")
        XCTAssertEqual(ThreadListEdges.resolve(pose: .portrait, width: 300, hinge: nil),
                       ThreadListEdges(leading: 24, trailing: 24))
        XCTAssertEqual(ThreadListEdges.resolve(pose: nil, width: 330, hinge: nil),
                       ThreadListEdges(leading: 24, trailing: 24), "the drawer")
    }
}
