import SwiftUI
import XCTest
@testable import Coach

/// Today's ground as a range: which series stands where, what the
/// front one says, and how the ridges are laid out inside one ground.
final class TodayRangeTests: XCTestCase {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .current
        return c
    }

    /// Monday, December 7, noon.
    private var now: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 12))! }
    private var context: TodayCopyContext { TodayCopyContext(locale: Locale(identifier: "en_US"), calendar: calendar) }

    private func key(daysAgo: Int) -> String {
        ChartDate.key(calendar.date(byAdding: .day, value: -daysAgo, to: now)!)
    }

    /// `count` readings ending `endingDaysAgo` days ago, oldest first.
    private func trend(_ count: Int, endingDaysAgo: Int = 0, value: (Int) -> Double = { 50 + Double($0) }) -> [TrendPoint] {
        (0..<count).map { i in
            TrendPoint(date: key(daysAgo: endingDaysAgo + count - 1 - i), raw: value(i), ma7: nil, ma30: nil)
        }
    }

    private func nights(_ count: Int, hours: (Int) -> Double? = { 7 + Double($0 % 3) * 0.4 }) -> [SleepPayload.DurationPoint] {
        (0..<count).map { i in
            SleepPayload.DurationPoint(date: key(daysAgo: count - 1 - i), rawHours: hours(i), ma7: nil)
        }
    }

    private func recovery(_ trend: [TrendPoint], score: Double? = 64, average: Double? = 61) -> TodayLandform.Series {
        TodayLandform.recovery(trend: trend, facts: TodayFacts(score: score, recoveryAverage: average),
                               now: now, context: context)
    }

    private func others(sleep: [SleepPayload.DurationPoint] = [], strain: [TrendPoint] = []) -> [TodayLandform.Series] {
        TodayLandform.others(TodayRangeData(sleep: sleep, strain: strain), now: now, context: context)
    }

    // MARK: Series

    func testSleepIsHoursInBedPlacedByDay() {
        let sleep = others(sleep: nights(30))[0]
        XCTAssertEqual(sleep.id, .sleep)
        XCTAssertEqual(sleep.name, "Sleep")
        XCTAssertEqual(sleep.samples.count, 30)
        XCTAssertEqual(sleep.samples.last, LandformShape.Sample(day: 29, value: 7 + Double(29 % 3) * 0.4))
        XCTAssertEqual(sleep.endLabel, "Today")
        XCTAssertEqual(sleep.readings.readings.last?.valueText, "7.8 h")
    }

    func testANightWithNoRecordIsAGapNotAZero() {
        let sleep = others(sleep: nights(10) { $0 == 4 ? nil : 7 })[0]
        XCTAssertEqual(sleep.samples.count, 9)
        XCTAssertFalse(sleep.samples.contains { $0.value == 0 })
    }

    func testStrainStopsAtTheLastFinishedDay() {
        // Thirty days of strain ending today: today's is still being earned.
        let strain = others(strain: trend(30) { 8 + Double($0 % 5) })[1]
        XCTAssertEqual(strain.id, .strain)
        XCTAssertEqual(strain.samples.count, 29)
        XCTAssertEqual(strain.samples.map(\.day).max(), 28)
        XCTAssertEqual(strain.endLabel, "Sunday")
        XCTAssertNil(strain.readings.readings.first { $0.unit == 29 })
    }

    func testReadingsOutsideTheWindowAreDropped() {
        let strain = others(strain: trend(45, endingDaysAgo: 1))[1]
        XCTAssertEqual(strain.samples.count, 29)
        XCTAssertEqual(strain.samples.map(\.day).min(), 0)
    }

    func testOnlyRecoveryCarriesAnAverage() {
        // A range draws no average line, so the hills behind bring none.
        let all = others(sleep: nights(30), strain: trend(30, endingDaysAgo: 1))
        XCTAssertEqual(all.map(\.average), [nil, nil])
        XCTAssertEqual(all.map(\.averageLabel), [nil, nil])
    }

    func testRecoveryKeepsThePagesOwnAverageAndLabels() {
        let series = recovery(trend(30), average: 61)
        XCTAssertEqual(series.id, .recovery)
        XCTAssertEqual(series.average, 61)
        XCTAssertEqual(series.averageLabel, "Average 61")
        XCTAssertEqual(series.endLabel, "Today")
        XCTAssertEqual(series.samples, TodayLandform.samples(trend: trend(30), now: now, calendar: calendar))
        XCTAssertEqual(series.readings, TodayLandform.readings(trend: trend(30), now: now, calendar: calendar,
                                                               locale: Locale(identifier: "en_US")))
    }

    // MARK: Which stands where

    func testRecoveryStandsInFrontWithSleepThenStrainBehind() throws {
        let ground = try XCTUnwrap(TodayLandform.ground(
            recovery: recovery(trend(30)), others: others(sleep: nights(30), strain: trend(30))))
        XCTAssertEqual(ground.front.id, .recovery)
        XCTAssertEqual(ground.behind.map(\.id), [.sleep, .strain])
        XCTAssertEqual(ground.behind.map(\.name), ["Sleep", "Strain"])
    }

    func testASeriesWithTooFewReadingsIsLeftOut() throws {
        let ground = try XCTUnwrap(TodayLandform.ground(
            recovery: recovery(trend(30)), others: others(sleep: nights(2), strain: trend(30))))
        XCTAssertEqual(ground.front.id, .recovery)
        XCTAssertEqual(ground.behind.map(\.id), [.strain])
    }

    func testWithNothingBehindTodayKeepsItsOneLandform() {
        XCTAssertNil(TodayLandform.ground(recovery: recovery(trend(30)), others: []))
        XCTAssertNil(TodayLandform.ground(recovery: recovery(trend(30)), others: others()))
        XCTAssertNil(TodayLandform.ground(recovery: recovery(trend(30)), others: others(sleep: nights(2))))
    }

    /// An Apple Watch or Garmin in its first days: no recovery score yet.
    func testTheFirstSeriesThatCanBeDrawnLeadsWhenRecoveryCannot() throws {
        let ground = try XCTUnwrap(TodayLandform.ground(
            recovery: recovery([], score: nil, average: nil), others: others(sleep: nights(30), strain: trend(30))))
        XCTAssertEqual(ground.front.id, .sleep)
        XCTAssertEqual(ground.behind.map(\.id), [.strain])
        let alone = try XCTUnwrap(TodayLandform.ground(
            recovery: recovery([], score: nil, average: nil), others: others(strain: trend(30))))
        XCTAssertEqual(alone.front.id, .strain)
        XCTAssertTrue(alone.behind.isEmpty)
    }

    // MARK: Fills

    func testOnlyRecoveryTakesAStateColor() throws {
        let range = try XCTUnwrap(TodayLandform.ground(
            recovery: recovery(trend(30)), others: others(sleep: nights(30), strain: trend(30))))
        XCTAssertEqual(range.frontFill(score: 82), .high)
        XCTAssertEqual(range.frontFill(score: 50), .moderate)
        XCTAssertEqual(range.frontFill(score: 20), .low)
        // No reading on show: a neutral a step nearer than the ridges behind it.
        XCTAssertEqual(range.frontFill(score: nil), .near)
        XCTAssertEqual(TodayLandform.Ground.fill(behind: 0), .ground)
        XCTAssertEqual(TodayLandform.Ground.fill(behind: 1), .far)

        let sleepLeads = try XCTUnwrap(TodayLandform.ground(
            recovery: recovery([], score: nil, average: nil), others: others(sleep: nights(30), strain: trend(30))))
        // A stale score never colors another series.
        XCTAssertEqual(sleepLeads.frontFill(score: 82), .near)
        let alone = try XCTUnwrap(TodayLandform.ground(
            recovery: recovery([], score: nil, average: nil), others: others(sleep: nights(30))))
        XCTAssertEqual(alone.frontFill(score: nil), .ground)
    }

    func testTheNeutralsAreDistinctAndOpaque() {
        for style in [UIUserInterfaceStyle.light, .dark] {
            let traits = UITraitCollection(userInterfaceStyle: style)
            let colors = [Theme.Palette.canvas, Theme.Palette.groundFar, Theme.Palette.ground, Theme.Palette.groundNear]
                .map { UIColor($0).resolvedColor(with: traits) }
            XCTAssertEqual(Set(colors.map(\.description)).count, 4, "\(style.rawValue)")
            for color in colors {
                var alpha: CGFloat = 0
                color.getRed(nil, green: nil, blue: nil, alpha: &alpha)
                XCTAssertEqual(alpha, 1)
            }
        }
        XCTAssertTrue(Landform.Fill.near.isNeutral)
        XCTAssertTrue(Landform.Fill.far.isNeutral)
        XCTAssertTrue(Landform.Fill.ground.isNeutral)
        XCTAssertFalse(Landform.Fill.high.isNeutral)
        XCTAssertFalse(Landform.Fill.run.isNeutral)
    }

    // MARK: Layout

    private let base = LandformShape.Layout(
        size: CGSize(width: 458, height: 667), startX: -24, nowX: 427, band: 155, floor: 69)

    func testTheRangeStaysInsideTheGroundsOwnBand() {
        let front = base.ridge(depth: 0), middle = base.ridge(depth: 1), far = base.ridge(depth: 2)
        // The foot and the top are the single landform's: the page needs no more room.
        XCTAssertEqual(front.floor, base.floor)
        XCTAssertEqual(far.band, base.band)
        // Each ridge stands higher than the one in front of it, and they overlap.
        XCTAssertLessThan(front.band, middle.band)
        XCTAssertLessThan(middle.band, far.band)
        XCTAssertLessThan(front.floor, middle.floor)
        XCTAssertLessThan(middle.floor, far.floor)
        XCTAssertLessThan(middle.floor, front.band)
        XCTAssertLessThan(far.floor, middle.band)
        for layout in [front, middle, far] {
            XCTAssertEqual(layout.size, base.size)
            XCTAssertEqual(layout.startX, base.startX)
            XCTAssertEqual(layout.nowX, base.nowX)
            XCTAssertGreaterThanOrEqual(layout.band - layout.floor, 36, "a ridge needs relief to read as one")
        }
    }

    private func shape(_ values: [Double], depth: Int) throws -> LandformShape {
        let samples = values.enumerated().map { LandformShape.Sample(day: $0.offset, value: $0.element) }
        return try XCTUnwrap(LandformShape.make(samples: samples, days: values.count, average: nil,
                                                layout: base.ridge(depth: depth)))
    }

    @MainActor
    func testEverySelectableDayKeepsTheWholeMarkerOnThePage() {
        for size in [CGSize(width: 386, height: 678), CGSize(width: 867, height: 669), CGSize(width: 662, height: 941)] {
            let pane = PaneGeometry.resolve(size: size, isRegular: size.width > 400)
            let layout = TodayScreen.groundLayout(pane: pane, size: size)
            for day in 0..<30 {
                let x = LandformReadings.x(ofUnit: day, days: 30, layout: layout)
                XCTAssertGreaterThanOrEqual(x - 7, pane.leftPage.lowerBound - 0.001)
                XCTAssertLessThanOrEqual(x + 7, pane.leftPage.upperBound + 0.001)
                XCTAssertEqual(LandformReadings.unit(atX: x, days: 30, layout: layout), day)
            }
        }
    }

    func testEveryTrendLineContinuesAcrossTheFullChartWithoutTracingTheFill() throws {
        for depth in [1, 2] {
            let ridge = try shape((0..<30).map { Double(($0 * 7) % 19) }, depth: depth)
            let path = ridge.ridgePath()
            let end = try XCTUnwrap(path.currentPoint)
            XCTAssertEqual(end.x, base.size.width, accuracy: 0.001)
            XCTAssertEqual(end.y, ridge.nowPoint.y, accuracy: 0.001)
            XCTAssertLessThanOrEqual(path.boundingRect.minX, 0)
            XCTAssertLessThan(path.boundingRect.maxY, base.size.height - base.floor)
            XCTAssertEqual(path.boundingRect.maxX, base.size.width)
        }
    }
}

