import Foundation
import XCTest
@testable import Coach

final class TrainingLoadTests: XCTestCase {
    private func point(_ date: String = "2026-11-27", ratio: Double? = nil, zone: String? = nil,
                       status: String = "ok") -> TrainingLoadPayload.Point {
        TrainingLoadPayload.Point(date: date, acute: 10, chronic: 10, ratio: ratio, zone: zone,
                                  status: status, acuteDays: 7, chronicDays: 28)
    }

    // MARK: Decoding

    func testDecodesServerPayload() throws {
        let json = """
        {
          "today": "2026-11-27", "acute_window_days": 7, "chronic_window_days": 28,
          "current": {"date": "2026-11-27", "acute": 10, "chronic": 9.5, "ratio": 1.05, "zone": "sweet-spot",
                      "status": "ok", "acute_days": 7, "chronic_days": 27},
          "series": [{"date": "2026-11-27", "acute": null, "chronic": null, "ratio": null, "zone": null,
                      "status": "building", "acute_days": 0, "chronic_days": 0}],
          "history_days": 60, "baseline_days_remaining": 0,
          "projection": {"date": "2026-11-28", "rest_strain": 4, "hard_strain": 16,
            "rest": {"date": "2026-11-28", "acute": 9, "chronic": 9.4, "ratio": 0.96, "zone": "sweet-spot",
                     "status": "ok", "acute_days": 7, "chronic_days": 28},
            "hard": {"date": "2026-11-28", "acute": 11, "chronic": 9.8, "ratio": 1.12, "zone": "sweet-spot",
                     "status": "ok", "acute_days": 7, "chronic_days": 28}},
          "suggestion": "You're in the sweet spot.",
          "zones": [{"zone": "sweet-spot", "label": "Sweet spot", "min": 0.8, "max": 1.3},
                    {"zone": "high", "label": "High", "min": 1.5, "max": null}]
        }
        """
        let p = try JSONDecoder().decode(TrainingLoadPayload.self, from: Data(json.utf8))
        XCTAssertEqual(p.current.ratio, 1.05)
        XCTAssertEqual(p.current.chronicDays, 27)
        XCTAssertEqual(p.series.first?.status, "building")
        XCTAssertNil(p.series.first?.ratio)
        XCTAssertEqual(p.projection.hardStrain, 16)
        XCTAssertNil(p.zones.last?.max)
    }

    // MARK: Formatting

    func testRatioAndStrainFormatting() {
        XCTAssertEqual(TrainingLoadLogic.ratio(nil), "—")
        XCTAssertEqual(TrainingLoadLogic.ratio(1), "1.00")
        XCTAssertEqual(TrainingLoadLogic.ratio(1.2345), "1.23")
        XCTAssertEqual(TrainingLoadLogic.strain(nil), "—")
        XCTAssertEqual(TrainingLoadLogic.strain(9.96), "10.0")
    }

    func testStatusLabelsMatchWeb() {
        XCTAssertEqual(TrainingLoadLogic.statusLabel(point(ratio: 1, zone: "sweet-spot")), "Sweet spot")
        XCTAssertEqual(TrainingLoadLogic.statusLabel(point(ratio: 1.4, zone: "caution")), "Caution")
        XCTAssertEqual(TrainingLoadLogic.statusLabel(point(status: "building")), "Building baseline")
        XCTAssertEqual(TrainingLoadLogic.statusLabel(point(status: "sparse")), "Not enough data")
        XCTAssertEqual(TrainingLoadLogic.statusLabel(point(status: "zero-baseline")), "No baseline load")
        XCTAssertEqual(TrainingLoadLogic.statusLabel(point(status: "no-data")), "No data")
    }

    func testZoneRangeText() {
        XCTAssertEqual(TrainingLoadLogic.zoneRange(.init(zone: "sweet-spot", label: "Sweet spot", min: 0.8, max: 1.3)),
                       "Sweet spot 0.8–1.3")
        XCTAssertEqual(TrainingLoadLogic.zoneRange(.init(zone: "high", label: "High", min: 1.5, max: nil)),
                       "High > 1.5")
    }

