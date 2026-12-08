import SwiftUI
import XCTest
@testable import Coach

final class LandformShapeTests: XCTestCase {
    private let layout = LandformShape.Layout(
        size: CGSize(width: 455, height: 670), startX: -24, nowX: 424, band: 218, floor: 70)

    private func samples(_ values: [Double], from first: Int = 0) -> [LandformShape.Sample] {
        values.enumerated().map { LandformShape.Sample(day: first + $0.offset, value: $0.element) }
    }

    /// A month of readings as a real one looks: a slow drift under day-to-day
    /// swings of ±15 that flip sign nearly every day, so a regression that
    /// plots the readings instead of a trend shows up at once.
    private func noisy(_ count: Int = 30, last: Double? = nil) -> [Double] {
        var values = (0..<count).map { i -> Double in
            let drift = 58 + 9 * sin(Double(i) / 5)
            let swing: Double = i % 2 == 0 ? 15 : -15
            let jitter = Double((i * 7) % 5) - 2
            return drift + swing + jitter
        }
        if let last { values[count - 1] = last }
        return values
    }

    private func directionChanges(_ ys: [CGFloat]) -> Int {
        var changes = 0
        var previous: CGFloat = 0
        for i in 1..<ys.count {
            let d = ys[i] - ys[i - 1]
            if d == 0 { continue }
            if previous != 0, (d > 0) != (previous > 0) { changes += 1 }
            previous = d
        }
        return changes
    }

    private func totalVariation(_ ys: [CGFloat]) -> CGFloat {
        zip(ys.dropFirst(), ys).map { abs($0 - $1) }.reduce(0, +)
    }

    // MARK: Scale

    func testScaleRunsFromTwelvePercentBelowTheLowestToSixPercentAboveTheHighest() throws {
        let shape = try XCTUnwrap(LandformShape.make(samples: samples([40, 50, 70, 45], from: 26), days: 30, average: nil, layout: layout))
        let thickness = shape.points.map { layout.size.height - $0.y }
        let span = Double(layout.band - layout.floor)
        // Trend values run from `low` to `high`; the scale pads them 12% / 6% of that range.
        let lowFraction = 0.12 / 1.18, highFraction = 1.12 / 1.18
        XCTAssertEqual(Double(thickness.min()! - layout.floor) / span, lowFraction, accuracy: 0.0001)
        XCTAssertEqual(Double(thickness.max()! - layout.floor) / span, highFraction, accuracy: 0.0001)
    }

    func testAFlatSeriesSitsMidBandNotOnTheFloor() throws {
        let shape = try XCTUnwrap(LandformShape.make(samples: samples([60, 60, 60, 60]), days: 30, average: 60, layout: layout))
        XCTAssertTrue(shape.points.allSatisfy { abs($0.y - (670 - 144)) < 0.001 })
    }

    func testAverageIsDrawnOnTheSameScale() throws {
        let shape = try XCTUnwrap(LandformShape.make(samples: samples(noisy()), days: 30, average: 58, layout: layout))
        let averageY = try XCTUnwrap(shape.averageY)
        XCTAssertGreaterThan(averageY, shape.points.map(\.y).min()!)
        XCTAssertLessThan(averageY, shape.points.map(\.y).max()!)
    }

    func testAnAverageOutsideTheReadingsStretchesTheScale() throws {
        let plain = try XCTUnwrap(LandformShape.make(samples: samples([50, 55, 60]), days: 30, average: nil, layout: layout))
        let stretched = try XCTUnwrap(LandformShape.make(samples: samples([50, 55, 60]), days: 30, average: 90, layout: layout))
        XCTAssertGreaterThan(try XCTUnwrap(stretched.averageY), 0)
        XCTAssertLessThan(try XCTUnwrap(stretched.averageY), stretched.points.map(\.y).min()!, "the average is the highest mark")
        XCTAssertGreaterThan(stretched.points.map(\.y).min()!, plain.points.map(\.y).min()!, "so no reading reaches as high")
    }

    // MARK: Trend, not readings

