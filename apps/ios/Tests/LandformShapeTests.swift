import SwiftUI
import XCTest
@testable import Coach

final class LandformShapeTests: XCTestCase {
    private let layout = LandformShape.Layout(
        size: CGSize(width: 455, height: 670), startX: -24, nowX: 424, band: 210, floor: 74)

    private func samples(_ values: [Double], from first: Int = 0) -> [LandformShape.Sample] {
        values.enumerated().map { LandformShape.Sample(day: first + $0.offset, value: $0.element) }
    }

    func testHighestReadingReachesTheBandAndLowestKeepsTheFloor() throws {
        let shape = try XCTUnwrap(LandformShape.make(samples: samples([40, 50, 70, 45]), days: 30, average: nil, layout: layout))
        XCTAssertEqual(shape.points.map(\.y).min()!, 670 - 210, accuracy: 0.001)
        XCTAssertEqual(shape.points.map(\.y).max()!, 670 - 74, accuracy: 0.001)
    }

    func testNewestDayIsTheNowDotAtTheTrailingEdge() throws {
        let shape = try XCTUnwrap(LandformShape.make(samples: samples([40, 50, 70], from: 27), days: 30, average: nil, layout: layout))
        XCTAssertEqual(shape.nowPoint.x, 424, accuracy: 0.001)
        XCTAssertEqual(shape.nowPoint.y, 670 - 210, accuracy: 0.001, "70 is the highest of the three")
    }

    func testOldestDayBleedsOffTheLeadingEdge() throws {
        let shape = try XCTUnwrap(LandformShape.make(samples: samples([40, 50, 70], from: 0), days: 30, average: nil, layout: layout))
        XCTAssertEqual(shape.points[0].x, -24, accuracy: 0.001)
        XCTAssertLessThan(shape.points[0].x, 0)
    }

    func testDaysArePlacedByDateSoGapsStayGaps() throws {
        let shape = try XCTUnwrap(LandformShape.make(
            samples: [.init(day: 0, value: 50), .init(day: 1, value: 52), .init(day: 20, value: 60), .init(day: 29, value: 55)],
            days: 30, average: nil, layout: layout))
        let step = (424.0 - -24.0) / 29
        XCTAssertEqual(shape.points[2].x - shape.points[1].x, 19 * step, accuracy: 0.001)
    }

    func testAverageIsDrawnOnTheSameScale() throws {
        let shape = try XCTUnwrap(LandformShape.make(samples: samples([40, 60, 80]), days: 30, average: 60, layout: layout))
        // 60 sits halfway between 40 and 80, so the line is at the 60 reading's height.
        XCTAssertEqual(try XCTUnwrap(shape.averageY), shape.points[1].y, accuracy: 0.001)
    }

    func testAnAverageOutsideTheReadingsStretchesTheScale() throws {
        let shape = try XCTUnwrap(LandformShape.make(samples: samples([50, 55, 60]), days: 30, average: 90, layout: layout))
        XCTAssertEqual(try XCTUnwrap(shape.averageY), 670 - 210, accuracy: 0.001)
        XCTAssertGreaterThan(shape.points.map(\.y).min()!, 670 - 210, "no reading reaches the new top")
    }

    func testAFlatSeriesSitsMidBandNotOnTheFloor() throws {
        let shape = try XCTUnwrap(LandformShape.make(samples: samples([60, 60, 60, 60]), days: 30, average: 60, layout: layout))
        XCTAssertTrue(shape.points.allSatisfy { abs($0.y - (670 - 142)) < 0.001 })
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
        XCTAssertEqual(shape.points.count, 3)
    }

    func testUnsortedSamplesAreOrderedByDay() throws {
        let shape = try XCTUnwrap(LandformShape.make(
            samples: [.init(day: 9, value: 60), .init(day: 1, value: 40), .init(day: 5, value: 50)],
            days: 30, average: nil, layout: layout))
        XCTAssertEqual(shape.points.map(\.x), shape.points.map(\.x).sorted())
    }

    // MARK: Smoothing

    func testSmoothingNeverOvershootsARealReading() throws {
        // A spike and a drop: a Catmull-Rom curve rings past both. Monotone cubic must not.
        let shape = try XCTUnwrap(LandformShape.make(
            samples: samples([40, 41, 42, 90, 43, 42, 41, 40, 80, 40]), days: 30, average: nil, layout: layout))
        for (i, segment) in shape.segments.enumerated() {
            let lo = min(shape.points[i].y, shape.points[i + 1].y)
            let hi = max(shape.points[i].y, shape.points[i + 1].y)
            for control in [segment.control1, segment.control2] {
                XCTAssertGreaterThanOrEqual(control.y, lo - 0.0001, "segment \\(i) rises above its readings")
                XCTAssertLessThanOrEqual(control.y, hi + 0.0001, "segment \\(i) dips below its readings")
            }
        }
    }

    func testSegmentsJoinTheReadingsInOrder() throws {
        let shape = try XCTUnwrap(LandformShape.make(samples: samples([40, 50, 45, 70]), days: 30, average: nil, layout: layout))
        XCTAssertEqual(shape.segments.count, shape.points.count - 1)
        XCTAssertEqual(shape.segments.map(\.end), Array(shape.points.dropFirst()))
    }

    func testAreaFillsDownToTheBottomAndOutToTheTrailingEdge() throws {
        let shape = try XCTUnwrap(LandformShape.make(samples: samples([40, 50, 70]), days: 30, average: nil, layout: layout))
        let box = shape.areaPath().boundingRect
        XCTAssertEqual(box.maxY, 670, accuracy: 0.5)
        XCTAssertEqual(box.maxX, 455, accuracy: 0.5, "stops at the frame, which is the fold band")
        XCTAssertLessThanOrEqual(box.minX, 0, "bleeds off the leading edge")
    }

    // MARK: Today's samples

    func testTodaySamplesAreIndexedByCalendarDay() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let now = ChartDate.parse("2026-12-07")!
        let trend = [("2026-12-07", 45.0), ("2026-12-06", 70.0), ("2026-11-08", 50.0), ("2026-11-07", 99.0), ("2026-12-08", 99.0)]
            .map { TrendPoint(date: $0.0, raw: $0.1, ma7: nil, ma30: nil) }
            + [TrendPoint(date: "2026-12-05", raw: nil, ma7: nil, ma30: nil)]
        let samples = TodayLandform.samples(trend: trend, now: now, calendar: calendar)
        XCTAssertEqual(Set(samples.map(\.day)), [29, 28, 0], "30 days ending today; older, future and empty readings dropped")
        XCTAssertEqual(samples.first { $0.day == 29 }?.value, 45)
    }

    func testTodayFillFollowsTheStateOfTheReadingOnShow() {
        XCTAssertEqual(TodayLandform.fill(score: 92), .high)
        XCTAssertEqual(TodayLandform.fill(score: 45), .moderate)
        XCTAssertEqual(TodayLandform.fill(score: 30), .low)
        XCTAssertEqual(TodayLandform.fill(score: nil), .ground)
    }
}