    func testEmptyChartSubtitle() {
        XCTAssertEqual(TrainingLoadLogic.emptyChartSubtitle(chronicDays: 28, remaining: 18),
                       "The ratio needs 28 days of strain history — 18 to go")
        XCTAssertEqual(TrainingLoadLogic.emptyChartSubtitle(chronicDays: 28, remaining: 0),
                       "The ratio needs 28 days of strain history")
    }

    // MARK: Chart

    func testPlottedClampsToChartCeiling() {
        XCTAssertEqual(TrainingLoadLogic.plotted(3.1), 2)
        XCTAssertEqual(TrainingLoadLogic.plotted(-0.5), 0)
        XCTAssertEqual(TrainingLoadLogic.plotted(1.1), 1.1)
    }

    func testBandsClipToChart() {
        XCTAssertEqual(TrainingLoadLogic.plottedBand(.init(zone: "high", label: "High", min: 1.5, max: nil)), 1.5 ... 2)
        XCTAssertEqual(TrainingLoadLogic.plottedBand(.init(zone: "u", label: "U", min: 0, max: 0.8)), 0 ... 0.8)
        XCTAssertNil(TrainingLoadLogic.plottedBand(.init(zone: "x", label: "X", min: 2.5, max: 3)))
    }

    func testLineBreaksAtMissingRatios() {
        let series = [
            point("2026-11-01", ratio: 1.0), point("2026-11-02", ratio: 1.1),
            point("2026-11-03", ratio: nil, status: "sparse"),
            point("2026-11-04", ratio: 2.4), point("2026-11-05", ratio: 0.9),
        ]
        let line = TrainingLoadLogic.linePoints(series)
        XCTAssertEqual(line.map(\.segment), [0, 0, 1, 1])
        XCTAssertEqual(line.map(\.ratio), [1.0, 1.1, 2.0, 0.9])
        XCTAssertTrue(TrainingLoadLogic.hasLine(series))
        XCTAssertFalse(TrainingLoadLogic.hasLine([point(status: "building")]))
    }

    func testLeadingGapDoesNotStartNewSegment() {
        let line = TrainingLoadLogic.linePoints([point("2026-11-01", status: "building"), point("2026-11-02", ratio: 1)])
        XCTAssertEqual(line.map(\.segment), [0])
    }

    func testHubPointsKeepRealRatio() {
        let pts = TrainingLoadLogic.trendPoints([point("2026-11-01", ratio: 2.4), point("2026-11-02", status: "sparse")])
        XCTAssertEqual(pts.map(\.raw), [2.4, nil])
    }

    func testAxisMatchesWebTicks() {
        let series = (0 ..< 84).map { i in
            point(ChartDate.key(Calendar.current.date(byAdding: .day, value: i, to: ChartDate.parse("2026-09-04")!)!))
        }
        XCTAssertEqual(TrainingLoadLogic.axisDates(series),
                       [series[0].date, series[21].date, series[42].date, series[63].date, series[83].date])
        XCTAssertEqual(TrainingLoadLogic.axisDates([point("2026-11-01")]), ["2026-11-01"])
        XCTAssertEqual(TrainingLoadLogic.axisDates([]), [])
        XCTAssertEqual(TrainingLoadLogic.axisLabel("2026-11-27", today: "2026-11-27"), "Today")
        // Locale-independent: a non-today tick is the localized short date.
        XCTAssertEqual(TrainingLoadLogic.axisLabel("2026-11-01", today: "2026-11-27"),
                       TrainingLoadLogic.shortDate("2026-11-01"))
        XCTAssertNotEqual(TrainingLoadLogic.axisLabel("2026-11-01", today: "2026-11-27"), "Today")
    }

    // MARK: Entry visibility

    func testOnly404HidesEntry() {
        XCTAssertTrue(TrainingLoadLogic.isFeatureOff(APIError.serverError(404)))
        XCTAssertFalse(TrainingLoadLogic.isFeatureOff(APIError.serverError(500)))
        XCTAssertFalse(TrainingLoadLogic.isFeatureOff(APIError.unauthorized))
        XCTAssertFalse(TrainingLoadLogic.isFeatureOff(URLError(.timedOut)))
        XCTAssertEqual(TrainingLoadLogic.describe(APIError.serverError(404)), "Training load isn't available right now.")
        XCTAssertEqual(TrainingLoadLogic.describe(APIError.serverError(500)), "The server had a problem (500).")
    }
}