    func testANoisyMonthIsDrawnAsATrendNotAComb() throws {
        let values = noisy()
        let shape = try XCTUnwrap(LandformShape.make(samples: samples(values), days: 30, average: nil, layout: layout))
        // The readings flip direction nearly every day.
        let rawYs = values.map { CGFloat(-$0) }
        XCTAssertGreaterThanOrEqual(directionChanges(rawYs), 20)
        // The ridge has a handful of hills.
        XCTAssertLessThanOrEqual(directionChanges(shape.points.map(\.y)), 6)
        // And far less travel than the same readings on the same scale would have.
        let scale = (layout.band - layout.floor) / CGFloat(values.max()! - values.min()!)
        XCTAssertLessThan(totalVariation(shape.points.map(\.y)), totalVariation(rawYs) * scale * 0.4)
    }

    func testNoPointIsAReading() throws {
        let values = noisy()
        let shape = try XCTUnwrap(LandformShape.make(samples: samples(values), days: 30, average: nil, layout: layout))
        // A raw plot would put the tallest knot on the tallest reading; the trend peaks well below it.
        let peak = layout.size.height - shape.points.map(\.y).min()!
        XCTAssertLessThan(peak, layout.band, "the tallest knot is under the band: nothing reaches the top of the scale")
        XCTAssertLessThan(totalVariation(shape.points.map(\.y)), 1.4 * (layout.band - layout.floor))
    }

    func testALargerSigmaIsSmoother() throws {
        let values = noisy()
        let tight = try XCTUnwrap(LandformShape.make(samples: samples(values), days: 30, average: nil, layout: layout, sigma: 0.8))
        let wide = try XCTUnwrap(LandformShape.make(samples: samples(values), days: 30, average: nil, layout: layout, sigma: 3))
        XCTAssertLessThan(totalVariation(wide.points.map(\.y)), totalVariation(tight.points.map(\.y)))
    }

    func testNinetyDaysKeepKnotsAtLeastNinePointsApart() throws {
        let wideLayout = LandformShape.Layout(size: CGSize(width: 455, height: 670), startX: -24, nowX: 424, band: 218, floor: 70)
        let shape = try XCTUnwrap(LandformShape.make(
            samples: samples(noisy(90)), days: 90, average: nil, layout: wideLayout, sigma: LandformShape.Sigma.quarter))
        for (a, b) in zip(shape.points, shape.points.dropFirst()) {
            XCTAssertGreaterThanOrEqual(b.x - a.x, LandformShape.minimumKnotSpacing - 0.001)
        }
        XCTAssertLessThan(shape.points.count, 60, "not every day is a knot")
        XCTAssertEqual(shape.points.first!.x, -24, accuracy: 0.001)
        XCTAssertEqual(shape.nowPoint.x, 424, accuracy: 0.001)
    }

    func testTheLatestReadingPullsTheNowDotOntoIt() throws {
        // A bad morning after good ones: a plain Gaussian trend would hang well above 20.
        var values = noisy(30)
        values[29] = 20
        let shape = try XCTUnwrap(LandformShape.make(samples: samples(values), days: 30, average: 20, layout: layout))
        // The dotted line stands at 20, on the same scale: the dot is on it.
        XCTAssertEqual(shape.nowPoint.y, try XCTUnwrap(shape.averageY), accuracy: 0.001)
        // And it is the lowest point of the ridge.
        XCTAssertEqual(shape.nowPoint.y, shape.points.map(\.y).max()!, accuracy: 0.001)
    }

    func testThePullFadesOverTheNextThreeDays() throws {
        // A flat month with one high reading today: the dot is on it, and the
        // three knots before it climb toward it by less and less.
        var values = [Double](repeating: 50, count: 30)
        values[29] = 90
        let shape = try XCTUnwrap(LandformShape.make(samples: samples(values), days: 30, average: nil, layout: layout))
        let ys = shape.points.map(\.y)
        let n = ys.count
        XCTAssertEqual(ys[n - 1], ys.min()!, accuracy: 0.001, "today is the top of the ridge")
        XCTAssertLessThan(ys[n - 1], ys[n - 2])
        XCTAssertLessThan(ys[n - 2], ys[n - 3])
        XCTAssertLessThan(ys[n - 3], ys[n - 4])
        XCTAssertLessThanOrEqual(ys[n - 4], ys[n - 5], "the pull ends four knots back")
        XCTAssertEqual(ys[n - 10], ys[n - 14], accuracy: 6, "the rest of the month stays level")
    }

