import XCTest
@testable import Coach

final class WeeklyFormatTests: XCTestCase {
    private typealias Metric = WeeklyPayload.Metric

    private func metric(_ key: String, unit: String, decimals: Int, current: Double? = nil, previous: Double? = nil,
                        delta: Double? = nil, direction: Metric.Direction? = nil, tone: Metric.Tone? = nil) -> Metric {
        Metric(key: key, label: key, unit: unit, decimals: decimals, current: current, previous: previous,
               delta: delta, direction: direction, tone: tone)
    }

    func testDayAndRangeMatchWebFormatDay() {
        XCTAssertEqual(WeeklyFormat.day("2026-11-27"), "Fri, Nov 27")
        XCTAssertEqual(WeeklyFormat.range(.init(start: "2026-11-21", end: "2026-11-27")), "Sat, Nov 21 – Fri, Nov 27")
        XCTAssertEqual(WeeklyFormat.day("garbage"), "garbage")
    }

    func testValueFormatsEachUnit() {
        XCTAssertEqual(WeeklyFormat.value(metric("recovery", unit: "%", decimals: 0), 62.5), "63%")
        XCTAssertEqual(WeeklyFormat.value(metric("hrv", unit: "ms", decimals: 0), 54.2), "54 ms")
        XCTAssertEqual(WeeklyFormat.value(metric("strain", unit: "", decimals: 1), 12.44), "12.4")
        XCTAssertEqual(WeeklyFormat.value(metric("sleepHours", unit: "h", decimals: 1), 7.0833), "7h 05m")
        XCTAssertEqual(WeeklyFormat.value(metric("hrv", unit: "ms", decimals: 0), nil), "—")
    }

    func testDeltaMatchesWebWording() {
        XCTAssertEqual(WeeklyFormat.delta(metric("recovery", unit: "%", decimals: 0, delta: 4.4, direction: .up, tone: .good)), "▲ +4 pts")
        XCTAssertEqual(WeeklyFormat.delta(metric("rhr", unit: "bpm", decimals: 0, delta: -2.6, direction: .down, tone: .good)), "▼ −3 bpm")
        XCTAssertEqual(WeeklyFormat.delta(metric("sleepHours", unit: "h", decimals: 1, delta: -0.4, direction: .down, tone: .bad)), "▼ −24 min")
        XCTAssertEqual(WeeklyFormat.delta(metric("strain", unit: "", decimals: 1, delta: 1.25, direction: .up, tone: .neutral)), "▲ +1.3")
        XCTAssertEqual(WeeklyFormat.delta(metric("hrv", unit: "ms", decimals: 0, delta: 1, direction: .flat, tone: .neutral)), "no real change")
        XCTAssertEqual(WeeklyFormat.delta(metric("hrv", unit: "ms", decimals: 0)), "—")
    }

    func testMinutesSpreadAndRecoveryDay() {
        XCTAssertEqual(WeeklyFormat.minutes(45), "45m")
        XCTAssertEqual(WeeklyFormat.minutes(65), "1h 05m")
        XCTAssertEqual(WeeklyFormat.minutes(119.6), "2h 00m")
        XCTAssertEqual(WeeklyFormat.spread(41.6), "±42 min")
        XCTAssertEqual(WeeklyFormat.recoveryDay(.init(date: "2026-11-27", value: 74.4)), "74% · Fri, Nov 27")
        XCTAssertEqual(WeeklyFormat.recoveryDay(nil), "—")
    }

    func testDecodesServerPayloadAndToleratesUnknownEnums() throws {
        let json = """
        {"current":{"start":"2026-11-21","end":"2026-11-27"},"previous":{"start":"2026-11-14","end":"2026-11-20"},
         "current_scored_days":5,"previous_scored_days":2,"min_scored_days":4,"comparable":false,"empty":false,
         "metrics":[{"key":"recovery","label":"Recovery","unit":"%","decimals":0,"current":61.2,"previous":null,
                     "current_n":5,"previous_n":2,"delta":null,"direction":"sideways","tone":null}],
         "best_recovery":{"date":"2026-11-25","value":80},"worst_recovery":null,
         "short_nights":2,"sleep_nights":5,"consistency":null,
         "workouts":{"count":1,"total_min":45,"zone2_min":null},"highlights":["Average recovery this week was 61%"]}
        """
        let p = try JSONDecoder().decode(WeeklyPayload.self, from: Data(json.utf8))
        XCTAssertFalse(p.comparable)
        XCTAssertEqual(p.metrics.first?.currentN, 5)
        XCTAssertNil(p.metrics.first?.direction)
        XCTAssertEqual(p.bestRecovery, .init(date: "2026-11-25", value: 80))
        XCTAssertNil(p.workouts.zone2Min)
        XCTAssertEqual(WeeklyFormat.notComparable(p),
                       "Not enough data to compare weeks — a comparison needs at least 4 scored days in each week (this week: 5, last week: 2). Showing this week only.")
        XCTAssertEqual(WeeklyReviewEntry.preview(p), "Average recovery this week was 61%")

        let share = WeeklyFormat.shareText(p)
        XCTAssertTrue(share.hasPrefix("Weekly review\nSat, Nov 21 – Fri, Nov 27\n"))
        XCTAssertTrue(share.contains("• Average recovery this week was 61%"))
        XCTAssertTrue(share.contains("Recovery: 61%\n"))
        XCTAssertFalse(share.contains("last week"))
        XCTAssertTrue(share.contains("Nights under 7 h: 2 of 5"))
        XCTAssertTrue(share.contains("Zone 2: —"))
    }
}
