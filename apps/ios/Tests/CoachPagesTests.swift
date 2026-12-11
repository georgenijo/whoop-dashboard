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
        XCTAssertEqual(built.lines[0], .init(figure: "1", unit: "day", label: "Recovery", note: nil),
                       "a call's time is not on its line")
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
        XCTAssertEqual(hero.sentence, "No reading yet today.")
        XCTAssertFalse(hero.sentence.hasPrefix("Plans"), "The page is titled Plans; the sentence does not start with it again")
        XCTAssertEqual(hero.lead, "Guidance follows your recovery.")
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
        XCTAssertEqual(rows[0].figure, .value("25.0", unit: "mi"), "A week reads to one decimal, as on Activity")
        XCTAssertEqual(rows[0].note, "Biggest running week this year")
        XCTAssertEqual(rows[1].figure, .value("10.00", unit: "mi"), "A single run reads to two, as on Year and its own page")
        XCTAssertEqual(rows[1].note, "Nov 30, 3.1 mi short of a half")
        XCTAssertEqual(rows[2].figure, .value("4", unit: "weeks"))
        XCTAssertEqual(rows[2].note, "From 10 up to 25 mi a week", "A sentence, not a list of figures")
    }

    func testTheWeeklyBuildReadsAsASentence() {
        let text: (Double) -> String = { self.context.number($0, fractionDigits: 0...1) }
        XCTAssertEqual(PlansBuildOn.buildNote([8.3, 29, 41.3, 19.6, 4.1], rising: false, unit: "mi", text: text),
                       "Between 4.1 and 41.3 mi a week")
        XCTAssertEqual(PlansBuildOn.buildNote([10, 15, 20], rising: true, unit: "km", text: text), "From 10 up to 20 km a week")
        XCTAssertEqual(PlansBuildOn.buildNote([12, 12], rising: true, unit: "mi", text: text), "12 mi every week")
        XCTAssertNil(PlansBuildOn.buildNote([], rising: true, unit: "mi", text: text))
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

    // MARK: A plan's week

    private func planDay(_ name: String, _ intensity: WorkoutPlan.Intensity, focus: String? = nil,
                         exercises: Int = 1) -> WorkoutPlan.Day {
        WorkoutPlan.Day(name: name, focus: focus, intensity: intensity,
                        exercises: (0..<exercises).map { _ in .init(name: "Run", scheme: "30 min", note: nil) })
    }

    func testDayNamesGiveTheirWeekdayToTheMargin() {
        let tuesday = PlansPresentation.dayTitle("Tuesday – Easy + Strength")
        XCTAssertEqual(tuesday.weekday, "Tuesday")
        XCTAssertEqual(tuesday.shortWeekday, "Tue")
        XCTAssertEqual(tuesday.weekdayNumber, 3)
        XCTAssertEqual(tuesday.label, "Easy + Strength")
        XCTAssertNil(tuesday.date)

        let dated = PlansPresentation.dayTitle("Thu Dec 10 – Controlled Tempo")
        XCTAssertEqual(dated.weekday, "Thursday")
        XCTAssertEqual(dated.date, "Dec 10")
        XCTAssertEqual(dated.month, 12)
        XCTAssertEqual(dated.dayOfMonth, 10)
        XCTAssertEqual(dated.label, "Controlled Tempo")

        XCTAssertEqual(PlansPresentation.dayTitle("Thurs: Intervals").weekday, "Thursday")
        XCTAssertEqual(PlansPresentation.dayTitle("Saturday - Rest / Shakeout").label, "Rest / Shakeout")
        XCTAssertEqual(PlansPresentation.dayTitle("Monday").label, "")
        XCTAssertNil(PlansPresentation.dayTitle("Monster sets").weekday, "Not every word that starts with Mon is Monday")
        XCTAssertNil(PlansPresentation.dayTitle("Sunrise run").weekday)
        XCTAssertEqual(PlansPresentation.dayTitle("Upper strength").label, "Upper strength")
    }

    func testADayIsCalledByItsNameAndItsEffortIsSaidOnce() {
        XCTAssertEqual(PlansPresentation.dayLabel(planDay("Monday", .rest, exercises: 0)), "Rest",
                       "A day named only for its weekday is called by its effort")
        XCTAssertEqual(PlansPresentation.dayLabel(planDay("Monday", .hard, focus: "lower body")), "Lower body")
        XCTAssertNil(PlansPresentation.dayEffort(planDay("Thursday – Easy", .reduced)), "Not \"Easy Easy\"")
        XCTAssertNil(PlansPresentation.dayEffort(planDay("Tuesday – Easy + Strength", .reduced)))
        XCTAssertNil(PlansPresentation.dayEffort(planDay("Monday – Rest", .rest)))
        XCTAssertEqual(PlansPresentation.dayEffort(planDay("Wednesday – Quality", .hard)), "Hard")
        XCTAssertEqual(PlansPresentation.dayEffort(planDay("Friday – Long Run", .moderate)), "Moderate")
        XCTAssertEqual(PlansPresentation.dayEffort(planDay("Upper body", .reduced)), "Easy", "Reduced reads as easy")
        XCTAssertEqual(PlansPresentation.dayEffort(planDay("Easygoing spin", .reduced)), "Easy",
                       "A word inside another word does not count as saying it")
    }

    func testASessionsPageSaysItsDayAndEffort() {
        XCTAssertEqual(PlansPresentation.daySubtitle(planDay("Wednesday – Quality", .hard)), "Wednesday, hard effort")
        XCTAssertEqual(PlansPresentation.daySubtitle(planDay("Tuesday – Easy + Strength", .reduced)), "Tuesday")
        XCTAssertEqual(PlansPresentation.daySubtitle(planDay("Saturday – Rest / Shakeout", .rest)), "Saturday")
        XCTAssertEqual(PlansPresentation.daySubtitle(planDay("Thu Dec 10 – Tempo", .moderate)),
                       "Thursday, Dec 10, moderate effort")
        XCTAssertEqual(PlansPresentation.daySubtitle(planDay("Mobility", .rest)), "Rest day")
        XCTAssertEqual(PlansPresentation.daySubtitle(planDay("Push", .hard)), "Hard effort")
    }

    private func weekPlan(_ names: [String], active: Bool = true) throws -> WorkoutPlan {
        let days = names.map { #"{"name":"\#($0)","intensity":"moderate","exercises":[]}"# }.joined(separator: ",")
        let json = """
        {"id":1,"title":"Week","tag":null,"description":null,"created_by":"coach","is_active":\(active),
         "plan":{"days":[\(days)],"why":null},"recovery_context":null,
         "created_at":"2026-12-01T08:00:00.000Z","updated_at":"2026-12-01T08:00:00.000Z"}
        """
        return try JSONDecoder().decode(WorkoutPlan.self, from: Data(json.utf8))
    }

    func testTodayIsTheDayNamedForTodaysWeekdayOnTheActivePlan() throws {
        let thursday = day(2026, 12, 10)
        let week = try weekPlan(["Monday – Rest", "Wednesday – Quality", "Thursday – Easy"])
        XCTAssertEqual(PlansPresentation.todayIndex(week, now: thursday, calendar: calendar), 2)
        XCTAssertNil(PlansPresentation.todayIndex(try weekPlan(["Thursday – Easy"], active: false), now: thursday,
                                                  calendar: calendar), "Only the plan being followed has a today")
        let dated = try weekPlan(["Thu Dec 10 – Tempo", "Fri Dec 11 – Easy"])
        XCTAssertEqual(PlansPresentation.todayIndex(dated, now: thursday, calendar: calendar), 0)
        XCTAssertNil(PlansPresentation.todayIndex(dated, now: day(2026, 12, 17), calendar: calendar),
                     "A dated day is today only on its date")
        XCTAssertNil(PlansPresentation.todayIndex(try weekPlan(["Thursday – Easy", "Thursday – Strength"]),
                                                  now: thursday, calendar: calendar), "Two Thursdays: no guess")
    }

    func testAnExerciseReadsAsItsNameAndAmount() {
        XCTAssertEqual(PlansPresentation.amount("1 × 3 mi"), "3 mi", "One set reads as its amount")
        XCTAssertEqual(PlansPresentation.amount("2x10-12"), "2 × 10–12")
        XCTAssertEqual(PlansPresentation.amount("1 × 20-30 min"), "20–30 min")
        XCTAssertEqual(PlansPresentation.amount("12 × 400m"), "12 × 400m", "12 sets is not one set")
        XCTAssertEqual(PlansPresentation.amount("1 game"), "1 game")
        XCTAssertEqual(PlansPresentation.amount("last 2-5 mi @ 10:00-10:30/mi"), "Last 2–5 mi @ 10:00–10:30/mi")
        XCTAssertNil(PlansPresentation.amount("  "))

        let strength = PlansPresentation.exerciseParts(.init(
            name: "Runner strength: split squats, single-leg RDL, calf raises, plank",
            scheme: "2 × 10-12", note: "bodyweight or light; 20 min"))
        XCTAssertEqual(strength.label, "Runner strength")
        XCTAssertEqual(strength.detail, "Split squats, single-leg RDL, calf raises, plank")
        XCTAssertEqual(strength.amount, "2 × 10–12")
        XCTAssertTrue(strength.amountTrails)
        XCTAssertEqual(strength.note, "Bodyweight or light; 20 min")

        let long = PlansPresentation.exerciseParts(.init(name: "Intervals", scheme: "3 × 10 min OR 5 × 1 mi", note: nil))
        XCTAssertFalse(long.amountTrails, "A long amount takes a line of its own")
        XCTAssertNil(long.detail)
        XCTAssertNil(long.note)
        XCTAssertEqual(PlansPresentation.exerciseParts(.init(name: "Pace 10:00/mi run", scheme: "3 mi", note: nil)).label,
                       "Pace 10:00/mi run", "A colon inside a time is not a heading")
    }

    func testSavedPlansSayWhoMadeThem() throws {
        let plan = try XCTUnwrap(PlansSample.plans.first)
        XCTAssertTrue(PlansPresentation.savedNote(plan).hasPrefix("By Coach"))
        XCTAssertEqual(PlansPresentation.wrappingByPart("By Coach, active, updated Dec 4"),
                       "By\u{00A0}Coach, active, updated\u{00A0}Dec\u{00A0}4", "A note wraps after a comma only")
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

    func testGreetingCentersBetweenTheBarAndTheComposer() {
        // An ordinary iPhone: 110 pt of status and navigation bar, and the
        // composer at 733. The view is laid out inside the safe area, so the
        // space it centers in is what lies between them.
        let space: CGFloat = 733 - 110
        let center = ChatGreetingLayout.centerY(height: space, block: 84)
        let above = center - 42
        let below = space - center - 42
        XCTAssertEqual(above / (above + below), 0.5 - ChatGreetingLayout.opticalLift * space / (above + below),
                       accuracy: 0.001)
        XCTAssertLessThan(below - above, 2 * ChatGreetingLayout.opticalLift * space + 0.5, "only the optical lift apart")
    }

    func testGreetingSitsJustAboveTheMiddleOfTheSpaceOverTheComposer() {
        let center = ChatGreetingLayout.centerY(height: 600, block: 90)
        XCTAssertEqual(center, 300 - 600 * ChatGreetingLayout.opticalLift)
        XCTAssertLessThan(center, 300, "optically centered: a little above the true middle")
        XCTAssertEqual(ChatGreetingLayout.centerY(height: 60, block: 90), 45, "never off the top of a short space")
    }

    func testPortraitGreetingSitsOnThePageThatHoldsTheComposer() {
        let band: ClosedRange<CGFloat> = 349 ... 389
        let block: CGFloat = 88
        let lowerTop = band.upperBound + ChatGreetingLayout.bandClearance
        let center = ChatGreetingLayout.centerY(height: 700, block: block, band: band)
        XCTAssertEqual(center, lowerTop + (700 - lowerTop) * (0.5 - ChatGreetingLayout.opticalLift), accuracy: 0.001,
                       "optically centered on the lower page")
        XCTAssertGreaterThanOrEqual(center - block / 2, lowerTop, "clear of the fold")

        // The keyboard leaves the lower page no room: the upper page.
        let upperBottom = band.lowerBound - ChatGreetingLayout.bandClearance
        let raised = ChatGreetingLayout.centerY(height: 440, block: block, band: band)
        XCTAssertEqual(raised, upperBottom * (0.5 - ChatGreetingLayout.opticalLift), accuracy: 0.001)
        XCTAssertLessThanOrEqual(raised + block / 2, upperBottom)

        // A band outside the space is no band.
        XCTAssertEqual(ChatGreetingLayout.centerY(height: 300, block: block, band: band),
                       ChatGreetingLayout.centerY(height: 300, block: block))
    }

    func testNoticeSentenceKeepsToItsShareOfTheConversation() {
        XCTAssertEqual(ChatLayoutRules.noticeTextHeight(content: 40, pane: 678), 40, "a short notice is as tall as it needs")
        XCTAssertEqual(ChatLayoutRules.noticeTextHeight(content: 400, pane: 678), 203, "a long one scrolls inside its share")
        XCTAssertEqual(ChatLayoutRules.noticeTextHeight(content: 400, pane: 0), 400, "not measured yet: left alone")
    }

    func testConversationIsCenteredInItsPaneNotHeldPastTheFold() {
        // Like Claude's app: the column and composer centre in the space
        // beside the list, whatever that space holds of the fold.
        let edges = CoachInsets.chat(pane: landscape)
        XCTAssertEqual(edges.leading, edges.trailing)
    }

    func testNoticeActionsWrapInsteadOfSqueezing() {
        // Two short actions share a line.
        XCTAssertEqual(ChatNoticeActionsLayout.lines(widths: [50, 60], available: 290, spacing: 20), [[0, 1]])
        // Five actions fill a line, then start the next.
        XCTAssertEqual(ChatNoticeActionsLayout.lines(widths: [40, 110, 120, 150, 60], available: 290, spacing: 20),
                       [[0, 1], [2, 3], [4]])
        // At the largest text each title has a line to itself, even one wider than the notice.
        XCTAssertEqual(ChatNoticeActionsLayout.lines(widths: [260, 290, 150], available: 290, spacing: 20),
                       [[0], [1], [2]])
        XCTAssertEqual(ChatNoticeActionsLayout.lines(widths: [], available: 290, spacing: 20), [])
    }

    func testComposerGivesALongDraftTheWholeWidth() {
        let fits = ChatComposerRules.stacks(text: "Run?", lineWidth: 40, available: 172, accessibilitySize: false)
        XCTAssertFalse(fits, "a short draft shares the row with the controls")
        XCTAssertFalse(ChatComposerRules.stacks(text: "", lineWidth: 0, available: 172, accessibilitySize: false))
        XCTAssertTrue(ChatComposerRules.stacks(text: "Should I run tomorrow?", lineWidth: 180, available: 172,
                                               accessibilitySize: false))
        XCTAssertTrue(ChatComposerRules.stacks(text: "Should I run", lineWidth: 172 - ChatComposerRules.wrapSlack + 1,
                                               available: 172, accessibilitySize: false),
                      "it changes shape just before the field would wrap")
        XCTAssertTrue(ChatComposerRules.stacks(text: "One\ntwo", lineWidth: 30, available: 172, accessibilitySize: false))
        XCTAssertTrue(ChatComposerRules.stacks(text: "", lineWidth: 0, available: 172, accessibilitySize: true),
                      "at accessibility sizes the placeholder has the whole width too")
        XCTAssertFalse(ChatComposerRules.stacks(text: "Run?", lineWidth: 40, available: 0, accessibilitySize: false),
                       "not before the composer has been measured")
        // The folded display: 334 of glass leaves 184 for the draft beside a 44 pt model button.
        XCTAssertEqual(ChatComposerRules.fieldWidth(composer: 334, modelButton: 44), 184)
        XCTAssertEqual(ChatComposerRules.fieldWidth(composer: 334, modelButton: 30), 184, "the button is a 44 pt target")
    }

    func testCoachMarkIsTheIconsLetterWithFlatEnds() {
        let path = CoachMarkShape().path(in: CGRect(x: 0, y: 0, width: 100, height: 100))
        // An upright oval, 84 wide, centered: its left edge is at 8.
        XCTAssertEqual(path.boundingRect.height, 100, accuracy: 0.5)
        XCTAssertEqual(path.boundingRect.minX, 50 - 100 * CoachMarkShape.aspect / 2, accuracy: 0.5)
        // Ink in the stroke, none in the bowl or in the opening on the right.
        XCTAssertTrue(path.contains(CGPoint(x: 12, y: 50)))
        XCTAssertFalse(path.contains(CGPoint(x: 50, y: 50)))
        XCTAssertFalse(path.contains(CGPoint(x: 88, y: 50)), "open on the right")
        // The ends are cut level: the same x is ink just above the cut and
        // clear just below it, top and bottom alike.
        let cut = 50 - 100 * CoachMarkShape.opening / 2
        XCTAssertTrue(path.contains(CGPoint(x: 82, y: cut - 2)))
        XCTAssertFalse(path.contains(CGPoint(x: 82, y: cut + 2)))
        XCTAssertTrue(path.contains(CGPoint(x: 82, y: 100 - cut + 2)))
        XCTAssertFalse(path.contains(CGPoint(x: 82, y: 100 - cut - 2)))
    }

    func testOneReadingColumnForTextChartsAndComposer() {
        XCTAssertEqual(ChatLayoutRules.readingColumn,
                       ChatLayoutRules.readingMeasure + 2 * CoachInsets.fallback.leading,
                       "the composer's edges are the text's edges")
        XCTAssertLessThanOrEqual(ChatLayoutRules.readingMeasure, 672, "inside the system's readable width")
    }

    func testComposerControlsShareTheFirstLinesCenter() {
        // At the default size a 17 pt line is about 20.3 pt tall: a 42 pt
        // row, so a 48 pt pill.
        XCTAssertEqual(ChatComposerRules.rowHeight(lineHeight: 20.29), 42)
        // At a large text size the row grows with the line, so the centers still agree.
        XCTAssertEqual(ChatComposerRules.rowHeight(lineHeight: 40.2), 41 + 2 * ChatComposerRules.fieldPadding)
        for lineHeight: CGFloat in [18, 20.29, 28, 40.2, 63.5] {
            let row = ChatComposerRules.rowHeight(lineHeight: lineHeight)
            XCTAssertGreaterThanOrEqual(row, ChatComposerRules.rowMinimum)
            XCTAssertGreaterThanOrEqual(row, lineHeight + 2 * ChatComposerRules.fieldPadding)
        }
    }

    func testModelButtonKeepsItsChevronUnlessBusyOrCompact() {
        XCTAssertTrue(CoachModelPickerStatus.showsChevron(disabled: false, compact: false))
        XCTAssertFalse(CoachModelPickerStatus.showsChevron(disabled: true, compact: false))
        XCTAssertFalse(CoachModelPickerStatus.showsChevron(disabled: false, compact: true))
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
                       ThreadListEdges(leading: 32, trailing: 64, fold: 40, top: 28), "text runs 32…431 on the left page")
        XCTAssertEqual(ThreadListEdges.resolve(pose: .landscape, width: 360, hinge: hinge),
                       ThreadListEdges(leading: 32, trailing: 24, top: 28), "a sidebar that ends before the fold needs no extra inset")
        XCTAssertEqual(ThreadListEdges.resolve(pose: .portrait, width: 300, hinge: nil),
                       ThreadListEdges(leading: 24, trailing: 24))
        XCTAssertEqual(ThreadListEdges.resolve(pose: nil, width: 330, hinge: nil),
                       ThreadListEdges(leading: 24, trailing: 24), "the drawer")
    }
}
