import XCTest
@testable import Coach

final class TodayCopyTests: XCTestCase {
    private var ctx: TodayCopyContext {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return TodayCopyContext(locale: Locale(identifier: "en_US"), calendar: calendar)
    }

    private func date(_ key: String) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.date(from: key)!
    }

    /// A moderate morning with everything known; tests change one thing at a time.
    private func facts(_ edit: (inout TodayFacts) -> Void = { _ in }) -> TodayFacts {
        var f = TodayFacts(
            score: 52, scoreDate: date("2026-12-07"), isFallback: false, recoveryAverage: 61,
            sleepHours: 6.1, sleepNeedHours: 8.4,
            hrv: 41, hrvChange: -1, hrvAverage: 43, rhr: 58, rhrChange: 1, rhrAverage: 59,
            strain: 17.2, strainDay: date("2026-12-06"), hardest: .since(date("2026-03-09")), hasBrief: true,
            stepsToday: 812, stepsYesterday: 6240,
            yesterdayWorkouts: [.init(sport: "soccer", distanceM: nil, durationSec: 3600),
                                .init(sport: "running", distanceM: 6_840, durationSec: 3000)],
            yesterday: date("2026-12-06"))
        edit(&f)
        return f
    }

    // MARK: Hero

    func testModerateHeroNamesTheStateAndWhatDroveIt() {
        let hero = TodayCopy.hero(facts(), context: ctx)
        XCTAssertEqual(hero.figure, "52")
        XCTAssertEqual(hero.lead, "Moderate recovery.")
        XCTAssertEqual(hero.rest, "Soccer and a 4.25-mile run on Sunday, then 6.1 hours of sleep.")
        XCTAssertEqual(hero.quiet, "9 below your 30-day average.")
        XCTAssertTrue(hero.hasReading)
    }

    func testHighAndLowBandNames() {
        XCTAssertEqual(TodayCopy.hero(facts { $0.score = 92 }, context: ctx).lead, "High recovery.")
        XCTAssertEqual(TodayCopy.hero(facts { $0.score = 30 }, context: ctx).lead, "Low recovery.")
        XCTAssertEqual(TodayCopy.hero(facts { $0.score = 67 }, context: ctx).lead, "High recovery.")
        XCTAssertEqual(TodayCopy.hero(facts { $0.score = 33 }, context: ctx).lead, "Low recovery.")
    }

    func testComparisonSaysAboveBelowOrInLine() {
        XCTAssertEqual(TodayCopy.comparison(score: 92, average: 56, context: ctx), "36 above your 30-day average.")
        XCTAssertEqual(TodayCopy.comparison(score: 30, average: 60, context: ctx), "30 below your 30-day average.")
        XCTAssertEqual(TodayCopy.comparison(score: 57.4, average: 56.6, context: ctx), "In line with your 30-day average.")
        XCTAssertNil(TodayCopy.comparison(score: 52, average: nil, context: ctx), "no baseline, no comparison")
    }

    func testNoReadingYetSaysSoAndShowsNoPercentSign() {
        let hero = TodayCopy.hero(facts { $0.score = nil; $0.scoreDate = nil }, context: ctx)
        XCTAssertEqual(hero.figure, "—")
        XCTAssertEqual(hero.lead, "No reading yet.")
        XCTAssertFalse(hero.hasReading)
        XCTAssertNil(hero.quiet)
    }

    func testFallbackLabelsTheLatestDayByName() {
        let hero = TodayCopy.hero(facts { $0.isFallback = true; $0.scoreDate = date("2026-12-06") }, context: ctx)
        XCTAssertEqual(hero.lead, "Today’s reading hasn’t arrived.")
        XCTAssertEqual(hero.rest, "This is Sunday’s: moderate recovery.")
        XCTAssertEqual(TodayCopy.landformEnd(facts { $0.isFallback = true; $0.scoreDate = date("2026-12-06") }, context: ctx), "Sunday")
        XCTAssertEqual(TodayCopy.landformEnd(facts(), context: ctx), "Today")
    }

    func testDriversCoverMissingSleepAndNoWorkouts() {
        XCTAssertEqual(TodayCopy.drivers(facts { $0.sleepHours = nil }, context: ctx),
                       "Soccer and a 4.25-mile run on Sunday.")
        XCTAssertEqual(TodayCopy.drivers(facts { $0.yesterdayWorkouts = [] }, context: ctx),
                       "No workouts on Sunday, then 6.1 hours of sleep.")
        XCTAssertEqual(TodayCopy.drivers(facts { $0.yesterdayWorkouts = nil }, context: ctx), "6.1 hours of sleep.")
        XCTAssertNil(TodayCopy.drivers(facts { $0.yesterdayWorkouts = nil; $0.sleepHours = nil }, context: ctx),
                     "nothing known, nothing claimed")
    }

    func testWorkoutPhrasesAreTrueToTheSessions() {
        func phrase(_ sessions: [TodayFacts.Workout]) -> String { TodayCopy.workoutPhrase(sessions, context: ctx) }
        XCTAssertEqual(phrase([.init(sport: "yoga", distanceM: nil, durationSec: 1800)]), "Yoga")
        XCTAssertEqual(phrase([.init(sport: "running", distanceM: 5000, durationSec: 1700)]), "A 3.11-mile run")
        XCTAssertEqual(phrase([.init(sport: "running", distanceM: 5000, durationSec: nil),
                               .init(sport: "running", distanceM: 5000, durationSec: nil)]), "2 runs, 6.21 miles")
        XCTAssertEqual(phrase([.init(sport: "functional_fitness", distanceM: nil, durationSec: nil),
                               .init(sport: "walking", distanceM: 1609.344, durationSec: nil),
                               .init(sport: "yoga", distanceM: nil, durationSec: nil)]),
                       "Functional fitness, a 1-mile walk and Yoga")
        XCTAssertEqual(phrase([.init(sport: nil, distanceM: nil, durationSec: nil)]), "Workout")
    }

    func testMetricUnitsUseKilometres() {
        let metric = TodayCopyContext(locale: Locale(identifier: "en_GB"), calendar: ctx.calendar)
        XCTAssertEqual(TodayCopy.workoutPhrase([.init(sport: "running", distanceM: 10_000, durationSec: nil)], context: metric),
                       "A 10-km run")
    }

    func testHoursTextIsSingularForOne() {
        XCTAssertEqual(TodayCopy.hoursText(1, context: ctx), "1 hour")
        XCTAssertEqual(TodayCopy.hoursText(7.04, context: ctx), "7 hours")
        XCTAssertEqual(TodayCopy.hoursText(6.06, context: ctx), "6.1 hours")
    }

    // MARK: Rows

    func testSleepRowAgainstNeed() {
        let row = TodayCopy.sleepRow(facts(), context: ctx)
        XCTAssertEqual(row.figure, .value("6.1", unit: "h"))
        XCTAssertEqual(row.label, "Sleep")
        XCTAssertEqual(row.note, "Against a need of 8.4 h")
    }

    func testSleepRowWithoutNeedOrWithoutSleep() {
        XCTAssertEqual(TodayCopy.sleepRow(facts { $0.sleepNeedHours = nil }, context: ctx).note, "Last night")
        let missing = TodayCopy.sleepRow(facts { $0.sleepHours = nil }, context: ctx)
        XCTAssertEqual(missing.figure, .value("—"))
        XCTAssertEqual(missing.note, "Not recorded yet")
    }

    func testVitalRowsSayChangeAndAverage() {
        XCTAssertEqual(TodayCopy.hrvRow(facts(), context: ctx).note, "Down 1. Your average is 43.")
        XCTAssertEqual(TodayCopy.rhrRow(facts(), context: ctx).note, "Up 1. Your average is 59.")
        XCTAssertEqual(TodayCopy.hrvRow(facts(), context: ctx).figure, .value("41", unit: "ms"))
        XCTAssertEqual(TodayCopy.rhrRow(facts(), context: ctx).figure, .value("58", unit: "bpm"))
    }

    func testVitalRowsOmitWhatIsNotKnown() {
        XCTAssertEqual(TodayCopy.hrvRow(facts { $0.hrvChange = nil }, context: ctx).note, "Your average is 43.")
        XCTAssertEqual(TodayCopy.hrvRow(facts { $0.hrvAverage = nil }, context: ctx).note, "Down 1.")
        XCTAssertNil(TodayCopy.hrvRow(facts { $0.hrvChange = nil; $0.hrvAverage = nil }, context: ctx).note)
        XCTAssertEqual(TodayCopy.hrvRow(facts { $0.hrvChange = 0 }, context: ctx).note, "Same as yesterday. Your average is 43.")
        XCTAssertEqual(TodayCopy.hrvRow(facts { $0.hrvChange = 0.3 }, context: ctx).note, "Barely changed. Your average is 43.")
        let none = TodayCopy.hrvRow(facts { $0.hrv = nil }, context: ctx)
        XCTAssertEqual(none.figure, .value("—"))
        XCTAssertEqual(none.note, "No reading yet")
    }

    func testStrainRowNamesYesterdayAndTheHardestDaySince() {
        let now = date("2026-12-07")
        let row = TodayCopy.strainRow(facts(), now: now, context: ctx)
        XCTAssertEqual(row.figure, .value("17.2"))
        XCTAssertEqual(row.label, "Strain on Sunday")
        XCTAssertEqual(row.note, "Hardest day since Mar 9")
    }

    func testHardestNoteNeedsAGapOrARecord() {
        let now = date("2026-12-07")
        XCTAssertNil(TodayCopy.strainRow(facts { $0.hardest = .since(date("2026-12-01")) }, now: now, context: ctx).note,
                     "a day matched last week is not notable")
        XCTAssertEqual(TodayCopy.strainRow(facts { $0.hardest = .since(date("2026-11-22")) }, now: now, context: ctx).note,
                       "Hardest day since Nov 22")
        XCTAssertEqual(TodayCopy.strainRow(facts { $0.hardest = .record }, now: now, context: ctx).note, "Hardest day on record")
        XCTAssertNil(TodayCopy.strainRow(facts { $0.hardest = .unknown }, now: now, context: ctx).note)
        XCTAssertEqual(TodayCopy.strainRow(facts { $0.hardest = .since(date("2025-03-09")) }, now: now, context: ctx).note,
                       "Hardest day since Mar 9, 2025")
    }

    func testStrainRowWhenNotRecordedOrOnAnOlderServer() {
        let missing = TodayCopy.strainRow(facts { $0.strain = nil }, now: date("2026-12-07"), context: ctx)
        XCTAssertEqual(missing.figure, .value("—"))
        XCTAssertEqual(missing.note, "Not recorded")
        let older = TodayCopy.strainRow(facts { $0.hasBrief = false }, now: date("2026-12-07"), context: ctx)
        XCTAssertEqual(older.label, "Latest strain")
        XCTAssertNil(older.note)
    }

    func testStepsRowSoFarWithYesterday() {
        let row = TodayCopy.stepsRow(facts(), context: ctx)
        XCTAssertEqual(row.figure, .value("812"))
        XCTAssertEqual(row.label, "Steps so far today")
        XCTAssertEqual(row.note, "6,240 yesterday")
        let none = TodayCopy.stepsRow(facts { $0.stepsToday = nil; $0.stepsYesterday = nil }, context: ctx)
        XCTAssertEqual(none.figure, .value("—"), "no steps yet is not zero steps")
        XCTAssertNil(none.note)
    }

    func testWorkoutRowShowsDistanceOrDuration() throws {
        let run = StrainPayload.TodayWorkout.fixture(id: "r", sport: "running", durationSec: 1800, distanceM: 5000, avgHr: 150, strain: 11)
        let built = TodayCopy.workoutRow(run, context: ctx)
        XCTAssertEqual(built.row.figure, .value("3.11", unit: "mi"))
        XCTAssertEqual(built.row.label, "Running")
        XCTAssertTrue(built.hard, "strain 10 and up is a hard session")
        XCTAssertTrue(try XCTUnwrap(built.row.note).contains("30m"))

        let yoga = StrainPayload.TodayWorkout.fixture(id: "y", sport: "yoga", durationSec: 2700, distanceM: nil, avgHr: nil, strain: 4)
        let quiet = TodayCopy.workoutRow(yoga, context: ctx)
        XCTAssertEqual(quiet.row.figure, .value("45", unit: "min"))
        XCTAssertFalse(quiet.hard)

        let bare = TodayCopy.workoutRow(.fixture(id: "b", sport: nil, durationSec: nil, distanceM: nil, avgHr: nil, strain: nil), context: ctx)
        XCTAssertEqual(bare.row.figure, .value("—"))
        XCTAssertEqual(bare.row.label, "Workout")
    }

    // MARK: Landform labels

    func testLandformLabels() {
        XCTAssertEqual(TodayCopy.averageLabel(61.2, context: ctx), "Average 61")
        XCTAssertNil(TodayCopy.averageLabel(nil, context: ctx))
        XCTAssertEqual(TodayCopy.landformStart(now: date("2026-12-07"), context: ctx), "Nov 8")
    }

    // MARK: Building facts from the payload

    func testFactsFromAServerWithoutTheBriefStillWork() throws {
        let json = """
        {"data_date":"2026-12-07","is_fallback":false,
         "recovery_hero":{"score":52,"hrv_ms":41,"rhr_bpm":58,"updated_at":null},
         "kpi":[{"key":"sleep","label":"Sleep","value":6.1,"unit":"h","precision":1,"delta":null,"href":"/sleep","color_hex":"#000000"},
                {"key":"hrv","label":"HRV","value":41,"unit":"ms","precision":0,"delta":{"label":"↓ 1 ms vs yesterday","dir":"down"},"href":"/recovery","color_hex":"#000000"}],
         "prs":{},"recovery_trend":[]}
        """
        let payload = try JSONDecoder().decode(DashboardPayload.self, from: Data(json.utf8))
        XCTAssertNil(payload.brief)
        let f = TodayFacts(payload: payload, now: date("2026-12-07"), calendar: ctx.calendar)
        XCTAssertFalse(f.hasBrief)
        XCTAssertEqual(f.sleepHours, 6.1)
        XCTAssertEqual(f.hrvChange, -1)
        XCTAssertNil(f.yesterdayWorkouts)
        XCTAssertEqual(TodayCopy.hero(f, context: ctx).rest, "6.1 hours of sleep.")
    }

    func testFactsFromTheBrief() throws {
        let json = """
        {"data_date":"2026-12-07","is_fallback":false,
         "recovery_hero":{"score":52,"hrv_ms":41,"rhr_bpm":58,"updated_at":null},
         "kpi":[],"prs":{},"recovery_trend":[],
         "brief":{"sleep_need_hours":8.4,"hrv_avg_30d":43.2,"rhr_avg_30d":59.2,"steps_today":812,
                  "yesterday":{"date":"2026-12-06","strain":17.2,"hardest_since":"2026-03-09","hardest_on_record":false,
                               "steps":6240,"workouts":[{"sport":"soccer","distance_m":null,"duration_sec":3600}]}}}
        """
        let payload = try JSONDecoder().decode(DashboardPayload.self, from: Data(json.utf8))
        let f = TodayFacts(payload: payload, now: date("2026-12-07"), calendar: ctx.calendar)
        XCTAssertTrue(f.hasBrief)
        XCTAssertEqual(f.sleepNeedHours, 8.4)
        XCTAssertEqual(f.hrvAverage, 43.2)
        XCTAssertEqual(f.strain, 17.2)
        XCTAssertEqual(f.stepsYesterday, 6240)
        XCTAssertEqual(f.hardest, .since(date("2026-03-09")))
        XCTAssertEqual(f.yesterdayWorkouts?.count, 1)
    }

    func testAMalformedBriefNeverBreaksTheDashboard() throws {
        let json = """
        {"data_date":null,"is_fallback":false,"recovery_hero":{"score":null,"hrv_ms":null,"rhr_bpm":null,"updated_at":null},
         "kpi":[],"prs":{},"recovery_trend":[],"brief":{"yesterday":{"strain":"x"}}}
        """
        let payload = try JSONDecoder().decode(DashboardPayload.self, from: Data(json.utf8))
        XCTAssertNil(payload.brief)
    }

    func testAnalysisLinkTitle() {
        let utc = ctx.calendar
        XCTAssertNil(DashboardView.analysisTitle(nil, calendar: utc))
        XCTAssertNil(DashboardView.analysisTitle(.init(text: "  ", createdAt: nil, isStale: false), calendar: utc))
        XCTAssertEqual(DashboardView.analysisTitle(.init(text: "x", createdAt: nil, isStale: false), calendar: utc), "Last analysis")
        XCTAssertEqual(DashboardView.analysisTitle(.init(text: "x", createdAt: "2026-12-03T09:00:00Z", isStale: false),
                                                    calendar: utc, locale: Locale(identifier: "en_US")), "Last analysis, Dec 3")
        let now = ISO8601DateFormatter().string(from: Date())
        XCTAssertEqual(DashboardView.analysisTitle(.init(text: "x", createdAt: now, isStale: false)), "Today’s analysis")
        // The short form carries no date.
        XCTAssertNil(DashboardView.analysisTitle(nil, short: true, calendar: utc))
        XCTAssertEqual(DashboardView.analysisTitle(.init(text: "x", createdAt: "2026-12-03T09:00:00Z", isStale: false),
                                                   short: true, calendar: utc, locale: Locale(identifier: "en_US")), "Last analysis")
        XCTAssertEqual(DashboardView.analysisTitle(.init(text: "x", createdAt: now, isStale: false), short: true), "Analysis")
    }
}

extension StrainPayload.TodayWorkout {
    /// A workout for tests, built through its decoder.
    static func fixture(id: String, sport: String?, durationSec: Double?, distanceM: Double?,
                        avgHr: Double?, strain: Double?) -> StrainPayload.TodayWorkout {
        func num(_ v: Double?) -> String { v.map { "\($0)" } ?? "null" }
        let json = """
        {"id":"\(id)","sport":\(sport.map { "\"\($0)\"" } ?? "null"),"start_time_iso":null,
         "duration_sec":\(num(durationSec)),"distance_m":\(num(distanceM)),"avg_hr":\(num(avgHr)),
         "max_hr":null,"strain":\(num(strain))}
        """
        return try! JSONDecoder().decode(StrainPayload.TodayWorkout.self, from: Data(json.utf8))
    }
}
