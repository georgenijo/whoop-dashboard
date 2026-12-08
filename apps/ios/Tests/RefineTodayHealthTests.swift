import Foundation
import XCTest
@testable import Coach

final class RefineTodayHealthTests: XCTestCase {
    private var utc: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    // MARK: Today

    func testSoFarDerivesYesterdayFromValueAndDelta() {
        XCTAssertEqual(TodayFormat.soFar(value: 3.1, deltaLabel: "↓ 11.5 vs yesterday", precision: 1),
                       "so far · 14.6 yesterday")
        XCTAssertEqual(TodayFormat.soFar(value: 2140, deltaLabel: "↓ 7,672 vs yesterday", precision: 0),
                       "so far · 9,812 yesterday")
        XCTAssertEqual(TodayFormat.soFar(value: 26, deltaLabel: "↓8211 vs yesterday", precision: 0),
                       "so far · 8,237 yesterday")
    }

    func testSoFarFallsBackWhenYesterdayIsUnknown() {
        XCTAssertEqual(TodayFormat.soFar(value: 3.1, deltaLabel: nil, precision: 1), "so far")
        XCTAssertEqual(TodayFormat.soFar(value: 3.1, deltaLabel: "— baseline", precision: 1), "so far")
        XCTAssertEqual(TodayFormat.soFar(value: nil, deltaLabel: "↓ 1", precision: 1), "so far")
    }

    func testSignedAmountUsesTheArrowNotTheImprovementSignal() {
        XCTAssertEqual(TodayFormat.signedAmount(of: "↑ 4 bpm vs yesterday"), 4)
        XCTAssertEqual(TodayFormat.signedAmount(of: "↓ 1,204 vs yesterday"), -1204)
        XCTAssertNil(TodayFormat.signedAmount(of: "no arrow"))
    }

    func testSoFarRequiresARealYesterdayComparison() {
        // "vs 6 days ago" must not be relabeled as yesterday.
        XCTAssertNil(TodayFormat.soFar(value: 1000, deltaLabel: "↓ 4000 vs 6 days ago", precision: 0))
        XCTAssertNil(TodayFormat.soFar(value: 1000, deltaLabel: "↓ 4000", precision: 0))
        XCTAssertEqual(TodayFormat.soFar(value: 1000, deltaLabel: "↓ 4000 vs yesterday", precision: 0),
                       "so far · 5,000 yesterday")
    }

    func testEachMetricIsPartialOnlyWhenItsOwnReadingIsToday() {
        let now = Date()
        let today = ChartDate.key(now)
        let yesterday = ChartDate.key(now.addingTimeInterval(-86_400))
        // Today's recovery with yesterday's steps: steps is a completed day.
        let keys = TodayFormat.partialKeys(metricDates: [.steps: yesterday, .strain: today], isFallback: false, now: now)
        XCTAssertEqual(keys, [.strain])
        XCTAssertEqual(TodayFormat.partialKeys(metricDates: [.steps: today, .strain: today], isFallback: true, now: now), [])
        XCTAssertEqual(TodayFormat.partialKeys(metricDates: [:], isFallback: false, now: now), [])
        // Only accumulating metrics qualify.
        XCTAssertEqual(TodayFormat.partialKeys(metricDates: [.hrv: today], isFallback: false, now: now), [])
    }

    func testFreshnessLineIsOneLine() throws {
        let line = try XCTUnwrap(TodayFormat.freshness(dataDate: "2026-11-14", updatedAt: nil, isFallback: false))
        XCTAssertTrue(line.contains("Nov 14"))
        XCTAssertTrue(line.hasPrefix("Saturday"))
        XCTAssertFalse(line.contains("Synced"))
        let fallback = try XCTUnwrap(TodayFormat.freshness(dataDate: "2026-11-13", updatedAt: nil, isFallback: true))
        XCTAssertTrue(fallback.hasPrefix("No reading for today"))
        XCTAssertNil(TodayFormat.freshness(dataDate: nil, updatedAt: nil, isFallback: false))
    }

