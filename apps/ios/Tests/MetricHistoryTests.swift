import XCTest
@testable import Coach

final class MetricHistoryTests: XCTestCase {
    private let en = Locale(identifier: "en_US")
    private var today: CalendarDay { CalendarDay(key: ActivityFixtures.today)! }

    /// `count` days ending on today, all `base`, with today's value replaced.
    private func flat(_ count: Int, base: Double, todayValue: Double? = nil, unit: String? = "%", decimals: Int = 0) -> MetricSeries {
        let points = (0..<count).map { i -> MetricPoint in
            let isToday = i == count - 1
            return MetricPoint(day: today.adding(days: -(count - 1 - i)), value: isToday ? (todayValue ?? base) : base)
        }
        return MetricSeries(points: points, unit: unit, decimals: decimals)
    }

    func testRecoveryThirtyDays() throws {
        let model = try XCTUnwrap(MetricHistoryBuilder.build(kind: .recovery, window: .d30, series: flat(30, base: 50, todayValue: 80),
                                                              related: [], today: today, locale: en))
        XCTAssertEqual(model.hero.figure, "80")
        XCTAssertEqual(model.hero.unit, "%")
        XCTAssertEqual(model.hero.lead, "Today")
        XCTAssertEqual(model.hero.rest, "30-day average of 51%.")
        XCTAssertEqual(model.hero.comparison, "High. 29 points above average.")
        XCTAssertEqual(model.rows.map(\.label), ["Best day", "Lowest day", "High days, 67 and up"])
        XCTAssertEqual(model.rows[0].figure, "80")
        XCTAssertEqual(model.rows[0].note, "Monday, December 7")
        XCTAssertEqual(model.rows[1].figure, "50")
        XCTAssertEqual(model.rows[1].note, "Sunday, November 8", "The earliest of equal lows")
        XCTAssertEqual(model.rows[2].figure, "1")
        XCTAssertEqual(model.rows[2].note, "29 moderate, 0 low")
        XCTAssertEqual(model.days, 30)
        XCTAssertEqual(model.samples.count, 30)
        XCTAssertEqual(model.samples.first?.day, 0)
        XCTAssertEqual(model.samples.last?.day, 29)
        XCTAssertEqual(model.startLabel, "Nov 8")
        XCTAssertEqual(model.endLabel, "Today")
        XCTAssertEqual(model.averageLabel, "Average 51")
        // No related vitals: the series fills the second column itself.
        XCTAssertEqual(model.vitals.map(\.label), ["Last 7 days", "Days recorded"])
        XCTAssertEqual(model.vitals[0].figure, "54")
        XCTAssertEqual(model.vitals[0].note, "3 points above average")
        XCTAssertEqual(model.vitals[1].figure, "30")
        XCTAssertEqual(model.vitals[1].unit, "of 30")
        XCTAssertEqual(model.vitals[1].note, "Every day has a reading")
    }

    func testRecoveryBalancesThreeAndThree() throws {
        let hrv = MetricHistoryBuilder.Related(label: "Heart rate variability", series: flat(30, base: 60, unit: "ms"))
        let rhr = MetricHistoryBuilder.Related(label: "Resting heart rate", series: flat(30, base: 55, unit: "bpm"))
        let model = try XCTUnwrap(MetricHistoryBuilder.build(kind: .recovery, window: .d30, series: flat(30, base: 50),
                                                              related: [hrv, rhr], today: today, locale: en))
        XCTAssertEqual(model.rows.count, 3)
        XCTAssertEqual(model.vitals.map(\.label), ["Heart rate variability", "Resting heart rate", "Last 7 days"])
        XCTAssertEqual(model.vitals[2].note, "On the 30-day average")
    }

    func testGreenStreakIsTheLongestRunOfHighDays() throws {
        var series = flat(30, base: 50)
        for i in 10..<15 { series.points[i].value = 80 }   // Nov 18 to 22
        for i in 20..<22 { series.points[i].value = 70 }
        let model = try XCTUnwrap(MetricHistoryBuilder.build(kind: .recovery, window: .d30, series: series, related: [],
                                                              today: today, locale: en))
        let streak = try XCTUnwrap(model.vitals.first { $0.id == "streak" })
        XCTAssertEqual(streak.label, "Longest green streak")
        XCTAssertEqual(streak.figure, "5")
        XCTAssertEqual(streak.unit, "days")
        XCTAssertEqual(streak.note, "Nov 18 to 22")
        XCTAssertEqual(MetricHistoryBuilder.longestStreak(series.points, where: { $0 >= 67 })?.count, 5)
        XCTAssertNil(MetricHistoryBuilder.longestStreak(series.points, where: { $0 > 100 }))
    }

