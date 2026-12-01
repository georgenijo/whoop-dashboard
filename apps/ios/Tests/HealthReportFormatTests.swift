import XCTest
@testable import Coach

final class HealthReportFormatTests: XCTestCase {
    private func payload(empty: Bool = false, skinStat: HealthReportPayload.Stat? = nil) -> HealthReportPayload {
        let rec = HealthReportPayload.Stat(avg: 60, min: 40, max: 80, minDate: "2026-11-26", maxDate: "2026-11-27", n: 2)
        return HealthReportPayload(
            days: 7,
            dayOptions: [7, 30, 90],
            start: "2026-11-21",
            end: "2026-11-27",
            coverage: .init(days: 7, recoveryDays: 2, sleepNights: 1, strainDays: 0),
            metrics: [
                .init(key: "recovery", label: "Recovery", unit: "%", decimals: 0, stat: empty ? nil : rec),
                .init(key: "strain", label: "Day strain", unit: "", decimals: 1, stat: nil),
                .init(key: "skinTemp", label: "Skin temperature", unit: "°C", decimals: 1, stat: skinStat),
            ],
            skinTempMaxDeviation: skinStat == nil ? nil : .init(date: "2026-11-26", value: -0.5),
            workouts: .init(count: 2, totalSec: 3900),
            notable: .init(
                bestRecovery: empty ? nil : .init(date: "2026-11-27", value: 80),
                worstRecovery: empty ? nil : .init(date: "2026-11-26", value: 40),
                longestSleep: nil
            ),
            empty: empty
        )
    }

    func testWithUnitMatchesWebSpacing() {
        XCTAssertEqual(HealthReportFormat.withUnit(60, unit: "%", decimals: 0), "60%")
        XCTAssertEqual(HealthReportFormat.withUnit(36.54, unit: "°C", decimals: 1), "36.5°C")
        XCTAssertEqual(HealthReportFormat.withUnit(52.4, unit: "ms", decimals: 0), "52 ms")
        XCTAssertEqual(HealthReportFormat.withUnit(12.44, unit: "", decimals: 1), "12.4")
        XCTAssertEqual(HealthReportFormat.withUnit(7.25, unit: "h", decimals: 1), "7.3 h")
    }

    func testFixedMatchesJsToFixed() {
        // Expected values are what Node prints for x.toFixed(d).
        XCTAssertEqual(HealthReportFormat.fixed(8.35, 1), "8.3")
        XCTAssertEqual(HealthReportFormat.fixed(7.25, 1), "7.3")
        XCTAssertEqual(HealthReportFormat.fixed(1.005, 2), "1.00")
        XCTAssertEqual(HealthReportFormat.fixed(0.5, 0), "1")
        XCTAssertEqual(HealthReportFormat.fixed(2.5, 0), "3")
        XCTAssertEqual(HealthReportFormat.fixed(9.96, 1), "10.0")
        XCTAssertEqual(HealthReportFormat.fixed(99.5, 0), "100")
        XCTAssertEqual(HealthReportFormat.fixed(-0.25, 1), "-0.3")
        XCTAssertEqual(HealthReportFormat.fixed(60, 0), "60")
        XCTAssertEqual(HealthReportFormat.fixed(12.44, 1), "12.4")
    }

    func testStalePeriodIsNeverPresented() {
        let p = payload() // days: 7
        XCTAssertEqual(HealthReportPayload.matching(p, loadedRange: .d7, selected: .d7), p)
        // Switched to 30 while the 7-day payload is still the loaded one.
        XCTAssertNil(HealthReportPayload.matching(p, loadedRange: .d7, selected: .d30))
        XCTAssertNil(HealthReportPayload.matching(p, loadedRange: nil, selected: .d7))
        XCTAssertNil(HealthReportPayload.matching(nil, loadedRange: .d7, selected: .d7))
        XCTAssertNil(HealthReportPayload.matching(p, loadedRange: .d30, selected: .d30))
    }

    func testDatesAreUtcAndEnglish() {
        XCTAssertEqual(HealthReportFormat.date("2026-11-27"), "Fri, Nov 27")
        XCTAssertEqual(HealthReportFormat.date("2026-11-27", withYear: true), "Fri, Nov 27, 2026")
        XCTAssertEqual(HealthReportFormat.range(start: "2026-11-21", end: "2026-11-27"),
                       "Sat, Nov 21, 2026 – Fri, Nov 27, 2026")
        XCTAssertEqual(HealthReportFormat.date("bogus"), "bogus")
    }

