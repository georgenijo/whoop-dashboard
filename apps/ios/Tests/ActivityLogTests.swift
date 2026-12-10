import SwiftUI
import XCTest
@testable import Coach

final class ActivityLogTests: XCTestCase {
    private let en = Locale(identifier: "en_US")
    private var context: ActivityLogBuilder.Context { .init(units: ActivityFixtures.units, locale: en) }

    private func build(lens: ActivityLens = .all, payload: ActivityPayload = ActivityFixtures.payload()) -> ActivityLogModel {
        ActivityLogBuilder.build(weeks: payload.weeks, runDistanceByWeek: payload.runDistanceByWeek,
                                 stepsByWeek: payload.stepsByWeek, records: payload.records, year: payload.year, today: payload.today, lens: lens,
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
        XCTAssertEqual(mi.distanceWithUnit(meters: 9_420), "5.85 mi")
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
        XCTAssertEqual(mi.climbText(meters: 71), "233 ft")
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
        XCTAssertEqual(ActivityWords.compactDuration(seconds: 88 * 60), "1h 28m")
        XCTAssertEqual(ActivityWords.compactDuration(seconds: 45 * 60), "45m")
        XCTAssertEqual(ActivityWords.compactDuration(seconds: 7200), "2h")
        XCTAssertEqual(ActivityWords.count(1, "session", "sessions"), "1 session")
        XCTAssertEqual(ActivityWords.count(5, "session", "sessions"), "5 sessions")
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
        XCTAssertEqual(model.hero.lead, "Last week")
        XCTAssertEqual(model.hero.note, ActivityLogBuilder.bestWeekNote, "The biggest running week of the year is said in words")
        XCTAssertEqual(model.hero.quiet, "5 sessions · 5h 14m")
        XCTAssertEqual(model.hero.after, "Nothing yet this week.", "The empty week is said in the caption, not as a row")
        XCTAssertNil(model.hero.rest, "It follows last week's counts instead of splitting them from their lead")
        XCTAssertEqual(model.hero.firstLine, "Last week")
        XCTAssertNil(model.heroRows.first(where: { $0.id == "nothing-yet" }))
        XCTAssertNotNil(model.heroRows.first?.dayNumber, "The first row is a session")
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
        XCTAssertEqual(model.hero.lead, "This week")
        XCTAssertEqual(model.hero.figure, "3.7")
        XCTAssertNil(model.hero.note, "This week is not the biggest yet")
        XCTAssertNil(model.hero.rest)
        XCTAssertEqual(model.hero.firstLine, "This week", "A lead with nothing after it takes no period")
        XCTAssertEqual(model.hero.quiet, "1 session · 50m")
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
        XCTAssertEqual(model.hero.lead, "Last week")
        XCTAssertEqual(model.hero.quiet, "1 session", "The figure is the time, so the line is only the count")
        XCTAssertNil(model.hero.note)
        XCTAssertNil(model.landform, "No running, no running landform")
    }

    func testRunsLensHero() {
        let model = build(lens: .runs)
        XCTAssertEqual(model.hero.figure, "16.4")
        XCTAssertEqual(model.hero.lead, "Last week")
        XCTAssertEqual(model.hero.note, ActivityLogBuilder.bestWeekNote)
        XCTAssertEqual(model.hero.quiet, "3 runs · 3h 33m")
        XCTAssertEqual(model.heroRows.first?.label, "5.20 mi")
    }

    // MARK: Rows

    func testHardSessionsAreBoldAndRunsAreRunBlue() throws {
        let rows = build().heroRows
        let run = try XCTUnwrap(rows.first { $0.openId == "run-a" })
        XCTAssertEqual(run.label, "Run, 5.20 mi")
        XCTAssertEqual(run.note, "1h 11m", "The second line is only the duration")
        XCTAssertEqual(run.strain, "strain 16.4", "Strain sits quietly at the trailing edge")
        XCTAssertEqual(run.kind, .run)
        XCTAssertTrue(run.hard)
        let walk = try XCTUnwrap(rows.first { $0.openId == "walk-a" })
        XCTAssertFalse(walk.hard)
        XCTAssertEqual(walk.label, "Walk")
        XCTAssertEqual(walk.note, "38m")
        XCTAssertEqual(walk.strain, "strain 4.6")
        let soccer = try XCTUnwrap(rows.first { $0.openId == "soc-a" })
        XCTAssertEqual(soccer.kind, .other)
        XCTAssertEqual(soccer.note, "1h 3m")
        XCTAssertEqual(soccer.strain, "strain 12.1")
        XCTAssertEqual(soccer.dayNumber, nil, "Only a day's first row carries its date")
        XCTAssertEqual(run.dayNumber, "6")
        XCTAssertEqual(run.weekday, "Sun")
    }

    func testRunWithoutDistanceKeepsItsNameAndDuration() {
        let session = ActivityFixtures.session("treadmill", "2026-12-06", "running",
                                               seconds: 1800, meters: nil, strain: nil)
        for lens in [ActivityLens.all, .runs] {
            let row = ActivityLogBuilder.row(for: [session], records: .init(), lens: lens,
                                             units: ActivityFixtures.units)
            XCTAssertEqual(row.label, "Run")
            XCTAssertEqual(row.note, "30m")
        }
    }

    func testTheLongestRunIsSaidInTheRowsNote() throws {
        let row = try XCTUnwrap(build().heroRows.first { $0.openId == "run-long" })
        XCTAssertEqual(row.label, "Run, 6.80 mi", "Every run row reads the same; the record is said under it")
        XCTAssertTrue(row.note?.hasSuffix(" · your longest run yet") ?? false, row.note ?? "nil")
        let runs = try XCTUnwrap(build(lens: .runs).heroRows.first { $0.openId == "run-long" })
        XCTAssertEqual(runs.label, "6.80 mi")
        XCTAssertTrue(runs.note?.hasSuffix(ActivityLogBuilder.longestNote) ?? false)
        XCTAssertFalse(runs.accentsLabel, "In the Runs lens every row is a run, so labels are ink")
        let other = try XCTUnwrap(build().heroRows.first { $0.openId == "run-a" })
        XCTAssertTrue(other.accentsLabel)
        XCTAssertEqual(other.note, "1h 11m")
    }

    func testAnEmptyWeekIsSaidInTheHero() {
        typealias B = ActivityLogBuilder
        XCTAssertEqual(B.emptyWords(lens: .all, heroIsPastWeek: true, heroIsCurrent: false, isEmpty: false), "Nothing yet this week.")
        XCTAssertEqual(B.emptyWords(lens: .runs, heroIsPastWeek: true, heroIsCurrent: false, isEmpty: false),
                       "Nothing yet this week.", "Last week's runs stand in for a week with none yet")
        XCTAssertEqual(B.emptyWords(lens: .runs, heroIsPastWeek: true, heroIsCurrent: false, isEmpty: true), "No runs.")
        XCTAssertEqual(B.emptyWords(lens: .runs, heroIsPastWeek: false, heroIsCurrent: true, isEmpty: true), "No runs yet.")
        XCTAssertEqual(B.emptyWords(lens: .other, heroIsPastWeek: false, heroIsCurrent: false, isEmpty: true), "No other sessions.")
        XCTAssertNil(B.emptyWords(lens: .all, heroIsPastWeek: false, heroIsCurrent: true, isEmpty: false))
    }

    func testSeveralSessionsOfOneSportOnOneDayCollapse() throws {
        let past = try XCTUnwrap(build().history.first)
        let rows = past.rows
        XCTAssertEqual(rows.count, 3, "Two runs on the 28th are one row")
        let two = rows[0]
        XCTAssertEqual(two.label, "Two runs, 3.73 mi")
        XCTAssertEqual(two.note, "50m")
        XCTAssertEqual(two.strain, "strain up to 11.0")
        let runsLens = try XCTUnwrap(build(lens: .runs).history.first?.rows.first)
        XCTAssertEqual(runsLens.label, "3.73 mi")
        XCTAssertEqual(runsLens.note, "2 runs · 50m")
        XCTAssertEqual(two.openId, "run-c", "The bigger run opens")
        XCTAssertEqual(two.day, "2026-11-28")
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
        XCTAssertEqual(walks.note, "35m")
        XCTAssertEqual(walks.strain, "strain up to 4.0")
    }

    func testRowsSplitIntoColumnsOnDayBoundaries() {
        func row(_ id: String, _ day: String) -> ActivityLogModel.Row {
            .init(id: id, day: day, label: "Run", note: nil, kind: .run, hard: false, openId: id)
        }
        let rows = [row("a", "d1"), row("b", "d1"), row("c", "d1"), row("d", "d2")]
        let (left, right) = ActivityScreen.splitRows(rows)
        XCTAssertEqual(left.map(\.id), ["a", "b", "c"], "Three rows of one day stay together")
        XCTAssertEqual(right.map(\.id), ["d"])
        // A week of one session starts on the left.
        let (only, none) = ActivityScreen.splitRows([row("a", "d1")])
        XCTAssertEqual(only.map(\.id), ["a"])
        XCTAssertTrue(none.isEmpty)
        let (first, second) = ActivityScreen.splitRows([row("a", "d1"), row("b", "d2"), row("c", "d3")])
        XCTAssertEqual(first.map(\.id), ["a", "b"], "The leading column takes the extra")
        XCTAssertEqual(second.map(\.id), ["c"])
    }

    // MARK: Week headings

    func testWeekHeadingSummaries() throws {
        let heading = try XCTUnwrap(build().history.first).heading
        XCTAssertEqual(heading.title, "November 23 to 29")
        XCTAssertEqual(heading.summary, "4 sessions · 8.7 mi · recovery 58%")
        let runs = try XCTUnwrap(build(lens: .runs).history.first).heading
        XCTAssertEqual(runs.summary, "3 runs · 8.7 mi")
        let other = try XCTUnwrap(build(lens: .other).history.first).heading
        XCTAssertEqual(other.summary, "1 session · 30m", "Recorded walks sit under Other")
    }

    func testAWeekWithoutRunningHasNoDistanceClause() {
        let week = ActivityPayload.Week(
            start: "2026-11-16", end: "2026-11-22",
            sessions: [ActivityFixtures.session("a", "2026-11-18", "weightlifting", seconds: 2400, strain: 9)],
            totals: .init(sessions: 1, durationSec: 2400, runDistanceM: 0), recoveryAvg: nil, sleepAvgHours: nil)
        let heading = ActivityLogBuilder.weekHeading(week, filtered: week.sessions, lens: .all, context: context)
        XCTAssertEqual(heading.summary, "1 session · 40m", "No running: the time stands in for the distance")
        XCTAssertFalse(heading.opensRecovery, "No recovery in the line, nothing to open")
    }

    func testAWeekOfOneRunIsWrittenAsThatRunIs() {
        let run = ActivityFixtures.session("a", "2026-11-18", "running", seconds: 2220, meters: 6646, strain: 9)
        let week = ActivityPayload.Week(
            start: "2026-11-16", end: "2026-11-22", sessions: [run],
            totals: .init(sessions: 1, durationSec: 2220, runDistanceM: 6646), recoveryAvg: nil, sleepAvgHours: nil)
        let heading = ActivityLogBuilder.weekHeading(week, filtered: week.sessions, lens: .runs, context: context)
        XCTAssertEqual(heading.summary, "1 run · 4.13 mi", "The same figure as the run's own row under it")
        XCTAssertEqual(ActivityLogBuilder.weekHeading(week, filtered: week.sessions, lens: .all, context: context).summary,
                       "1 session · 4.13 mi")
    }

    func testFilteredLensSkipsWeeksWithNoMatch() {
        // Other is everything but running: last week's soccer and walk, and the week before's walk.
        let model = build(lens: .other)
        XCTAssertEqual(model.heroRows.map(\.label), ["Soccer", "Walk"])
        XCTAssertEqual(model.history.map(\.id), ["2026-11-23"])
        let runsOnly = ActivityFixtures.payload()
        let noOther = ActivityPayload(
            today: runsOnly.today,
            weeks: runsOnly.weeks.map { w in
                .init(start: w.start, end: w.end, isCurrent: w.isCurrent,
                      sessions: w.sessions.filter { ActivitySport($0.sport) == .run }, totals: w.totals)
            },
            runDistanceByWeek: runsOnly.runDistanceByWeek, records: runsOnly.records, year: runsOnly.year,
            nextBefore: nil)
        XCTAssertEqual(build(lens: .other, payload: noOther).history.count, 0)
    }

    // MARK: Steps lens

    func testStepsLensIsDailyWalkingNotSessions() throws {
        let model = build(lens: .steps)
        XCTAssertEqual(ActivityLens.allCases.map(\.title), ["All sessions", "Runs", "Steps", "Other"])
        // This week has today's count, so it is the hero.
        XCTAssertEqual(model.hero.figure, "4,210")
        XCTAssertNil(model.hero.unit, "The caption names the unit; the figure stays narrow")
        XCTAssertEqual(model.hero.lead, "Steps a day, this week")
        XCTAssertEqual(model.hero.quiet, "4,210 steps · 1.9 mi")
        XCTAssertFalse(model.heroIsPastWeek)
        XCTAssertEqual(model.heroRows.map(\.label), ["4,210 steps"])
        XCTAssertEqual(model.heroRows.first?.note, "1.9 mi")
        XCTAssertNil(model.heroRows.first?.openId, "A day of steps opens nothing")

        let last = try XCTUnwrap(model.history.first)
        XCTAssertEqual(last.heading.title, "November 30 to December 6")
        XCTAssertEqual(last.heading.summary, "Average 11,486 a day · 39.0 mi")
        XCTAssertEqual(last.heading.opens, .steps)
        XCTAssertEqual(last.rows.map(\.dayNumber), ["6", "5", "4", "3", "2", "1", "30"], "Newest day first")
        XCTAssertEqual(last.rows.map(\.hard), [true, true, false, true, false, false, true], "10,000+ days are bold")
        XCTAssertEqual(model.history.count, 2)
        XCTAssertNil(model.history[1].rows.first?.note, "No distance, no note")
    }

    func testStepsLandformIsTheWeeklyDailyAverage() throws {
        let landform = try XCTUnwrap(build(lens: .steps).landform)
        XCTAssertEqual(landform.days, 12)
        XCTAssertEqual(landform.samples.count, 11, "The week with no data is a gap")
        XCTAssertEqual(landform.samples.last?.value, 4210)
        XCTAssertTrue(landform.partialLast)
        XCTAssertEqual(landform.endLabel, "This week")
        XCTAssertEqual(landform.readings.readings.last?.valueText, "4,210 a day")
        XCTAssertEqual(landform.averageLabel?.hasPrefix("Average "), true)
    }

    func testStepsLensWithoutHealthDataSaysWhereStepsComeFrom() {
        let p = ActivityFixtures.payload()
        let bare = ActivityPayload(
            today: p.today,
            weeks: p.weeks.map { .init(start: $0.start, end: $0.end, isCurrent: $0.isCurrent, sessions: $0.sessions, totals: $0.totals) },
            runDistanceByWeek: p.runDistanceByWeek, records: p.records, year: p.year, nextBefore: nil)
        let model = build(lens: .steps, payload: bare)
        XCTAssertEqual(model.heroRows.map(\.label), ["No step data yet. Connect Apple Health in Settings."])
        XCTAssertNil(model.landform)
        XCTAssertTrue(model.history.isEmpty)
    }

    func testPayloadDecodesStepsAndToleratesTheirAbsence() throws {
        let json = """
        {"today":"2026-12-07","weeks":[{"start":"2026-12-07","end":"2026-12-13","is_current":true,"sessions":[],
         "totals":{"sessions":0,"duration_sec":0,"run_distance_m":0},"recovery_avg":null,"sleep_avg_hours":null,
         "steps":[{"date":"2026-12-07","steps":4210,"distance_m":3100},{"date":"2026-12-08","steps":10,"distance_m":null}]}],
         "run_distance_by_week":[],"steps_by_week":[{"start":"2026-12-07","avg_steps":2110},{"start":"2026-11-30","avg_steps":null}],
         "records":{"longest_run":null,"biggest_run_week":null},
         "year":{"year":2026,"sessions":0,"duration_sec":0,"run_distance_m":0,"sports":[],"previous_year_sessions":0},
         "next_before":null}
        """
        let payload = try JSONDecoder().decode(ActivityPayload.self, from: Data(json.utf8))
        XCTAssertEqual(payload.weeks[0].steps, [.init(date: "2026-12-07", steps: 4210, distanceM: 3100),
                                                .init(date: "2026-12-08", steps: 10, distanceM: nil)])
        XCTAssertEqual(payload.stepsByWeek.map(\.avgSteps), [2110, nil])

        // A server that predates steps.
        let old = json.replacingOccurrences(of: #","steps_by_week":[{"start":"2026-12-07","avg_steps":2110},{"start":"2026-11-30","avg_steps":null}]"#, with: "")
        let legacy = try JSONDecoder().decode(ActivityPayload.self, from: Data(old.utf8))
        XCTAssertTrue(legacy.stepsByWeek.isEmpty)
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

    // MARK: Folded pager

    func testPagerSettlesOnTheNearestPageOrTheFlickedOne() {
        typealias P = HorizontalPager<ActivityLens, EmptyView>
        // Less than half a page, no flick: back where it started.
        XCTAssertEqual(P.settle(index: 1, count: 4, width: 400, translation: -150, predicted: -160), 1)
        // Past half a page, or a flick that would carry it there.
        XCTAssertEqual(P.settle(index: 1, count: 4, width: 400, translation: -230, predicted: -240), 2)
        XCTAssertEqual(P.settle(index: 1, count: 4, width: 400, translation: -60, predicted: -420), 2)
        XCTAssertEqual(P.settle(index: 1, count: 4, width: 400, translation: 60, predicted: 420), 0)
        // Never past the first or last page.
        XCTAssertEqual(P.settle(index: 0, count: 4, width: 400, translation: 300, predicted: 600), 0)
        XCTAssertEqual(P.settle(index: 3, count: 4, width: 400, translation: -300, predicted: -600), 3)
    }

    func testPagerGivesOnlyAThirdPastItsEnds() {
        typealias P = HorizontalPager<ActivityLens, EmptyView>
        XCTAssertEqual(P.resisted(90, index: 0, count: 4, width: 400), 30)
        XCTAssertEqual(P.resisted(-90, index: 3, count: 4, width: 400), -30)
        XCTAssertEqual(P.resisted(-90, index: 0, count: 4, width: 400), -90)
    }
}