    func testRecoveryNinetyDaysComparesTheLastThirty() throws {
        let points = (0..<90).map { i in MetricPoint(day: today.adding(days: -(89 - i)), value: i < 60 ? 60 : 40) }
        let model = try XCTUnwrap(MetricHistoryBuilder.build(kind: .recovery, window: .d90,
                                                              series: MetricSeries(points: points, unit: "%"),
                                                              related: [], today: today, locale: en))
        XCTAssertEqual(model.hero.figure, "40")
        XCTAssertEqual(model.hero.rest, "90-day average of 53%.")
        XCTAssertEqual(model.hero.comparison, "Moderate. The last 30 days ran 13 points lower.")
        XCTAssertEqual(model.samples.count, 90)
        XCTAssertEqual(model.days, 90)
        XCTAssertEqual(model.rows[2].figure, "0")
    }

    func testThirtyDayWindowIgnoresOlderDays() throws {
        var series = flat(40, base: 70)
        series.points[0].value = 5
        let model = try XCTUnwrap(MetricHistoryBuilder.build(kind: .recovery, window: .d30, series: series, related: [],
                                                              today: today, locale: en))
        XCTAssertEqual(model.hero.figure, "70")
        XCTAssertEqual(model.samples.count, 30)
        XCTAssertEqual(model.hero.comparison, "High. On average.")
    }

    func testNoReadingsInTheWindowMeansNoPage() {
        XCTAssertNil(MetricHistoryBuilder.build(kind: .recovery, window: .d30, series: MetricSeries(points: [], unit: "%"),
                                                 related: [], today: today))
        let old = MetricSeries(points: [MetricPoint(day: today.adding(days: -60), value: 50)], unit: "%")
        XCTAssertNil(MetricHistoryBuilder.build(kind: .recovery, window: .d30, series: old, related: [], today: today))
    }

    func testLatestReadingFromAnEarlierDayIsNamed() throws {
        let points = (0..<20).map { MetricPoint(day: today.adding(days: -(21 - $0)), value: 8_000) }
        let model = try XCTUnwrap(MetricHistoryBuilder.build(kind: .steps, window: .d30,
                                                              series: MetricSeries(points: points, unit: nil),
                                                              related: [], today: today, locale: en))
        XCTAssertEqual(model.hero.figure, "—")
        XCTAssertEqual(model.hero.lead, "Today · No reading")
        XCTAssertEqual(model.hero.rest, "30-day average of 8,000.")
        XCTAssertEqual(model.endLabel, "Today", "The axis ends today even if the last reading was December 5")
        XCTAssertEqual(model.samples.last?.day, 27)
    }

    func testSleepDurationsReadInHours() throws {
        let series = MetricSeries(points: flat(30, base: 7.5).points, unit: nil, isDuration: true)
        let model = try XCTUnwrap(MetricHistoryBuilder.build(kind: .sleep, window: .d30, series: series, related: [],
                                                              today: today, locale: en))
        XCTAssertEqual(model.hero.figure, "7.5")
        XCTAssertEqual(model.hero.unit, "h")
        XCTAssertEqual(model.rows.map(\.label), ["Longest night", "Shortest night", "Last 7 days"])
        XCTAssertEqual(model.rows[2].note, "On the 30-day average")
        XCTAssertEqual(model.vitals.map(\.label), ["Nights recorded"], "Flat nights have no streak above the average")
        XCTAssertEqual(model.rows[0].figure, "7.5")
        XCTAssertNil(model.rows.first { $0.id == "high" }, "Only recovery counts high days")
        XCTAssertEqual(model.hero.comparison, "On average.")
        let short = MetricSeries(points: flat(30, base: 0.5).points, unit: nil, isDuration: true)
        XCTAssertEqual(MetricHistoryBuilder.build(kind: .sleep, window: .d30, series: short, related: [], today: today)?.hero.unit, "min")
    }

    func testRelatedVitalsAreAveragedOverTheWindow() throws {
        let hrv = MetricHistoryBuilder.Related(label: "Heart rate variability", series: flat(30, base: 60, todayValue: 66, unit: "ms"))
        let rhr = MetricHistoryBuilder.Related(label: "Resting heart rate", series: MetricSeries(points: [], unit: "bpm"))
        let model = try XCTUnwrap(MetricHistoryBuilder.build(kind: .recovery, window: .d30, series: flat(30, base: 60),
                                                              related: [hrv, rhr], today: today, locale: en))
        XCTAssertFalse(model.vitals.contains { $0.label == "Resting heart rate" }, "A vital with no readings is left out")
        XCTAssertEqual(model.vitals[0].label, "Heart rate variability")
        XCTAssertEqual(model.vitals[0].figure, "60")
        XCTAssertEqual(model.vitals[0].unit, "ms")
        XCTAssertEqual(model.vitals[0].note, "Average. Today is 66.")
    }

    func testEveryKindHasWordsAndAPrompt() {
        for kind in MetricKind.allCases {
            XCTAssertFalse(kind.title.isEmpty)
            XCTAssertFalse(kind.topLabel.isEmpty)
            XCTAssertNotEqual(kind.topLabel, kind.bottomLabel)
            XCTAssertTrue(kind.coachPrompt.hasSuffix("?"), kind.coachPrompt)
        }
        XCTAssertEqual(MetricWindow.d30.days, 30)
        XCTAssertEqual(MetricWindow.d90.days, 90)
        XCTAssertEqual(MetricWindow.d90.title, "90 days")
    }