    func testTheNewestDayIsTheNowDotAtTheTrailingEdge() throws {
        let shape = try XCTUnwrap(LandformShape.make(samples: samples([40, 50, 70], from: 27), days: 30, average: nil, layout: layout))
        XCTAssertEqual(shape.nowPoint.x, 424, accuracy: 0.001)
    }

    func testTheOldestDayBleedsOffTheLeadingEdge() throws {
        let shape = try XCTUnwrap(LandformShape.make(samples: samples(noisy()), days: 30, average: nil, layout: layout))
        XCTAssertEqual(shape.points[0].x, -24, accuracy: 0.001)
        XCTAssertLessThan(shape.points[0].x, 0)
    }

    func testDaysArePlacedByDateSoGapsStayGaps() throws {
        let shape = try XCTUnwrap(LandformShape.make(
            samples: [.init(day: 0, value: 50), .init(day: 1, value: 52), .init(day: 20, value: 60), .init(day: 29, value: 55)],
            days: 30, average: nil, layout: layout))
        let step = (424.0 - -24.0) / 29
        XCTAssertEqual(shape.points.last!.x, 424, accuracy: 0.001)
        XCTAssertTrue(shape.points.allSatisfy { p in
            let day = (p.x - -24) / step
            return abs(day - day.rounded()) < 0.001
        }, "every knot is on a day")
        XCTAssertTrue(shape.points.allSatisfy { $0.y.isFinite })
    }

    func testTooFewReadingsDrawNothing() {
        XCTAssertNil(LandformShape.make(samples: [], days: 30, average: nil, layout: layout))
        XCTAssertNil(LandformShape.make(samples: samples([50, 60]), days: 30, average: 55, layout: layout))
        XCTAssertNotNil(LandformShape.make(samples: samples([50, 60, 70]), days: 30, average: 55, layout: layout))
    }

    func testDuplicatesNonFiniteAndOutOfWindowReadingsAreIgnored() throws {
        let shape = try XCTUnwrap(LandformShape.make(
            samples: [.init(day: 3, value: 40), .init(day: 3, value: 45), .init(day: 4, value: .nan), .init(day: 5, value: 50),
                      .init(day: 6, value: 55), .init(day: 31, value: 99), .init(day: -1, value: 99)],
            days: 30, average: nil, layout: layout))
        XCTAssertTrue(shape.points.allSatisfy { $0.x >= layout.startX + 3 * 448 / 29 - 0.01 && $0.x <= layout.startX + 6 * 448 / 29 + 0.01 })
    }

    func testUnsortedSamplesAreOrderedByDay() throws {
        let shape = try XCTUnwrap(LandformShape.make(
            samples: [.init(day: 9, value: 60), .init(day: 1, value: 40), .init(day: 5, value: 50)],
            days: 30, average: nil, layout: layout))
        XCTAssertEqual(shape.points.map(\.x), shape.points.map(\.x).sorted())
    }

    // MARK: Curve

    func testSegmentsJoinTheKnotsInOrderThroughEveryOne() throws {
        let shape = try XCTUnwrap(LandformShape.make(samples: samples(noisy()), days: 30, average: nil, layout: layout))
        XCTAssertEqual(shape.segments.count, shape.points.count - 1)
        XCTAssertEqual(shape.segments.map(\.end), Array(shape.points.dropFirst()))
        for (point, x) in zip(shape.points, shape.points.map(\.x)) {
            XCTAssertEqual(shape.ridgeY(at: x), point.y, accuracy: 0.01, "the curve passes through its knots")
        }
    }

