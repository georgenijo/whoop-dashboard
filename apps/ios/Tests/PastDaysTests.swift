import XCTest
@testable import Coach

/// Past days on Today and Fuel: the title rule, stepping, the swipe, the server's
/// day and what Today says about it, and the calendar grid. Synthetic data only.
final class PastDaysTests: XCTestCase {
    private let en = Locale(identifier: "en_US")
    private let today = CalendarDay(year: 2026, month: 12, day: 11)   // a Friday

    private var utc: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    private var context: TodayCopyContext { TodayCopyContext(locale: en, calendar: utc) }

    private func day(_ key: String) -> CalendarDay { CalendarDay(key: key)! }

    // MARK: The title and the line under it

    private func lines(_ key: String) -> DayTitle.Lines {
        DayTitle.lines(for: day(key), today: today, locale: en)
    }

    func testTodayAndYesterdayCarryTheFullDate() {
        XCTAssertEqual(lines("2026-12-11"), DayTitle.Lines(title: "Today", short: "Today", dateLine: "Friday, December 11"))
        XCTAssertEqual(lines("2026-12-10"), DayTitle.Lines(title: "Yesterday", short: "Yesterday", dateLine: "Thursday, December 10"))
    }

    func testTwoToSixDaysBackIsAWeekdayOverTheDate() {
        XCTAssertEqual(lines("2026-12-09").title, "Wednesday")
        XCTAssertEqual(lines("2026-12-09").dateLine, "December 9")
        XCTAssertEqual(lines("2026-12-05").title, "Saturday")
        XCTAssertEqual(lines("2026-12-05").dateLine, "December 5")
    }

    func testSevenDaysBackAndFurtherIsTheDateOverTheWeekday() {
        XCTAssertEqual(lines("2026-12-04"), DayTitle.Lines(title: "December 4", short: "Dec 4", dateLine: "Friday"))
        XCTAssertEqual(lines("2026-11-24").title, "November 24")
        XCTAssertEqual(lines("2026-11-24").dateLine, "Tuesday")
    }

    func testAnotherYearNamesTheYear() {
        let l = lines("2025-12-28")
        XCTAssertEqual(l.title, "December 28, 2025")
        XCTAssertEqual(l.short, "Dec 28, 2025")
        XCTAssertEqual(l.dateLine, "Sunday")
    }

    func testTheTitleRuleHoldsAcrossAYearEnd() {
        let new = CalendarDay(year: 2027, month: 1, day: 2)
        XCTAssertEqual(DayTitle.lines(for: day("2026-12-31"), today: new, locale: en).title, "Thursday")
        XCTAssertEqual(DayTitle.lines(for: day("2026-12-20"), today: new, locale: en).title, "December 20, 2026")
    }

    func testFuelsDateLineIsTheFullDateWithTheYearOnlyWhenItIsNotThisOne() {
        XCTAssertEqual(DayTitle.fullDate(day("2026-12-06"), today: today, locale: en), "Sunday, December 6")
        XCTAssertEqual(DayTitle.fullDate(day("2025-12-28"), today: today, locale: en), "Sunday, December 28, 2025")
    }

    // MARK: Stepping

    func testPreviousStopsAtTheFirstDayWithData() {
        let first = day("2026-11-01")
        XCTAssertEqual(DayStepping.previous(of: day("2026-11-02"), first: first), first)
        XCTAssertNil(DayStepping.previous(of: first, first: first))
        XCTAssertFalse(DayStepping.canGoBack(from: first, first: first))
        XCTAssertTrue(DayStepping.canGoBack(from: day("2026-11-02"), first: first))
    }

    func testPreviousIsOpenUntilTheCalendarArrives() {
        XCTAssertEqual(DayStepping.previous(of: today, first: nil), day("2026-12-10"))
    }

    func testNextNeverPassesToday() {
        XCTAssertEqual(DayStepping.next(of: day("2026-12-10"), today: today), today)
        XCTAssertNil(DayStepping.next(of: today, today: today))
        XCTAssertNil(DayStepping.next(of: day("2026-12-12"), today: today))
    }

    func testTodayIsKeptAsNoSelection() {
        XCTAssertNil(DayStepping.selection(today, today: today))
        XCTAssertNil(DayStepping.selection(day("2026-12-12"), today: today))
        XCTAssertEqual(DayStepping.selection(day("2026-12-10"), today: today), day("2026-12-10"))
    }

    // MARK: The swipe

