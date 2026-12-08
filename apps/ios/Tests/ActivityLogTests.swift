import XCTest
@testable import Coach

final class ActivityLogTests: XCTestCase {
    private let en = Locale(identifier: "en_US")
    private var context: ActivityLogBuilder.Context { .init(units: ActivityFixtures.units, locale: en) }

    private func build(lens: ActivityLens = .all, payload: ActivityPayload = ActivityFixtures.payload()) -> ActivityLogModel {
        ActivityLogBuilder.build(weeks: payload.weeks, runDistanceByWeek: payload.runDistanceByWeek,
                                 records: payload.records, year: payload.year, today: payload.today, lens: lens,
                                 context: context)
    }

    // MARK: Units

    func testUnitFollowsTheSavedSettingThenTheLocale() {
        XCTAssertTrue(ActivityUnits(serverValue: "mi", locale: Locale(identifier: "en_GB")).usesMiles)
        XCTAssertFalse(ActivityUnits(serverValue: "km", locale: Locale(identifier: "en_US")).usesMiles)
        XCTAssertTrue(ActivityUnits(serverValue: nil, locale: Locale(identifier: "en_US")).usesMiles)
        XCTAssertFalse(ActivityUnits(serverValue: nil, locale: Locale(identifier: "fr_FR")).usesMiles)
        // Anything the app doesn't know is treated as unset.
        XCTAssertTrue(ActivityUnits(serverValue: "furlongs", locale: Locale(identifier: "en_US")).usesMiles)
    }

    func testDistancePaceAndClimbFormatting() throws {
        let mi = ActivityFixtures.units, km = ActivityFixtures.kmUnits
        XCTAssertEqual(mi.distanceWithUnit(meters: 10_060), "6.25 mi")
        XCTAssertEqual(mi.distanceText(meters: 31_900, fractionDigits: 1), "19.8")
        XCTAssertEqual(km.distanceWithUnit(meters: 10_060), "10.06 km")
        XCTAssertEqual(mi.paceLabel, "/mi")
        XCTAssertEqual(km.paceLabel, "/km")
        // 8:40 per km is 13:57 per mile.
        XCTAssertEqual(ActivityUnits.paceText(mi.paceSeconds(secPerKm: 520)), "13:57")
        XCTAssertEqual(ActivityUnits.paceText(km.paceSeconds(secPerKm: 520)), "8:40")
        XCTAssertEqual(try XCTUnwrap(mi.paceSeconds(durationSec: 1609.344 * 10, meters: 16_093.44)), 1609.344, accuracy: 0.01)
        XCTAssertNil(mi.paceSeconds(durationSec: 0, meters: 100))
        XCTAssertEqual(ActivityUnits.paceText(.nan), "—")
        XCTAssertEqual(mi.climbText(meters: 86), "282 ft")
        XCTAssertEqual(km.climbText(meters: 86), "86 m")
    }

    func testDurationAndNumberWords() {
        XCTAssertEqual(ActivityWords.duration(seconds: 38 * 60), "38 min")
        XCTAssertEqual(ActivityWords.duration(seconds: 3600 + 3 * 60), "1 h 03 min")
        XCTAssertEqual(ActivityWords.duration(seconds: 7200), "2 h 00 min")
        XCTAssertEqual(ActivityWords.capitalizedNumber(6), "Six")
        XCTAssertEqual(ActivityWords.number(21), "21")
        XCTAssertEqual(ActivityWords.ordinal(3), "third")
        XCTAssertEqual(ActivityWords.ordinal(12), "12th")
    }

    // MARK: Calendar days

    func testCalendarDayWeeksAndNames() throws {
        let monday = try XCTUnwrap(CalendarDay(key: "2026-12-07"))
        XCTAssertEqual(monday.isoWeekday, 1)
        XCTAssertEqual(monday.weekStart, monday)
        XCTAssertEqual(try XCTUnwrap(CalendarDay(key: "2026-12-06")).weekStart.key, "2026-11-30")
        XCTAssertEqual(monday.weekdayShort(en), "Mon")
        XCTAssertEqual(monday.dayNumber(en), "7")
        XCTAssertEqual(monday.weekdayMonthDay(en), "Monday, December 7")
        XCTAssertNil(CalendarDay(key: "nope"))
    }