    func testTheRidgeIsLevelBeyondTheNewestKnot() throws {
        let shape = try XCTUnwrap(LandformShape.make(samples: samples(noisy()), days: 30, average: nil, layout: layout))
        XCTAssertEqual(shape.ridgeY(at: 440), shape.nowPoint.y, accuracy: 0.001)
        XCTAssertEqual(shape.ridgeY(at: -100), shape.points[0].y, accuracy: 0.001)
    }

    func testAreaFillsDownToTheBottomAndOutToTheTrailingEdge() throws {
        let shape = try XCTUnwrap(LandformShape.make(samples: samples([40, 50, 70]), days: 30, average: nil, layout: layout))
        let box = shape.areaPath().boundingRect
        XCTAssertEqual(box.maxY, 670, accuracy: 0.5)
        XCTAssertEqual(box.maxX, 455, accuracy: 0.5, "stops at the frame, which is the fold band")
        XCTAssertLessThanOrEqual(box.minX, 0, "bleeds off the leading edge")
    }

    // MARK: The average label

    /// A ridge that stands high on the left and falls away: the label's usual
    /// place, over the leading text edge, is on the fill.
    private func fallingShape() throws -> LandformShape {
        try XCTUnwrap(LandformShape.make(samples: samples((0..<30).map { 100 - Double($0) * 3 }), days: 30, average: nil, layout: layout))
    }

    private func risingShape() throws -> LandformShape {
        try XCTUnwrap(LandformShape.make(samples: samples((0..<30).map { 20 + Double($0) * 3 }), days: 30, average: nil, layout: layout))
    }

    func testALabelOverTheCanvasIsClear() throws {
        let shape = try risingShape()
        XCTAssertEqual(shape.overlap(x: 32, top: 400, width: 80, height: 16), .clear)
    }

    func testALabelInsideTheFillIsOnFill() throws {
        let shape = try fallingShape()
        XCTAssertEqual(shape.overlap(x: 32, top: 600, width: 80, height: 16), .onFill)
    }

    func testALabelCrossedByTheRidgeStraddles() throws {
        let shape = try fallingShape()
        let ridge = shape.ridgeY(at: 70)
        XCTAssertEqual(shape.overlap(x: 32, top: ridge - 8, width: 80, height: 16), .straddling)
    }

    func testAStraddlingLabelMovesToTheNearestClearSpan() throws {
        let shape = try fallingShape()
        // Put the label where the ridge is at its leading edge: it straddles there, and is clear further right.
        let top = shape.ridgeY(at: 32) - 8
        let placement = shape.averageLabelPlacement(width: 70, top: top, height: 16, leading: 32, trailing: 431)
        XCTAssertGreaterThan(placement.x, 32)
        XCTAssertNotEqual(placement.overlap, .straddling)
        XCTAssertEqual(shape.overlap(x: placement.x, top: top, width: 70, height: 16), placement.overlap)
        // Nothing nearer would do.
        var x: CGFloat = 36
        while x < placement.x - 0.5 {
            XCTAssertEqual(shape.overlap(x: x, top: top, width: 70, height: 16), .straddling)
            x += 4
        }
    }

    func testALabelThatFitsAtHomeStaysThere() throws {
        let shape = try risingShape()
        let placement = shape.averageLabelPlacement(width: 80, top: 400, height: 16, leading: 32, trailing: 431)
        XCTAssertEqual(placement, .init(x: 32, overlap: .clear))
    }

    func testALabelWithNoRoomStaysPutAndIsDrawnInTwoColors() throws {
        let shape = try fallingShape()
        // As wide as the page: no span is clear.
        let top = shape.ridgeY(at: 200) - 8
        let placement = shape.averageLabelPlacement(width: 399, top: top, height: 16, leading: 32, trailing: 431)
        XCTAssertEqual(placement.x, 32)
        XCTAssertEqual(placement.overlap, .straddling)
    }

    // MARK: The unfinished unit