/// A finger on the range reads every hill: the pure parts of how the
/// line of readings is set, and the hues that tie each reading to its hill.
final class RangeScrubTests: XCTestCase {
    private func line(_ width: CGFloat, tall: Bool) -> RangeScrubLayout.Line {
        RangeScrubLayout.line(front: 40, frontName: 60, behind: [80, 90], day: 76, width: width, tall: tall)
    }

    func testOneLineNamesEveryHillWhereItFits() {
        // 40 + 60 + (14 + 80) + (14 + 90) + 14 + 76 = 388.
        XCTAssertEqual(line(388, tall: true), .init(namesFront: true, spacing: 14, dayAbove: false))
        XCTAssertEqual(line(388, tall: false), .init(namesFront: true, spacing: 14, dayAbove: false))
    }

    func testTheDayGoesAboveSoEveryHillKeepsItsName() {
        // Too narrow for one line: with the height for it the day goes above (the readings need 298).
        XCTAssertEqual(line(387, tall: true), .init(namesFront: true, spacing: 14, dayAbove: true))
        XCTAssertEqual(line(298, tall: true), .init(namesFront: true, spacing: 14, dayAbove: true))
        // Narrower still: the gaps close (286) before the front name goes (238, then 226).
        XCTAssertEqual(line(297, tall: true), .init(namesFront: true, spacing: 8, dayAbove: true))
        XCTAssertEqual(line(285, tall: true), .init(namesFront: false, spacing: 14, dayAbove: true))
        XCTAssertEqual(line(237, tall: true), .init(namesFront: false, spacing: 8, dayAbove: true))
        XCTAssertEqual(line(100, tall: true), .init(namesFront: false, spacing: 8, dayAbove: true))
    }

    func testWithNoHeightTheLineGivesUpNamesAndGapsToKeepTheDay() {
        // 286 + 8 + 76 = 370; 238 + 14 + 76 = 328; 226 + 8 + 76 = 310.
        XCTAssertEqual(line(387, tall: false), .init(namesFront: true, spacing: 8, dayAbove: false))
        XCTAssertEqual(line(369, tall: false), .init(namesFront: false, spacing: 14, dayAbove: false))
        XCTAssertEqual(line(327, tall: false), .init(namesFront: false, spacing: 8, dayAbove: false))
        // Too narrow even for that: the day goes above all the same.
        XCTAssertEqual(line(309, tall: false), .init(namesFront: true, spacing: 14, dayAbove: true))
    }

    func testEachHillBehindHasItsOwnHueAndRecoveryKeepsItsStateColor() {
        XCTAssertNil(TodayLandform.Series.ID.recovery.tint)
        XCTAssertEqual(TodayLandform.Series.ID.sleep.tint, Theme.Palette.rangeSleep)
        XCTAssertEqual(TodayLandform.Series.ID.strain.tint, Theme.Palette.rangeStrain)
        XCTAssertNotEqual(Theme.Palette.rangeSleep, Theme.Palette.rangeStrain)
    }
}