    func testWeekRangeHeadings() throws {
        func range(_ a: String, _ b: String) -> String {
            CalendarDay.weekRange(start: CalendarDay(key: a)!, end: CalendarDay(key: b)!, locale: en)
        }
        XCTAssertEqual(range("2026-11-23", "2026-11-29"), "November 23 to 29")
        XCTAssertEqual(range("2026-11-30", "2026-12-06"), "November 30 to December 6")
        func short(_ a: String, _ b: String) -> String {
            CalendarDay.weekRange(start: CalendarDay(key: a)!, end: CalendarDay(key: b)!, locale: en, abbreviated: true)
        }
        XCTAssertEqual(short("2026-11-23", "2026-11-29"), "Nov 23 to 29")
        XCTAssertEqual(short("2026-11-30", "2026-12-06"), "Nov 30 to Dec 6")
    }

    // MARK: The hero

    func testHeroIsLastWeekWhenThisWeekIsEmpty() {
        let model = build()
        XCTAssertTrue(model.heroIsPastWeek)
        XCTAssertEqual(model.hero.figure, "16.4")
        XCTAssertEqual(model.hero.unit, "mi")
        XCTAssertEqual(model.hero.lead, "Run last week.")
        XCTAssertEqual(model.hero.rest, "Your biggest running week this year.")
        XCTAssertEqual(model.hero.quiet, "Five sessions in 5 h 14 min. Recovery averaged 64%.")
        XCTAssertEqual(model.heroRows.first?.label, "Nothing yet this week")
        XCTAssertEqual(model.heroRows.first?.dayNumber, "7")
        XCTAssertEqual(model.heroRows.first?.weekday, "Mon")
    }

    func testHeroIsThisWeekOnceItHasSessions() {
        var payload = ActivityFixtures.payload()
        let today = ActivityFixtures.session("run-t", "2026-12-07", "running", seconds: 3000, meters: 6000, strain: 12)
        let current = ActivityPayload.Week(start: "2026-12-07", end: "2026-12-13", isCurrent: true, sessions: [today],
                                           totals: .init(sessions: 1, durationSec: 3000, runDistanceM: 6000))
        payload = ActivityPayload(today: payload.today, weeks: [current] + payload.weeks.dropFirst(),
                                  runDistanceByWeek: payload.runDistanceByWeek, records: payload.records,
                                  year: payload.year, nextBefore: payload.nextBefore)
        let model = build(payload: payload)
        XCTAssertFalse(model.heroIsPastWeek)
        XCTAssertEqual(model.hero.lead, "Run this week.")
        XCTAssertEqual(model.hero.figure, "3.7")
        XCTAssertNil(model.hero.rest, "This week is not the biggest yet")
        XCTAssertEqual(model.hero.quiet, "One session in 50 min so far.")
        XCTAssertEqual(model.landform?.endLabel, "This week")
        // The first past week is the one before: last week.
        XCTAssertEqual(model.history.first?.heading.title, "November 30 to December 6")
    }

    func testHeroLeadsWithTimeWhenTheWeekHasNoRuns() {
        let walk = ActivityFixtures.session("w", "2026-12-01", "walking", seconds: 5400, strain: 5)
        let week = ActivityPayload.Week(start: "2026-11-30", end: "2026-12-06", sessions: [walk],
                                        totals: .init(sessions: 1, durationSec: 5400, runDistanceM: 0))
        let current = ActivityPayload.Week(start: "2026-12-07", end: "2026-12-13", isCurrent: true, sessions: [])
        let model = ActivityLogBuilder.build(weeks: [current, week], runDistanceByWeek: [], records: .init(),
                                             year: ActivityFixtures.payload().year, today: "2026-12-07", lens: .all,
                                             context: context)
        XCTAssertEqual(model.hero.figure, "1.5")
        XCTAssertEqual(model.hero.unit, "h")
        XCTAssertEqual(model.hero.lead, "Training last week.")
        XCTAssertNil(model.landform, "No running, no running landform")
    }