    func testAnUnfinishedLastWeekRampsInsteadOfPullingTheRidge() throws {
        let weekly = LandformShape.Layout(size: CGSize(width: 455, height: 670), startX: -24, nowX: 424, band: 218, floor: 70)
        let values: [Double] = [4, 5, 4, 6, 5, 4, 5, 6, 5, 4, 5, 1]
        let plain = try XCTUnwrap(LandformShape.make(samples: samples(values), days: 12, average: nil, layout: weekly,
                                                     sigma: LandformShape.Sigma.weekly))
        let ramped = try XCTUnwrap(LandformShape.make(samples: samples(values), days: 12, average: nil, layout: weekly,
                                                      sigma: LandformShape.Sigma.weekly, partialLast: true))
        // The finished weeks are trend like the rest: the ridge a week before the end is not dragged down.
        let before = weekly.startX + 10 * (weekly.nowX - weekly.startX) / 11
        XCTAssertLessThan(ramped.ridgeY(at: before), plain.ridgeY(at: before) + 0.001,
                          "Held out of the trend, the unfinished week does not pull the one before it")
        // The unfinished week is the last knot, at its own value.
        XCTAssertEqual(ramped.nowPoint.x, weekly.nowX, accuracy: 0.001)
        XCTAssertGreaterThan(ramped.nowPoint.y, ramped.ridgeY(at: before), "A low week sits below the ridge before it")
    }

    func testPartialLastIsIgnoredWhenThereAreNoFinishedUnitsToFitAgainst() throws {
        let three = try XCTUnwrap(LandformShape.make(samples: samples([3, 4, 1]), days: 3, average: nil, layout: layout,
                                                     sigma: LandformShape.Sigma.weekly, partialLast: true))
        let plain = try XCTUnwrap(LandformShape.make(samples: samples([3, 4, 1]), days: 3, average: nil, layout: layout,
                                                     sigma: LandformShape.Sigma.weekly))
        XCTAssertEqual(three.points, plain.points)
    }

    func testRidgePointIsOnTheRidgeAtThatUnit() throws {
        let shape = try XCTUnwrap(LandformShape.make(samples: samples(noisy()), days: 30, average: nil, layout: layout))
        let point = shape.ridgePoint(atUnit: 29, of: 30)
        XCTAssertEqual(point.x, layout.nowX, accuracy: 0.001)
        XCTAssertEqual(point.y, shape.nowPoint.y, accuracy: 0.5)
        let first = shape.ridgePoint(atUnit: 0, of: 30)
        XCTAssertEqual(first.x, layout.startX, accuracy: 0.001)
        XCTAssertEqual(first.y, shape.ridgeY(at: layout.startX), accuracy: 0.001)
    }

    func testTheMetricMonthSigmaIsTighterThanTheTodayMonth() {
        XCTAssertEqual(LandformShape.Sigma.metricMonth, 0.8)
        XCTAssertEqual(LandformShape.Sigma.quarter, 2.0)
        XCTAssertEqual(LandformShape.Sigma.weekly, 1.3)
        XCTAssertLessThan(LandformShape.Sigma.metricMonth, LandformShape.Sigma.month)
    }

    // MARK: Today's samples

    func testTodaySamplesAreIndexedByCalendarDay() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let now = ChartDate.parse("2026-12-07")!
        let trend = [("2026-12-07", 52.0), ("2026-12-06", 70.0), ("2026-11-08", 50.0), ("2026-11-07", 99.0), ("2026-12-08", 99.0)]
            .map { TrendPoint(date: $0.0, raw: $0.1, ma7: nil, ma30: nil) }
            + [TrendPoint(date: "2026-12-05", raw: nil, ma7: nil, ma30: nil)]
        let samples = TodayLandform.samples(trend: trend, now: now, calendar: calendar)
        XCTAssertEqual(Set(samples.map(\.day)), [29, 28, 0], "30 days ending today; older, future and empty readings dropped")
        XCTAssertEqual(samples.first { $0.day == 29 }?.value, 52)
    }

    func testTodayFillFollowsTheStateOfTheReadingOnShow() {
        XCTAssertEqual(TodayLandform.fill(score: 92), .high)
        XCTAssertEqual(TodayLandform.fill(score: 52), .moderate)
        XCTAssertEqual(TodayLandform.fill(score: 30), .low)
        XCTAssertEqual(TodayLandform.fill(score: nil), .ground)
    }
}
