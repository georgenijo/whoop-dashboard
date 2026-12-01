import Foundation
import XCTest
@testable import Coach

final class HealthAlertsTests: XCTestCase {
    private let json = """
    {
      "as_of": "2026-11-27",
      "badge_count": 1,
      "alerts": [
        {"kind": "rhr_high", "severity": "watch", "title": "Resting HR running high",
         "detail": "Resting HR 57 bpm vs your 14-day baseline of 52.0 (+5.0 bpm), above it for 3 days.",
         "since": "2026-11-25", "days": 3, "help": "Hydrate.", "href": "/recovery"},
        {"kind": "overtraining", "severity": "brand_new", "title": "Overtraining score 2/3",
         "detail": "d", "since": null, "days": 7, "help": "h", "href": "/recovery"}
      ],
      "checks": [
        {"kind": "freshness", "label": "Data freshness", "status": "clear"},
        {"kind": "rhr_high", "label": "Resting HR vs baseline", "status": "flagged"},
        {"kind": "skin_temp", "label": "Skin temperature", "status": "covered"},
        {"kind": "resp_rate", "label": "Respiratory rate", "status": "something_else"}
      ]
    }
    """

    private func decode() throws -> HealthAlertsPayload {
        try JSONDecoder().decode(HealthAlertsPayload.self, from: Data(json.utf8))
    }

    func testDecodesServerShapeAndToleratesUnknownEnums() throws {
        let p = try decode()
        XCTAssertEqual(p.asOf, "2026-11-27")
        XCTAssertEqual(p.badgeCount, 1)
        XCTAssertEqual(p.alerts.count, 2)
        XCTAssertEqual(p.alerts[0].severity, .watch)
        XCTAssertEqual(p.alerts[1].severity, .info)
        XCTAssertEqual(p.checks[3].status, .insufficient)
    }

    func testShortDateMatchesWeb() {
        XCTAssertEqual(HealthAlertsFormat.shortDate("2026-11-24"), "Nov 24")
        XCTAssertEqual(HealthAlertsFormat.shortDate("2026-01-05"), "Jan 5")
        XCTAssertEqual(HealthAlertsFormat.shortDate("garbage"), "garbage")
    }

    func testSinceText() throws {
        let p = try decode()
        XCTAssertEqual(HealthAlertsFormat.since(p.alerts[0]), "since Nov 25 · 3 days")
        XCTAssertEqual(HealthAlertsFormat.since(p.alerts[1]), "last 7 days")
    }

    func testStatusAndSeverityLabels() {
        XCTAssertEqual(HealthAlertsFormat.statusLabel(.insufficient), "not enough data")
        XCTAssertEqual(HealthAlertsFormat.statusLabel(.covered), "in illness alert")
        XCTAssertEqual(HealthAlertsFormat.severityLabel(.act), "Act")
    }

    func testBasisAndSummaries() throws {
        let p = try decode()
        XCTAssertEqual(HealthAlertsFormat.basis(asOf: "2026-11-27"),
                       "Based on data through Nov 27 · fixed rules against your own baselines · guidance, not medical advice")
        XCTAssertTrue(HealthAlertsFormat.basis(asOf: nil).hasPrefix("No Whoop data yet · "))
        XCTAssertEqual(HealthAlertsFormat.clearSummary(p.checks), "1 of 4 checks are within your usual range.")
        XCTAssertEqual(HealthAlertsFormat.hubSummary(p), "Resting HR running high · +1 more")
    }

    func testChartTargets() throws {
        func alert(_ kind: String, _ href: String) -> HealthAlertsPayload.Alert {
            .init(kind: kind, severity: .info, title: "", detail: "", since: nil, days: nil, help: "", href: href)
        }
        XCTAssertEqual(HealthAlertsFormat.chartTarget(alert("hrv_low", "/recovery")), .recovery(.hrv))
        XCTAssertEqual(HealthAlertsFormat.chartTarget(alert("rhr_high", "/recovery")), .recovery(.rhr))
        XCTAssertEqual(HealthAlertsFormat.chartTarget(alert("illness", "/recovery")), .recovery(.score))
        XCTAssertEqual(HealthAlertsFormat.chartTarget(alert("sleep_debt", "/sleep")), .sleep)
        XCTAssertEqual(HealthAlertsFormat.chartTarget(alert("freshness", "/settings")), .settings)
        XCTAssertNil(HealthAlertsFormat.chartTarget(alert("x", "/elsewhere")))
    }

    func testLinkLabelsOnlyPromiseChartsThatExistNatively() {
        func alert(_ kind: String, _ href: String) -> HealthAlertsPayload.Alert {
            .init(kind: kind, severity: .info, title: "", detail: "", since: nil, days: nil, help: "", href: href)
        }
        XCTAssertEqual(HealthAlertsFormat.linkLabel(alert("hrv_low", "/recovery")), "See the chart")
        XCTAssertEqual(HealthAlertsFormat.linkLabel(alert("rhr_high", "/recovery")), "See the chart")
        XCTAssertEqual(HealthAlertsFormat.linkLabel(alert("skin_temp", "/recovery")), "Open Recovery")
        XCTAssertEqual(HealthAlertsFormat.linkLabel(alert("resp_rate", "/sleep")), "Open Sleep")
        XCTAssertEqual(HealthAlertsFormat.linkLabel(alert("freshness", "/settings")), "Open Settings")
        XCTAssertNil(HealthAlertsFormat.linkLabel(alert("x", "/elsewhere")))
    }
}