    func testSyncedTextNamesTheDayWhenNotToday() throws {
        let now = ISO8601DateFormatter().date(from: "2026-11-14T12:00:00Z")!
        let old = try XCTUnwrap(TodayFormat.syncedText("2026-11-10T08:21:00Z", now: now, calendar: utc))
        XCTAssertTrue(old.hasPrefix("Synced "))
        XCTAssertFalse(old.contains(":"))
        let same = try XCTUnwrap(TodayFormat.syncedText("2026-11-14T08:21:00Z", now: now, calendar: utc))
        XCTAssertTrue(same.contains(":"))
    }

    func testBaselineText() {
        let text = RecoveryHeroView.baselineText(score: 48, baseline: 61.2)
        XCTAssertEqual(text.delta, "−13")
        XCTAssertEqual(text.rest, "vs 30-day average of 61%")
    }

    // MARK: Zones

    func testZoneBandsMapAtTheirBoundaries() {
        XCTAssertEqual(RecoveryZone(score: 0).bandName, "Low")
        XCTAssertEqual(RecoveryZone(score: 33).bandName, "Low")
        XCTAssertEqual(RecoveryZone(score: 34).bandName, "Moderate")
        XCTAssertEqual(RecoveryZone(score: 66).bandName, "Moderate")
        XCTAssertEqual(RecoveryZone(score: 67).bandName, "High")
        XCTAssertEqual(RecoveryZone(score: 100).bandName, "High")
        XCTAssertEqual(ZoneScale.zones.map(\.bandRange), ["0–33", "34–66", "67–100"])
    }

    func testPinStaysOnTheScale() {
        XCTAssertEqual(ZoneScale.pinFraction(48), 0.48, accuracy: 0.0001)
        XCTAssertEqual(ZoneScale.pinFraction(-5), 0)
        XCTAssertEqual(ZoneScale.pinFraction(140), 1)
    }

    // MARK: Trends

    func testPartialDateOnlyWhenTodayHasAValue() {
        let now = Date()
        let today = ChartDate.key(now)
        let points = [TrendPoint(date: "2020-01-01", raw: 9, ma7: nil, ma30: nil),
                      TrendPoint(date: today, raw: 3, ma7: nil, ma30: nil)]
        XCTAssertEqual(TrendsStats.partialDate(points, now: now), today)
        XCTAssertNil(TrendsStats.partialDate([points[0]], now: now))
        XCTAssertNil(TrendsStats.partialDate([TrendPoint(date: today, raw: nil, ma7: nil, ma30: nil)], now: now))
    }

    func testPartialDayIsLeftOutOfTheAverage() {
        let points = [TrendPoint(date: "2026-11-12", raw: 10, ma7: 10, ma30: nil),
                      TrendPoint(date: "2026-11-13", raw: 14, ma7: 12, ma30: nil),
                      TrendPoint(date: "2026-11-14", raw: 1, ma7: 8, ma30: nil)]
        XCTAssertEqual(MetricChart.completeValues(points, partialDate: "2026-11-14"), [10, 14])
        XCTAssertEqual(MetricChart.completeValues(points, partialDate: nil), [10, 14, 1])
    }

    func testPreviousDayValueNeedsTheRealPreviousDay() {
        let points = [TrendPoint(date: "2026-11-12", raw: 9, ma7: nil, ma30: nil),
                      TrendPoint(date: "2026-11-14", raw: 2, ma7: nil, ma30: nil)]
        // Nov 13 is missing, so Nov 12 must not be called "yesterday".
        XCTAssertNil(MetricChart.previousDayValue(points: points, of: "2026-11-14"))
        let full = points + [TrendPoint(date: "2026-11-13", raw: 7, ma7: nil, ma30: nil)]
        XCTAssertEqual(MetricChart.previousDayValue(points: full, of: "2026-11-14"), 7)
    }

    func testRecentAverageExcludesThePartialDay() {
        var points = (1...7).map { TrendPoint(date: String(format: "2026-11-%02d", $0), raw: 10_000, ma7: nil, ma30: nil) }
        points.append(TrendPoint(date: "2026-11-08", raw: 1_000, ma7: nil, ma30: nil))
        XCTAssertEqual(TrendsStats.recentAverage(points, excluding: "2026-11-08"), 10_000)
        XCTAssertEqual(try XCTUnwrap(TrendsStats.recentAverage(points)), 8_714.2857, accuracy: 0.01)
    }