    func testRunsLensHeroSentence() {
        let model = build(lens: .runs)
        XCTAssertEqual(model.hero.figure, "16.4")
        XCTAssertEqual(model.hero.rest, "Three runs, and your biggest running week this year.")
        XCTAssertEqual(model.hero.quiet, "130.5 mi in 22 runs so far in 2026.")
        XCTAssertNil(model.heroRows.first(where: { $0.id == "nothing-yet" }), "The lens drops the empty-today row")
        XCTAssertEqual(model.heroRows.first?.label, "5.20 mi")
    }

    // MARK: Rows

    func testHardSessionsAreBoldAndRunsAreRunBlue() throws {
        let rows = build().heroRows
        let run = try XCTUnwrap(rows.first { $0.openId == "run-a" })
        XCTAssertEqual(run.label, "Run, 5.20 mi")
        XCTAssertEqual(run.note, "1 h 11 min, strain 16.4")
        XCTAssertEqual(run.kind, .run)
        XCTAssertTrue(run.hard)
        let walk = try XCTUnwrap(rows.first { $0.openId == "walk-a" })
        XCTAssertFalse(walk.hard)
        XCTAssertEqual(walk.label, "Walk")
        XCTAssertEqual(walk.note, "38 min, strain 4.6")
        let soccer = try XCTUnwrap(rows.first { $0.openId == "soc-a" })
        XCTAssertEqual(soccer.kind, .other)
        XCTAssertEqual(soccer.note, "1 h 03 min, strain 12.1")
        XCTAssertEqual(soccer.dayNumber, nil, "Only a day's first row carries its date")
        XCTAssertEqual(run.dayNumber, "6")
        XCTAssertEqual(run.weekday, "Sun")
    }

    func testTheLongestRunRowSaysSo() throws {
        let row = try XCTUnwrap(build().heroRows.first { $0.openId == "run-long" })
        XCTAssertEqual(row.label, "Longest run yet, 6.80 mi")
        let runs = try XCTUnwrap(build(lens: .runs).heroRows.first { $0.openId == "run-long" })
        XCTAssertEqual(runs.label, "6.80 mi")
        XCTAssertEqual(runs.labelSuffix, "Longest run yet")
        XCTAssertFalse(runs.accentsLabel, "In the Runs lens only the suffix is coloured")
        XCTAssertTrue(try XCTUnwrap(build().heroRows.first { $0.openId == "run-a" }).accentsLabel)
    }

    func testSeveralSessionsOfOneSportOnOneDayCollapse() throws {
        let past = try XCTUnwrap(build().history.first)
        let rows = past.rows
        XCTAssertEqual(rows.count, 3, "Two runs on the 28th are one row")
        let two = rows[0]
        XCTAssertEqual(two.label, "Two runs, 3.73 mi")
        XCTAssertEqual(two.note, "50 min, strain up to 11.0")
        XCTAssertEqual(two.openId, "run-c", "The bigger run opens")
        XCTAssertEqual(two.dayNumber, "28")
        // Different sports on one day stay separate rows.
        let day: (String, String, String, Double, Double?, Double?) -> ActivityPayload.Session = {
            ActivityFixtures.session($0, $1, $2, seconds: $3, meters: $4, strain: $5)
        }
        let groups = ActivityLogBuilder.collapse([day("a", "2026-12-06", "running", 100, nil, nil),
                                                  day("b", "2026-12-06", "soccer", 100, nil, nil),
                                                  day("c", "2026-12-06", "running", 100, nil, nil)])
        XCTAssertEqual(groups.map(\.count), [2, 1])
        let walks = ActivityLogBuilder.row(
            for: [day("a", "2026-12-06", "walking", 600, nil, 3), day("b", "2026-12-06", "walking", 900, nil, 4),
                  day("c", "2026-12-06", "walking", 600, nil, 2)],
            records: .init(), lens: .all, units: ActivityFixtures.units)
        XCTAssertEqual(walks.label, "Three walks")
        XCTAssertEqual(walks.note, "35 min, strain up to 4.0")
    }

    // MARK: Week headings

