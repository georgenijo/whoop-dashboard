import XCTest
@testable import Coach

/// The ground's scrub: which unit a finger is over, what is read out for it,
/// and when a touch is a scrub at all. All synthetic values.
final class LandformScrubTests: XCTestCase {
    private let en = Locale(identifier: "en_US")
    private let layout = LandformShape.Layout(
        size: CGSize(width: 455, height: 670), startX: -24, nowX: 424, band: 218, floor: 70)

    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .current
        return c
    }

    /// Monday, December 7, noon.
    private var now: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 12))! }

    // MARK: Snapping

    func testXSnapsToTheNearestUnit() {
        let step = (layout.nowX - layout.startX) / 29
        func unit(_ x: CGFloat) -> Int { LandformReadings.unit(atX: x, days: 30, layout: layout) }
        XCTAssertEqual(unit(layout.startX), 0)
        XCTAssertEqual(unit(layout.nowX), 29)
        XCTAssertEqual(unit(layout.startX + step * 10), 10)
        XCTAssertEqual(unit(layout.startX + step * 10 + step * 0.49), 10)
        XCTAssertEqual(unit(layout.startX + step * 10 + step * 0.51), 11)
    }

    func testXPastEitherEndStaysOnTheEndUnits() {
        XCTAssertEqual(LandformReadings.unit(atX: -500, days: 30, layout: layout), 0)
        XCTAssertEqual(LandformReadings.unit(atX: 9_000, days: 30, layout: layout), 29)
        XCTAssertEqual(LandformReadings.unit(atX: .nan, days: 30, layout: layout), 0)
    }

    func testAUnitsPointIsWhereItsXSnapsBack() {
        for days in [7, 12, 30, 90] {
            for unit in 0..<days {
                let x = LandformReadings.x(ofUnit: unit, days: days, layout: layout)
                XCTAssertEqual(LandformReadings.unit(atX: x, days: days, layout: layout), unit, "unit \(unit) of \(days)")
            }
        }
    }

    func testAGapSnapsToTheNearestReadingAndTheNewerOnATie() {
        let readings = LandformReadings(days: 10, readings: [3, 4, 8].map {
            .init(unit: $0, figure: "\($0)", unitText: nil, title: "")
        })
        XCTAssertEqual(readings.reading(nearestToUnit: 5)?.unit, 4)
        XCTAssertEqual(readings.reading(nearestToUnit: 6)?.unit, 8, "5 and 6 are 2 from 4 and 8: the newer wins at 6")
        XCTAssertEqual(readings.reading(nearestToUnit: 0)?.unit, 3)
        XCTAssertEqual(readings.reading(nearestToUnit: 9)?.unit, 8)
        XCTAssertNil(LandformReadings(days: 10, readings: []).reading(nearestToUnit: 4))
    }

    // MARK: Wording

    func testValueTextHasItsUnit() {
        func text(_ figure: String, _ unit: String?) -> String {
            LandformReadings.Reading(unit: 0, figure: figure, unitText: unit, title: "").valueText
        }
        XCTAssertEqual(text("63", "%"), "63%")
        XCTAssertEqual(text("8.4", "mi"), "8.4 mi")
        XCTAssertEqual(text("41", "ms"), "41 ms")
        XCTAssertEqual(text("6,240", nil), "6,240")
    }

    func testTodaysReadingIsTheRawScoreAndTheDay() {
        // Alternating days, so a smoothed value would be far from either.
        let trend = (0..<30).map { i -> TrendPoint in
            let date = calendar.date(byAdding: .day, value: i - 29, to: now)!
            return TrendPoint(date: ChartDate.key(date), raw: i % 2 == 0 ? 90.4 : 20.6, ma7: nil, ma30: nil)
        }
        let readings = TodayLandform.readings(trend: trend, now: now, calendar: calendar, locale: en)
        XCTAssertEqual(readings.days, 30)
        XCTAssertEqual(readings.readings.count, 30)
        let newest = readings.reading(nearestToUnit: 29)
        XCTAssertEqual(newest?.valueText, "21%", "index 29 is odd: 20.6")
        XCTAssertEqual(newest?.title, "Mon, Dec 7")
        let thursday = readings.reading(nearestToUnit: 18)
        XCTAssertEqual(thursday?.valueText, "90%")
        XCTAssertEqual(thursday?.title, "Thu, Nov 26")
        XCTAssertEqual(readings.reading(nearestToUnit: 0)?.title, "Sun, Nov 8")
    }

    func testTodaysReadingsSkipDaysWithNoScoreAndOldReadings() {
        let trend = [
            TrendPoint(date: "2026-12-07", raw: 52, ma7: nil, ma30: nil),
            TrendPoint(date: "2026-12-06", raw: nil, ma7: nil, ma30: nil),
            TrendPoint(date: "2026-10-01", raw: 70, ma7: nil, ma30: nil),
        ]
        let readings = TodayLandform.readings(trend: trend, now: now, calendar: calendar, locale: en)
        XCTAssertEqual(readings.readings.map(\.unit), [29])
    }

    func testAWeeklyReadingIsTheWeeksDistanceAndRange() throws {
        let payload = ActivityFixtures.payload()
        let model = ActivityLogBuilder.build(
            weeks: payload.weeks, runDistanceByWeek: payload.runDistanceByWeek, records: payload.records, year: payload.year,
            today: payload.today, lens: .all, context: .init(units: ActivityFixtures.units, locale: en))
        let readings = try XCTUnwrap(model.landform?.readings)
        XCTAssertEqual(readings.days, model.landform?.days)
        let newest = try XCTUnwrap(readings.reading(nearestToUnit: readings.days - 1))
        XCTAssertEqual(newest.valueText, "16.4 mi", "26,389 m")
        XCTAssertEqual(newest.title, "Nov 30 to Dec 6")
        let before = try XCTUnwrap(readings.reading(nearestToUnit: readings.days - 2))
        XCTAssertEqual(before.valueText, "8.7 mi", "14,000 m")
        XCTAssertEqual(before.title, "Nov 23 to 29")
    }

    func testAWeeklyReadingUsesKilometersWhenAsked() throws {
        let payload = ActivityFixtures.payload()
        let model = ActivityLogBuilder.build(
            weeks: payload.weeks, runDistanceByWeek: payload.runDistanceByWeek, records: payload.records, year: payload.year,
            today: payload.today, lens: .all, context: .init(units: ActivityFixtures.kmUnits, locale: en))
        let newest = try XCTUnwrap(model.landform?.readings.reading(nearestToUnit: 99))
        XCTAssertEqual(newest.valueText, "26.4 km")
    }

    func testAMetricReadingIsTheRawValueInItsUnit() throws {
        let today = CalendarDay(key: ActivityFixtures.today)!
        for window in [MetricWindow.d30, .d90] {
            let points = ActivityFixtures.recoveryPoints(days: window.days, today: today)
            let model = try XCTUnwrap(MetricHistoryBuilder.build(
                kind: .recovery, window: window, series: MetricSeries(points: points, unit: "%"), related: [], today: today, locale: en))
            XCTAssertEqual(model.readings.days, window.days)
            let newest = try XCTUnwrap(model.readings.reading(nearestToUnit: window.days - 1))
            XCTAssertEqual(newest.valueText, "\(Int(points.last!.value))%")
            XCTAssertEqual(newest.title, "Mon, Dec 7")
            let oldest = try XCTUnwrap(model.readings.reading(nearestToUnit: 0))
            XCTAssertEqual(oldest.valueText, "\(Int(points.first!.value))%")
            XCTAssertEqual(oldest.title, today.adding(days: -(window.days - 1)).format("EEEMMMd", locale: en))
        }
    }

    func testAMetricReadingKeepsItsDecimalsAndUnit() throws {
        let today = CalendarDay(key: ActivityFixtures.today)!
        let points = (0..<30).map { MetricPoint(day: today.adding(days: -(29 - $0)), value: 40.0 + Double($0)) }
        let model = try XCTUnwrap(MetricHistoryBuilder.build(
            kind: .hrv, window: .d30, series: MetricSeries(points: points, unit: "ms"), related: [], today: today, locale: en))
        XCTAssertEqual(model.readings.reading(nearestToUnit: 1)?.valueText, "41 ms")
    }

    func testPlansWeekReadsEachDay() throws {
        let context = TodayCopyContext(locale: en, calendar: calendar)
        let days = (0..<7).map { i in
            PlanRecovery.Day(date: ChartDate.key(calendar.date(byAdding: .day, value: i - 6, to: now)!), recoveryScore: 50 + Double(i) * 4)
        }
        let built = try XCTUnwrap(PlansLandform.samples(week: days, today: ChartDate.key(now), context: context))
        XCTAssertEqual(built.readings.days, 7)
        XCTAssertEqual(built.readings.reading(nearestToUnit: 6)?.valueText, "74%")
        XCTAssertEqual(built.readings.reading(nearestToUnit: 6)?.title, "Mon, Dec 7")
        XCTAssertEqual(built.readings.reading(nearestToUnit: 0)?.title, "Tue, Dec 1")
    }

    // MARK: Touches

    private func tracker(at x: CGFloat = 100, _ y: CGFloat = 500) -> LandformScrubTracker {
        LandformScrubTracker(origin: CGPoint(x: x, y: y))
    }

    func testAHoldStartsAScrub() {
        var t = tracker()
        t.holdElapsed()
        XCTAssertEqual(t.phase, .scrubbing)
    }

    func testAHorizontalDragStartsAScrubAtOnce() {
        var t = tracker()
        t.moved(to: CGPoint(x: 120, y: 503))
        XCTAssertEqual(t.phase, .scrubbing)
    }

    func testAVerticalDragIsLeftToThePage() {
        var t = tracker()
        t.moved(to: CGPoint(x: 103, y: 530))
        XCTAssertEqual(t.phase, .failed)
        t.holdElapsed()
        XCTAssertEqual(t.phase, .failed, "a late hold doesn't revive it")
    }

    func testADiagonalDragThatIsMostlyVerticalIsLeftToThePage() {
        var t = tracker()
        t.moved(to: CGPoint(x: 120, y: 530))
        XCTAssertEqual(t.phase, .failed)
    }

    func testAJitterWhileWaitingDecidesNothing() {
        var t = tracker()
        t.moved(to: CGPoint(x: 103, y: 502))
        XCTAssertEqual(t.phase, .waiting)
        t.holdElapsed()
        XCTAssertEqual(t.phase, .scrubbing)
    }

    func testAScrubKeepsGoingWhenTheFingerDrifts() {
        var t = tracker()
        t.holdElapsed()
        t.moved(to: CGPoint(x: 100, y: 700))
        XCTAssertEqual(t.phase, .scrubbing)
    }

    func testALiftBeforeTheHoldIsATap() {
        var t = tracker()
        t.ended()
        XCTAssertEqual(t.phase, .failed)
        t.holdElapsed()
        XCTAssertEqual(t.phase, .failed)
    }

    func testTheHoldIsAboutAHundredAndFiftyMilliseconds() {
        XCTAssertEqual(LandformScrubTracker.hold, 0.15, accuracy: 0.001)
    }
}