    func testSeriesFromATrendDropsDaysWithoutAReading() {
        let trend = [TrendPoint(date: "2026-12-05", raw: 61, ma7: nil, ma30: nil),
                     TrendPoint(date: "2026-12-06", raw: nil, ma7: nil, ma30: nil),
                     TrendPoint(date: "garbage", raw: 70, ma7: nil, ma30: nil),
                     TrendPoint(date: "2026-12-07", raw: 65, ma7: nil, ma30: nil)]
        let series = MetricSeries(trend: trend, unit: "ms")
        XCTAssertEqual(series.points.map(\.value), [61, 65])
        XCTAssertEqual(series.average, 63)
        XCTAssertEqual(MetricHistoryBuilder.daysAgo(CalendarDay(key: "2026-12-05")!, from: today), 2)
    }

    func testPastDayIsTheHeadlineAndLaterReadingsCannotLeakIntoAnySeries() throws {
        let end = CalendarDay(year: 2024, month: 2, day: 29)
        let series = MetricSeries(points: [
            .init(day: end.adding(days: -30), value: 10),
            .init(day: end.adding(days: -29), value: 20),
            .init(day: end, value: 40),
            .init(day: end.adding(days: 1), value: 99)
        ], unit: "ms")
        for window in MetricWindow.allCases {
            let model = try XCTUnwrap(MetricHistoryBuilder.build(
                kind: .hrv, window: window, series: series,
                related: [.init(label: "Related", series: series, kind: .rhr)], today: end, accountToday: today, locale: en))
            XCTAssertEqual(model.hero.figure, "40")
            XCTAssertEqual(model.hero.lead, "Thu, Feb 29, 2024")
            XCTAssertFalse(model.hero.rest?.contains("Today") ?? true)
            XCTAssertEqual(model.rows.first?.day, end)
            XCTAssertEqual(model.rows[1].day, end.adding(days: window == .d30 ? -29 : -30))
            XCTAssertEqual(model.vitals.first?.metric, .rhr)
            XCTAssertEqual(model.vitals.first?.figure, window == .d30 ? "30" : "23")
            XCTAssertEqual(model.samples.last?.day, window.days - 1)
            XCTAssertEqual(model.readings.readings.last?.figure, "40")
            XCTAssertEqual(model.endLabel, "Feb 29")
        }
    }

    func testHistoricalGapNeverSubstitutesYesterdayOrShowsItsRecoveryColor() throws {
        let day = today.adding(days: -1)
        let series = MetricSeries(points: [.init(day: day.adding(days: -1), value: 90)], unit: "%")
        let model = try XCTUnwrap(MetricHistoryBuilder.build(kind: .recovery, window: .d30, series: series,
                                                              related: [], today: day, accountToday: today, locale: en))
        XCTAssertEqual(model.hero.figure, "—")
        XCTAssertNil(model.hero.unit)
        XCTAssertTrue(model.hero.lead.contains("No reading"))
        XCTAssertEqual(model.fill, .ground)
        XCTAssertEqual(model.endLabel, day.monthDay(en))
        XCTAssertEqual(model.samples.last?.day, 28)
        XCTAssertEqual(model.average, 90)
    }

    func testTodayUsesTheDisplayedDayForStrainAndFallbackReadings() {
        let yesterday = Date().addingTimeInterval(-86400)
        var facts = TodayFacts()
        facts.strainDay = yesterday
        facts.scoreDate = yesterday
        XCTAssertEqual(facts.readingDay(for: .strain), CalendarDay.today(yesterday))
        XCTAssertNil(facts.readingDay(for: .sleep))
        XCTAssertEqual(facts.readingDay(for: .sleep, sleepDate: "2026-12-01")?.key, "2026-12-01")
        facts.isFallback = true
        for kind in [MetricKind.recovery, .hrv, .rhr] {
            XCTAssertEqual(facts.readingDay(for: kind), CalendarDay.today(yesterday))
        }
        XCTAssertNil(facts.readingDay(for: .steps))
    }

    func testAccountMidnightTracksTheShortDayAtSpringForward() throws {
        let day = CalendarDay(year: 2026, month: 3, day: 8)
        let clock = MetricClock(today: day, zone: try XCTUnwrap(TimeZone(identifier: "America/New_York")))
        let start = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-03-08T05:00:00Z"))
        let end = try XCTUnwrap(clock.nextMidnight(after: start))
        XCTAssertEqual(end.timeIntervalSince(start), 23 * 3600)
        XCTAssertFalse(clock.hasRolledOver(at: end.addingTimeInterval(-1)))
        XCTAssertTrue(clock.hasRolledOver(at: end))
    }

    func testDatedRequestDoesNotChangeUndatedClients() {
        XCTAssertEqual(DateRange.d30.query(end: nil), [URLQueryItem(name: "range", value: "30d")])
        for end in ["today", "2024-02-29"] {
            XCTAssertEqual(DateRange.d90.query(end: end), [
                URLQueryItem(name: "range", value: "90d"), URLQueryItem(name: "end", value: end)])
        }
    }
}