    func testDuration() {
        XCTAssertEqual(HealthReportFormat.duration(seconds: 0), "0 m")
        XCTAssertEqual(HealthReportFormat.duration(seconds: 45 * 60), "45 m")
        XCTAssertEqual(HealthReportFormat.duration(seconds: 3900), "1 h 05 m")
    }

    func testSignedCelsiusUsesTrueMinus() {
        XCTAssertEqual(HealthReportFormat.signedCelsius(0.42), "+0.4°C")
        XCTAssertEqual(HealthReportFormat.signedCelsius(-0.5), "−0.5°C")
    }

    func testCoverageAndNotable() {
        let p = payload()
        XCTAssertEqual(HealthReportFormat.coverage(p.coverage), [
            "2/7 days scored recovery", "1/7 nights of sleep", "0/7 days of strain",
        ])
        XCTAssertEqual(HealthReportFormat.notable(p.notable.bestRecovery, render: HealthReportFormat.recoveryValue),
                       "80% · Fri, Nov 27")
        XCTAssertEqual(HealthReportFormat.notable(nil, render: HealthReportFormat.sleepValue), "—")
    }

    func testSkinTempHiddenOnlyWhenEmpty() {
        XCTAssertEqual(payload().visibleMetrics.map(\.key), ["recovery", "strain"])
        let skin = HealthReportPayload.Stat(avg: 33.5, min: 33, max: 34, minDate: "2026-11-26", maxDate: "2026-11-27", n: 2)
        XCTAssertEqual(payload(skinStat: skin).visibleMetrics.map(\.key), ["recovery", "strain", "skinTemp"])
    }

    func testShareTextCoversEverySection() {
        let skin = HealthReportPayload.Stat(avg: 33.5, min: 33, max: 34, minDate: "2026-11-26", maxDate: "2026-11-27", n: 2)
        let text = HealthReportFormat.shareText(payload(skinStat: skin))
        XCTAssertTrue(text.hasPrefix("Health summary · last 7 days\nSat, Nov 21, 2026 – Fri, Nov 27, 2026"))
        XCTAssertTrue(text.contains("Recovery: 60% · min 40% (Thu, Nov 26) · max 80% (Fri, Nov 27) · 2 days"))
        XCTAssertTrue(text.contains("Day strain: No data"))
        XCTAssertTrue(text.contains("−0.5°C on Thu, Nov 26."))
        XCTAssertTrue(text.contains("Total time: 1 h 05 m"))
        XCTAssertTrue(text.contains("Worst recovery: 40% · Thu, Nov 26"))
        XCTAssertTrue(text.contains("Longest sleep: —"))
        XCTAssertTrue(text.hasSuffix("This is not medical advice."))
    }

    func testShareTextForEmptyReport() {
        let text = HealthReportFormat.shareText(payload(empty: true))
        XCTAssertTrue(text.contains(HealthReportFormat.emptyMessage))
        XCTAssertFalse(text.contains("DAILY METRICS"))
    }

    func testDecodesRouteEnvelope() throws {
        let json = """
        {"days":30,"day_options":[7,30,90],"start":"2026-10-29","end":"2026-11-27",
         "coverage":{"days":30,"recovery_days":1,"sleep_nights":0,"strain_days":0},
         "metrics":[{"key":"recovery","label":"Recovery","unit":"%","decimals":0,
           "stat":{"avg":50,"min":50,"max":50,"min_date":"2026-11-27","max_date":"2026-11-27","n":1}},
           {"key":"hrv","label":"HRV","unit":"ms","decimals":0,"stat":null}],
         "skin_temp_max_deviation":null,"workouts":{"count":0,"total_sec":0},
         "notable":{"best_recovery":{"date":"2026-11-27","value":50},"worst_recovery":null,"longest_sleep":null},
         "empty":false}
        """
        let p = try JSONDecoder().decode(HealthReportPayload.self, from: Data(json.utf8))
        XCTAssertEqual(p.days, 30)
        XCTAssertEqual(p.metrics.first?.stat?.minDate, "2026-11-27")
        XCTAssertNil(p.metrics.last?.stat)
        XCTAssertEqual(p.notable.bestRecovery?.value, 50)
    }

    func testAvailabilityOnlyHidesOn404() {
        XCTAssertEqual(HealthReportService.availability(after: APIError.serverError(404)), false)
        XCTAssertNil(HealthReportService.availability(after: APIError.serverError(500)))
        XCTAssertNil(HealthReportService.availability(after: APIError.unauthorized))
    }

    func testInitialDaysSnapToAllowlist() {
        XCTAssertEqual(HealthReportView.rangeOptions.map(\.days), HealthReportService.dayOptions)
    }
}