    // MARK: Progress

    func testYoyVerdict() {
        let up = StatsFormat.Change.percent(34), down = StatsFormat.Change.percent(-26)
        XCTAssertEqual(StatsFormat.yoyVerdict(changes: [up, up, up, down], priorYear: 2025),
                       "Ahead of 2025 on 3 of 4 measures so far.")
        XCTAssertEqual(StatsFormat.yoyVerdict(changes: [up, up], priorYear: 2025),
                       "Ahead of 2025 on all 2 measures so far.")
        XCTAssertEqual(StatsFormat.yoyVerdict(changes: [down, down, up], priorYear: 2025),
                       "Ahead of 2025 on 1 of 3 measures so far.")
        XCTAssertEqual(StatsFormat.yoyVerdict(changes: [down, down], priorYear: 2025),
                       "Behind 2025 on all 2 measures so far.")
        XCTAssertEqual(StatsFormat.yoyVerdict(changes: [.flat], priorYear: 2025), "Level with 2025 so far.")
        XCTAssertNil(StatsFormat.yoyVerdict(changes: [], priorYear: 2025))
    }

    func testPartialCaptionNamesTheCurrentMonth() {
        let window = StatsFormat.Window(start: "2026-08-17", end: "2026-11-14")
        XCTAssertEqual(StatsFormat.partialCaption(trend: [("2026-10", false), ("2026-11", true)], window: window),
                       "Faded bar: November so far.")
        XCTAssertEqual(StatsFormat.partialCaption(trend: [("2026-08", true), ("2026-11", true)], window: window),
                       "Faded bars are partial months.")
        XCTAssertNil(StatsFormat.partialCaption(trend: [("2026-10", false)], window: window))
    }

    func testWindowCaption() {
        XCTAssertEqual(StatsFormat.windowCaption(.init(start: "2026-08-17", end: "2026-11-14")), "Aug 17 – Nov 14")
    }

    func testSportColorsAreStableAndFromThePalette() {
        XCTAssertEqual(SportPalette.color(for: "unknown_sport_x"), SportPalette.color(for: "unknown_sport_x"))
        XCTAssertEqual(SportPalette.color(for: "Weightlifting"), Theme.Palette.hrv)
    }

    // MARK: Recovery and Sleep

    private func recoveryPayload(days: Int, hrv: Double) -> RecoveryPayload {
        let points = (0..<days).map { i -> TrendPoint in
            TrendPoint(date: ChartDate.key(Date().addingTimeInterval(Double(-i) * 86_400)), raw: hrv, ma7: nil, ma30: nil)
        }
        return RecoveryPayload(
            rangeLabel: "", kpi: [
                KPITile(key: .hrv, label: "HRV", value: 41, unit: "ms", precision: 0, delta: nil, href: nil, colorHex: "#000"),
                KPITile(key: .sleep, label: "Sleep", value: 5.3, unit: "h", precision: 1, delta: nil, href: nil, colorHex: "#000")
            ],
            recoveryTrend: points, hrvTrend: .init(points: points, anomalies: []), rhrTrend: [], spo2Trend: nil)
    }

    func testLatestReadingDateIgnoresServerToday() {
        let today = ChartDate.key(Date())
        let yesterday = ChartDate.key(Date().addingTimeInterval(-86_400))
        let series = [TrendPoint(date: yesterday, raw: 8000, ma7: nil, ma30: nil),
                      TrendPoint(date: today, raw: nil, ma7: nil, ma30: nil)]
        XCTAssertEqual(TrendsStats.latestReadingDate(series), yesterday)
        let keys = TodayFormat.partialKeys(metricDates: [.steps: TrendsStats.latestReadingDate(series)!], isFallback: false, now: Date())
        XCTAssertFalse(keys.contains(.steps))
        let live = series + [TrendPoint(date: today, raw: 900, ma7: nil, ma30: nil)]
        XCTAssertEqual(TrendsStats.latestReadingDate(live), today)
        XCTAssertNil(TrendsStats.latestReadingDate([TrendPoint(date: today, raw: nil, ma7: nil, ma30: nil)]))
    }

}
