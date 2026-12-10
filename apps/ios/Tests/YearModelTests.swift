import XCTest
@testable import Coach

final class YearModelTests: XCTestCase {
    private let en = Locale(identifier: "en_US")
    private var today: CalendarDay { CalendarDay(key: ActivityFixtures.today)! }

    /// Every week from the one holding January 1, 2026 to the week of `today`.
    private func weeksOfTheYear(recovery: (Int) -> Double? = { _ in nil },
                                sessions: (Int) -> Int) -> [ActivityPayload.Week] {
        let first = CalendarDay(key: "2025-12-29")!
        return (0..<50).map { i in
            let start = first.adding(days: 7 * i)
            let count = sessions(i)
            return ActivityPayload.Week(start: start.key, end: start.adding(days: 6).key, isCurrent: i == 49, sessions: [],
                                        totals: .init(sessions: count, durationSec: 0, runDistanceM: 0),
                                        recoveryAvg: recovery(i))
        }
    }

    private func records(_ items: String) throws -> [StatsPayload.Record] {
        try JSONDecoder().decode([StatsPayload.Record].self, from: Data(items.utf8))
    }

    func testHeroAndRecords() throws {
        let payload = ActivityFixtures.payload()
        let hardest = try records(#"[{"key":"highest_strain","label":"Highest strain","value_display":"19.8","meta":"Tue, Mar 3"}]"#)
        let model = YearBuilder.build(year: try XCTUnwrap(payload.year), records: try XCTUnwrap(payload.records),
                                      weeks: weeksOfTheYear { $0 % 5 }, statsRecords: hardest,
                                      units: ActivityFixtures.units, today: today, locale: en)
        XCTAssertEqual(model.hero.figure, "140")
        XCTAssertEqual(model.hero.lead, "Sessions in 2026.")
        XCTAssertEqual(model.hero.rest, "111 hours and 130.5 miles of running.")
        XCTAssertEqual(model.hero.quiet, "60 walks, 30 weightlifting sessions, 22 runs, 18 soccer sessions and 10 others.")
        XCTAssertEqual(model.records.map(\.label), ["Longest run", "Biggest running week", "Hardest day, by strain"])
        XCTAssertEqual(model.records[0].figure, "6.80")
        XCTAssertEqual(model.records[0].unit, "mi")
        XCTAssertEqual(model.records[0].note, "Monday, November 30")
        XCTAssertEqual(model.records[1].figure, "16.4")
        XCTAssertEqual(model.records[1].note, "Nov 30 to Dec 6", "One line, even in portrait")
        XCTAssertEqual(model.records[2].figure, "19.8")
        XCTAssertEqual(model.records[2].note, "Tue, Mar 3")
        // The second group: the year's consistency, from its weeks.
        XCTAssertEqual(model.consistency.map(\.label), ["Weeks with training", "Longest streak"],
                       "No week has recovery, so there is no best recovery week")
        XCTAssertEqual(model.consistency[0].figure, "40")
        XCTAssertEqual(model.consistency[0].unit, "of 50")
        XCTAssertEqual(model.consistency[0].note, "So far this year")
        XCTAssertEqual(model.consistency[1].figure, "4")
        XCTAssertEqual(model.consistency[1].unit, "wk")
        XCTAssertEqual(model.consistency[1].note, "Jan 5 to Feb 1")
    }

    func testConsistencyFillsTheSecondGroupOfThree() throws {
        let payload = ActivityFixtures.payload()
        // Active every week but 10 and 25; recovery peaks in week 20 (May 18 to 24).
        let weeks = weeksOfTheYear(recovery: { $0 == 20 ? 81.4 : 55 }, sessions: { $0 == 10 || $0 == 25 ? 0 : 3 })
        let model = YearBuilder.build(year: try XCTUnwrap(payload.year), records: try XCTUnwrap(payload.records),
                                      weeks: weeks.reversed(), statsRecords: [], units: ActivityFixtures.units,
                                      today: today, locale: en)
        XCTAssertEqual(model.records.count, 2)
        XCTAssertEqual(model.consistency.map(\.id), ["active-weeks", "streak", "best-recovery"])
        XCTAssertEqual(model.consistency[0].figure, "48")
        XCTAssertEqual(model.consistency[1].figure, "24", "Weeks 26 to 49")
        XCTAssertEqual(model.consistency[1].note, "Jun 29 to Dec 7", "A streak still running ends today, not on a Sunday to come")
        XCTAssertEqual(model.consistency[2].figure, "81")
        XCTAssertEqual(model.consistency[2].unit, "%")
        XCTAssertEqual(model.consistency[2].note, "May 18 to 24")
    }

    func testConsistencyNeedsTheWholeYearLoaded() throws {
        let payload = ActivityFixtures.payload()
        // The feed stopped short of January: counting would understate the year.
        let partial = Array(weeksOfTheYear { _ in 2 }.dropFirst(8))
        let model = YearBuilder.build(year: try XCTUnwrap(payload.year), records: try XCTUnwrap(payload.records),
                                      weeks: partial, statsRecords: [], units: ActivityFixtures.units,
                                      today: today, locale: en)
        XCTAssertTrue(model.consistency.isEmpty)
    }

    func testUnsetStrainRecordIsLeftOut() throws {
        let payload = ActivityFixtures.payload()
        let none = try records(#"[{"key":"highest_strain","label":"Highest strain","value_display":"—","meta":null}]"#)
        let model = YearBuilder.build(year: try XCTUnwrap(payload.year), records: try XCTUnwrap(payload.records), weeks: [],
                                      statsRecords: none, units: ActivityFixtures.units, today: today, locale: en)
        XCTAssertEqual(model.records.map(\.id), ["longest-run", "biggest-week"])
        XCTAssertTrue(model.samples.isEmpty)
        XCTAssertNil(model.average)
        XCTAssertNil(model.averageLabel)
        XCTAssertTrue(model.months.isEmpty)
    }

    func testWeeklySessionsAreTheGroundWithAMonthRuler() throws {
        let payload = ActivityFixtures.payload()
        let weeks = weeksOfTheYear { $0 == 49 ? 1 : 4 }.reversed() as [ActivityPayload.Week]   // the feed is newest first
        let model = YearBuilder.build(year: try XCTUnwrap(payload.year), records: try XCTUnwrap(payload.records), weeks: weeks,
                                      statsRecords: [], units: ActivityFixtures.units, today: today, locale: en)
        XCTAssertEqual(model.weeks, 49, "The week in progress is not drawn: its one session would end the year in a cliff")
        XCTAssertEqual(model.samples.first?.day, 0, "Oldest first")
        XCTAssertEqual(model.samples.map(\.value).prefix(3).map { $0 }, [4, 4, 4])
        XCTAssertEqual(model.samples.last?.value, 4, "The ground ends on the last finished week")
        XCTAssertEqual(model.average, 4, "The week in progress is not averaged")
        XCTAssertEqual(model.averageLabel, "Average 4 a week")
        XCTAssertEqual(model.months.map(\.letter), ["J", "F", "M", "A", "M", "J", "J", "A", "S", "O", "N", "D"])
        XCTAssertEqual(model.months[0].weekPosition, 3.0 / 7.0, accuracy: 1e-6, "January 1 is a Thursday")
        XCTAssertEqual(model.months[1].weekPosition, 34.0 / 7.0, accuracy: 1e-6)
    }

    func testMonthRulerStopsAtToday() throws {
        let payload = ActivityFixtures.payload()
        let early = CalendarDay(key: "2026-03-15")!
        let model = YearBuilder.build(year: try XCTUnwrap(payload.year), records: try XCTUnwrap(payload.records),
                                      weeks: Array(weeksOfTheYear { _ in 3 }.prefix(11)), statsRecords: [],
                                      units: ActivityFixtures.units, today: early, locale: en)
        XCTAssertEqual(model.months.map(\.letter), ["J", "F", "M"])
    }

    func testRecordsAreYearScopedAndOneLine() throws {
        let payload = ActivityFixtures.payload()
        let hardest = try records(#"[{"key":"highest_strain","label":"Highest strain","value_display":"19.8","meta":"Tue, Mar 3"}]"#)
        let model = YearBuilder.build(year: try XCTUnwrap(payload.year), records: try XCTUnwrap(payload.records), weeks: [],
                                      statsRecords: hardest, units: ActivityFixtures.units, today: today, locale: en)
        // No 90-day vitals on a page about the year.
        XCTAssertFalse(model.records.contains { $0.label.contains("90 days") })
        XCTAssertTrue(model.records.allSatisfy { $0.label.count <= 24 })
        let full = YearBuilder.build(year: try XCTUnwrap(payload.year), records: try XCTUnwrap(payload.records),
                                     weeks: weeksOfTheYear(recovery: { _ in 60 }, sessions: { _ in 2 }), statsRecords: hardest,
                                     units: ActivityFixtures.units, today: today, locale: en)
        XCTAssertEqual(full.consistency.count, 3)
        XCTAssertTrue(full.consistency.allSatisfy { $0.label.count <= 24 })
    }

    func testTheGroundLeavesOutTheWeekInProgress() throws {
        let payload = ActivityFixtures.payload()
        let model = YearBuilder.build(year: try XCTUnwrap(payload.year), records: try XCTUnwrap(payload.records),
                                      weeks: weeksOfTheYear { _ in 3 }.reversed(), statsRecords: [],
                                      units: ActivityFixtures.units, today: today, locale: en)
        XCTAssertFalse(model.partialLast, "Every week drawn is finished, so none ramps")
        XCTAssertEqual(model.samples.count, 49)
        // A year only a few weeks old keeps the week in progress: without it there is no ground.
        let young = YearBuilder.build(year: try XCTUnwrap(payload.year), records: try XCTUnwrap(payload.records),
                                      weeks: Array(weeksOfTheYear { _ in 3 }.suffix(3)).reversed(), statsRecords: [],
                                      units: ActivityFixtures.units, today: today, locale: en)
        XCTAssertEqual(young.samples.count, 3)
        XCTAssertTrue(young.partialLast)
    }

    func testKilometresAndNoRunning() throws {
        let payload = ActivityFixtures.payload()
        let km = YearBuilder.build(year: try XCTUnwrap(payload.year), records: try XCTUnwrap(payload.records), weeks: [],
                                   statsRecords: [], units: ActivityFixtures.kmUnits, today: today, locale: en)
        XCTAssertEqual(km.hero.rest, "111 hours and 210.0 km of running.")
        XCTAssertEqual(km.records[0].figure, "10.94")
        XCTAssertEqual(km.records[0].unit, "km")

        let year = ActivityPayload.Year(year: 2026, sessions: 3, durationSec: 3600, runDistanceM: 0,
                                        sports: [.init(sport: "walking", sessions: 3)])
        let walker = YearBuilder.build(year: year, records: .init(), weeks: [], statsRecords: [],
                                       units: ActivityFixtures.units, today: today, locale: en)
        XCTAssertEqual(walker.hero.rest, "1 hour.")
        XCTAssertTrue(walker.records.isEmpty)
    }

    func testSportsSentence() {
        func count(_ sport: String, _ n: Int) -> ActivityPayload.SportCount { .init(sport: sport, sessions: n) }
        XCTAssertNil(YearBuilder.sportsSentence([], total: 0))
        XCTAssertEqual(YearBuilder.sportsSentence([count("running", 1)], total: 1), "1 run.")
        XCTAssertEqual(YearBuilder.sportsSentence([count("walking", 3), count("running", 2)], total: 5), "3 walks and 2 runs.")
        XCTAssertEqual(YearBuilder.sportsSentence([count("running", 2), count("soccer", 1)], total: 4), "2 runs, 1 soccer session and 1 other.")
        XCTAssertEqual(YearBuilder.sportsSentence([count("walking", 0)], total: 0), nil)
    }
}