    func testASwipeNeedsDistanceAndClearHorizontalDominance() {
        XCTAssertEqual(DaySwipe.step(translation: CGSize(width: 60, height: 5)), -1, "dragged right goes back")
        XCTAssertEqual(DaySwipe.step(translation: CGSize(width: -60, height: -10)), 1, "dragged left goes forward")
        XCTAssertNil(DaySwipe.step(translation: CGSize(width: 30, height: 0)), "too short")
        XCTAssertNil(DaySwipe.step(translation: CGSize(width: 60, height: 50)), "diagonal is a scroll")
        XCTAssertNil(DaySwipe.step(translation: CGSize(width: 10, height: 90)))
    }

    // MARK: The server's day

    private let dayJSON = #"""
    {"date":"2026-12-06",
     "recovery":{"score":71,"hrv_ms":44,"rhr_bpm":57,"score_note":null},
     "previous":{"date":"2026-12-05","hrv_ms":40,"rhr_bpm":57.4,"steps":1445},
     "averages":{"recovery_30d":61,"hrv_30d":42,"rhr_30d":58},
     "sleep":{"hours":7.4,"need_hours":8.6},
     "strain":{"value":14.6,"hardest_since":null,"hardest_on_record":false},
     "steps":9120,
     "workouts":[{"id":"run-a","sport":"running","start_time_iso":"2026-12-06T07:10:00","duration_sec":4260,"distance_m":8369,"avg_hr":152,"max_hr":176,"strain":16.4},
                 {"id":"soc-a","sport":"soccer","start_time_iso":"2026-12-06T17:30:00","duration_sec":3780,"distance_m":null,"avg_hr":141,"max_hr":165,"strain":12.1}],
     "recovery_trend":[{"date":"2026-12-05","raw":65,"ma7":60},{"date":"2026-12-06","raw":71,"ma7":null}]}
    """#

    private func payload(_ json: String? = nil) throws -> DayPayload {
        try JSONDecoder().decode(DayPayload.self, from: Data((json ?? dayJSON).utf8))
    }

    func testDecodesTheServersDay() throws {
        let p = try payload()
        XCTAssertEqual(p.date, "2026-12-06")
        XCTAssertEqual(p.recovery?.score, 71)
        XCTAssertEqual(p.previous?.steps, 1445)
        XCTAssertEqual(p.averages?.recovery30d, 61)
        XCTAssertEqual(p.sleep?.needHours, 8.6)
        XCTAssertEqual(p.strain?.value, 14.6)
        XCTAssertEqual(p.workouts.map(\.id), ["run-a", "soc-a"])
        XCTAssertEqual(p.recoveryTrend.count, 2)
        XCTAssertEqual(p.recoveryTrend.last?.raw, 71)
    }

    func testAnyPartOfADayMayBeNullOrMissing() throws {
        let p = try payload(#"{"date":"2026-11-02","recovery":null,"sleep":null,"strain":{"value":null},"steps":null,"workouts":[]}"#)
        XCTAssertNil(p.recovery)
        XCTAssertNil(p.sleep)
        XCTAssertNil(p.strain?.value)
        XCTAssertNil(p.steps)
        XCTAssertTrue(p.recoveryTrend.isEmpty)
    }

    func testDecodesTheCalendar() throws {
        let json = #"{"today":"2026-12-11","days":[{"date":"2026-11-30","recovery":88},{"date":"2026-12-02","recovery":22},{"date":"2026-12-03","recovery":null}]}"#
        let cal = try JSONDecoder().decode(DayCalendarPayload.self, from: Data(json.utf8))
        XCTAssertEqual(cal.today, "2026-12-11")
        XCTAssertEqual(cal.firstDay, day("2026-11-30"))
        XCTAssertEqual(cal.scores, ["2026-11-30": 88, "2026-12-02": 22])
    }

    // MARK: What Today says about a past day

    func testAPastDaysHeroIsThatMorningsReadingNeverAFallback() throws {
        let facts = TodayFacts(day: try payload(), calendar: utc)
        XCTAssertFalse(facts.isFallback)
        let hero = TodayCopy.hero(facts, context: context, drivers: false)
        XCTAssertEqual(hero.figure, "71")
        XCTAssertEqual(hero.lead, "High recovery.")
        XCTAssertFalse(hero.lead.contains("hasn’t arrived"))
        XCTAssertEqual(hero.quiet, "10 above your average.")
    }

    func testAModerateDayReadsModerate() throws {
        let p = try payload(dayJSON.replacingOccurrences(of: #""score":71"#, with: #""score":52"#))
        let hero = TodayCopy.hero(TodayFacts(day: p, calendar: utc), context: context, drivers: false)
        XCTAssertEqual(hero.lead, "Moderate recovery.")
        XCTAssertEqual(hero.quiet, "9 below your average.")
    }

    func testADayWithNoScoreSaysSoInsteadOfWaiting() throws {
        let p = try payload(#"{"date":"2026-12-02","recovery":null,"averages":{"recovery_30d":61},"steps":500,"workouts":[]}"#)
        let hero = TodayCopy.hero(TodayFacts(day: p, calendar: utc), context: context)
        XCTAssertEqual(hero.figure, "—")
        XCTAssertFalse(hero.hasReading)
        XCTAssertFalse(hero.lead.contains("yet"))
        XCTAssertFalse(hero.lead.contains("arrived"))
    }

    func testThePastGridUsesThatDaysOwnFigures() throws {
        let facts = TodayFacts(day: try payload(), calendar: utc)
        let sleep = TodayCopy.sleepCell(facts, context: context)
        XCTAssertEqual(sleep.figure.text, "7.4")
        XCTAssertEqual(sleep.note, "Need 8.6 h")
        XCTAssertEqual(TodayCopy.hrvCell(facts, context: context).note, "Up 4")
        XCTAssertEqual(TodayCopy.hrvCell(facts, context: context).figure.text, "44")
        XCTAssertEqual(TodayCopy.rhrCell(facts, context: context).note, "Avg 58", "57 against 57.4 is no change")
        let strain = TodayCopy.strainCell(facts, context: context)
        XCTAssertEqual(strain.figure.text, "14.6")
        XCTAssertEqual(strain.note, "2 workouts")
        let steps = TodayCopy.stepsCell(facts, context: context)
        XCTAssertEqual(steps.figure.text, "9,120")
        XCTAssertEqual(steps.note, "1,445 Saturday")
    }

    func testWorkoutCountWords() {
        XCTAssertEqual(TodayCopy.workoutCount(0), "No workouts")
        XCTAssertEqual(TodayCopy.workoutCount(1), "1 workout")
        XCTAssertEqual(TodayCopy.workoutCount(2), "2 workouts")
    }

    func testStepsNoteNeedsTheDayBeforesSteps() {
        let none = TodayFacts.Past(workoutCount: 0, previousSteps: nil, previousDay: nil)
        XCTAssertNil(TodayCopy.previousStepsNote(none, context: context))
    }

    func testNoComparisonWithoutADayBefore() throws {
        let p = try payload(#"{"date":"2026-12-06","recovery":{"score":50,"hrv_ms":44,"rhr_bpm":57},"averages":{"hrv_30d":42,"rhr_30d":58},"workouts":[]}"#)
        let facts = TodayFacts(day: p, calendar: utc)
        XCTAssertEqual(TodayCopy.hrvCell(facts, context: context).note, "Avg 42")
        XCTAssertEqual(TodayCopy.strainCell(facts, context: context).note, "Not recorded")
    }

    func testReviewWithCoachAsksAboutThatDay() {
        XCTAssertEqual(TodayCopy.pastDayPrompt(day("2026-12-06"), today: today, locale: en),
                       "Review Sunday, December 6 with me: my recovery, sleep, strain and workouts that day. What stands out?")
    }

    // MARK: Fuel's Calories on a past day

    private func fuelDay(meals: Bool) throws -> FuelDay {
        let mealJSON = meals ? #"[{"meal":"dinner","kcal":900,"protein_g":50,"carbs_g":80,"fat_g":40,"first_eaten_at":null,"place":null,"entries":[]}]"# : "[]"
        let json = #"{"date":"2026-12-06","target":{"kcal":2800,"base_kcal":2150,"workout_kcal":650,"workouts":[],"protein_g":130,"carbs_g":424,"fat_g":65},"totals":{"kcal":\#(meals ? 900 : 0),"protein_g":0,"carbs_g":0,"fat_g":0},"meals":\#(mealJSON),"history":[]}"#
        return try JSONDecoder().decode(FuelDay.self, from: Data(json.utf8))
    }

    func testAnEmptyPastDayIsNothingLoggedNotSomethingToEat() throws {
        let empty = try fuelDay(meals: false)
        XCTAssertEqual(FuelCopy.caloriesCell(empty, isToday: false, context: context).note, "Nothing logged")
        XCTAssertEqual(FuelCopy.caloriesCell(empty, isToday: false, context: context).figure.text, "—")
        XCTAssertEqual(FuelCopy.caloriesCell(empty, isToday: true, context: context).note, "2,800 to eat")
        XCTAssertEqual(FuelCopy.todayRow(empty, isToday: false, context: context).note, "Nothing logged")
    }

    func testAPastDayWithMealsReadsLikeToday() throws {
        let eaten = try fuelDay(meals: true)
        let cell = FuelCopy.caloriesCell(eaten, isToday: false, context: context)
        XCTAssertEqual(cell.figure.text, "900")
        XCTAssertEqual(cell.note, "1,900 left")
    }

    // MARK: The calendar

    func testMonthsRunOldestToNewestFromTheFirstReading() {
        let months = DayCalendar.months(first: day("2025-11-20"), today: today, scores: [:], selected: nil, locale: en)
        XCTAssertEqual(months.count, 14)
        XCTAssertEqual(months.first?.title, "November 2025")
        XCTAssertEqual(months.last?.title, "December")
        XCTAssertEqual(months.last?.id, "2026-12")
    }

    func testWeeksRunMondayFirst() {
        let months = DayCalendar.months(first: day("2026-11-01"), today: today, scores: [:], selected: nil, locale: en)
        // 2026-11-01 is a Sunday, so six places come before it; 2026-12-01 is a Tuesday.
        XCTAssertEqual(months[0].leadingBlanks, 6)
        XCTAssertEqual(months[1].leadingBlanks, 1)
        XCTAssertEqual(DayCalendar.weekdayInitials, ["M", "T", "W", "T", "F", "S", "S"])
    }

    func testMonthLengthsIncludeLeapFebruary() {
        XCTAssertEqual(DayCalendar.daysIn(year: 2028, month: 2), 29)
        XCTAssertEqual(DayCalendar.daysIn(year: 2026, month: 2), 28)
        XCTAssertEqual(DayCalendar.daysIn(year: 2026, month: 12), 31)
    }

    func testEachDayKnowsItsScoreTodayFutureAndSelection() {
        let scores = ["2026-12-06": 71.0, "2026-12-02": 20.0, "2026-12-08": 50.0]
        let december = DayCalendar.months(first: day("2026-11-01"), today: today, scores: scores,
                                          selected: day("2026-12-06"), locale: en).last!
        func cell(_ n: Int) -> DayCalendarCell { december.days[n - 1] }
        XCTAssertEqual(december.days.count, 31)
        XCTAssertEqual(cell(6).fill, .high)
        XCTAssertEqual(cell(2).fill, .low)
        XCTAssertEqual(cell(8).fill, .moderate)
        XCTAssertNil(cell(3).fill, "a day with no score is not filled")
        XCTAssertFalse(cell(3).isFuture, "and is still a day that can be chosen")
        XCTAssertTrue(cell(6).isSelected)
        XCTAssertFalse(cell(7).isSelected)
        XCTAssertTrue(cell(11).isToday)
        XCTAssertFalse(cell(11).isFuture)
        XCTAssertTrue(cell(12).isFuture)
        XCTAssertTrue(cell(31).isFuture)
    }

    func testNoSelectionMeansTodayIsTheSelectedDay() {
        let december = DayCalendar.months(first: nil, today: today, scores: [:], selected: nil, locale: en)
        XCTAssertEqual(december.count, 1)
        XCTAssertTrue(december[0].days[10].isSelected)
    }

    // MARK: The fixtures stand in for the server

    func testFixtureDaysDecodeAndAgreeWithTheCalendar() throws {
        let now = Date(timeIntervalSince1970: 1_797_000_000)
        let todayKey = CalendarDay.today(now).key
        let calendarBody = try XCTUnwrap(DayFixtures.body(for: "/api/ios/calendar", query: [:], now: now))
        let calendar = try JSONDecoder().decode(DayCalendarPayload.self, from: Data(calendarBody.utf8))
        XCTAssertEqual(calendar.today, todayKey)
        let scored = try XCTUnwrap(calendar.days.first { $0.recovery != nil })
        let body = try XCTUnwrap(DayFixtures.body(for: "/api/ios/day", query: ["date": scored.date], now: now))
        let p = try JSONDecoder().decode(DayPayload.self, from: Data(body.utf8))
        XCTAssertEqual(p.date, scored.date)
        XCTAssertEqual(p.recovery?.score, scored.recovery)
        XCTAssertEqual(p.recoveryTrend.count, 30)
        XCTAssertEqual(p.recoveryTrend.last?.date, scored.date)
    }

    func testFixtureRefusesAFutureDayAndHasTwoWorkoutsOnDecemberSixth() throws {
        let now = Date(timeIntervalSince1970: 1_797_000_000)
        XCTAssertNil(DayFixtures.body(for: "/api/ios/day", query: ["date": CalendarDay.today(now).adding(days: 1).key], now: now))
        let body = try XCTUnwrap(DayFixtures.body(for: "/api/ios/day", query: ["date": "2026-12-06"], now: now))
        XCTAssertEqual(try JSONDecoder().decode(DayPayload.self, from: Data(body.utf8)).workouts.count, 2)
    }
}