    func testWeekHeadingSentences() throws {
        let heading = try XCTUnwrap(build().history.first).heading
        XCTAssertEqual(heading.title, "November 23 to 29")
        XCTAssertEqual(heading.lead, "Four sessions in 2 h 20 min,")
        XCTAssertEqual(heading.rest, " 8.7 mi of running.")
        XCTAssertEqual(heading.quiet, "Recovery averaged 58%, sleep 6.4 h.")
        let runs = try XCTUnwrap(build(lens: .runs).history.first).heading
        XCTAssertNil(runs.lead)
        XCTAssertEqual(runs.quiet, "8.7 mi in three runs")
        let walks = try XCTUnwrap(build(lens: .walks).history.first).heading
        XCTAssertEqual(walks.lead, "One walk in 30 min.")
    }

    func testAWeekWithoutRunningHasNoDistanceClause() {
        let week = ActivityPayload.Week(
            start: "2026-11-16", end: "2026-11-22",
            sessions: [ActivityFixtures.session("a", "2026-11-18", "weightlifting", seconds: 2400, strain: 9)],
            totals: .init(sessions: 1, durationSec: 2400, runDistanceM: 0), recoveryAvg: nil, sleepAvgHours: nil)
        let heading = ActivityLogBuilder.weekHeading(week, filtered: week.sessions, lens: .all, context: context)
        XCTAssertEqual(heading.lead, "One session in 40 min.")
        XCTAssertNil(heading.rest)
        XCTAssertNil(heading.quiet)
    }

    func testFilteredLensSkipsWeeksWithNoMatch() {
        // The week before has no "other" sessions at all, and neither does last week except soccer.
        let model = build(lens: .other)
        XCTAssertEqual(model.history.count, 0)
        XCTAssertEqual(model.heroRows.map(\.label), ["Soccer"])
    }

    // MARK: Landform

    func testLandformEndsAtLastWeekAndNamesThePreviousBest() throws {
        let landform = try XCTUnwrap(build().landform)
        XCTAssertEqual(landform.days, 11, "This week's empty ridge is dropped")
        XCTAssertEqual(landform.samples.last?.value, 26389)
        XCTAssertEqual(landform.averageLabel, "Previous best 8.7 mi")
        XCTAssertEqual(landform.endLabel, "Last week")
        XCTAssertEqual(landform.startLabel, "Sep 21")
    }

    func testPayloadDecodesTheServerContract() throws {
        let json = """
        {"today":"2026-12-07","week_start_day":"monday","weeks":[{"start":"2026-11-30","end":"2026-12-06",
         "is_current":false,"sessions":[{"id":"a","date":"2026-12-06","start":"2026-12-06T20:20:00.000Z",
         "sport":"running","duration_sec":3000,"distance_m":8000,"strain":12.5,"avg_hr":150,"sources":["whoop","garmin"],
         "has_route":true}],"totals":{"sessions":1,"duration_sec":3000,"run_distance_m":8000},
         "recovery_avg":61.5,"sleep_avg_hours":null}],
         "run_distance_by_week":[{"start":"2026-11-30","distance_m":8000}],
         "records":{"longest_run":{"workout_id":"a","date":"2026-12-06","distance_m":8000,"previous_best_m":null},
                    "biggest_run_week":null},
         "year":{"year":2026,"sessions":1,"duration_sec":3000,"run_distance_m":8000,
                 "sports":[{"sport":"running","sessions":1}],"previous_year_sessions":0},
         "next_before":null}
        """
        let payload = try JSONDecoder().decode(ActivityPayload.self, from: Data(json.utf8))
        XCTAssertEqual(payload.weeks[0].sessions[0].hasRoute, true)
        XCTAssertNil(payload.weeks[0].sleepAvgHours)
        XCTAssertNil(payload.records.longestRun?.previousBestM)
        XCTAssertNil(payload.records.biggestRunWeek)
        XCTAssertNil(payload.nextBefore)
    }

    func testHeadingsWithRecoveryOpenRecoveryHistory() {
        let model = build()
        XCTAssertEqual(model.history.map(\.heading.opensRecovery), [true], "Last week is the hero; the week before has recovery")
        // The runs lens quotes distance, not recovery, so there is nothing to open.
        XCTAssertTrue(build(lens: .runs).history.allSatisfy { !$0.heading.opensRecovery })
    }
}
