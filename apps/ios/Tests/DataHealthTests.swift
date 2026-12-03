import Foundation
import XCTest
@testable import Coach

final class DataHealthTests: XCTestCase {
    private func metric(key: String = "recovery", kind: String = "daily", status: String = "complete",
                        present: Int = 30, expected: Int = 30, pct: Int? = 100, missing: Int = 0,
                        gap: DataHealthPayload.Gap? = nil, days: Int = 30) -> DataHealthPayload.Metric {
        DataHealthPayload.Metric(key: key, label: "Recovery score", group: "Recovery", kind: kind,
                                 days: (0..<days).map { .init(date: "2026-11-\(String(format: "%02d", $0 + 1))", state: "present") },
                                 present: present, expected: expected, pct: pct, missing: missing,
                                 longestGap: gap, gapCount: gap == nil ? 0 : 1, lastDate: nil,
                                 status: status, affects: "Affects things.")
    }

    private func payload(metrics: [DataHealthPayload.Metric], latest: String? = "2026-11-27",
                         warnings: [DataHealthPayload.Warning] = [], warningTotal: Int = 0) -> DataHealthPayload {
        DataHealthPayload(today: "2026-11-27", window: 30, windows: [30, 90], tz: "America/New_York",
                          start: "2026-10-29", dates: [], metrics: metrics, overallPct: 90,
                          warnings: warnings, warningTotal: warningTotal, sync: [],
                          latestDataDate: latest, requirements: [])
    }

    // MARK: Decoding

    func testDecodesServerPayload() throws {
        let json = """
        {
          "today": "2026-11-27", "window": 30, "windows": [30, 90], "tz": "UTC",
          "start": "2026-10-29", "dates": ["2026-11-26", "2026-11-27"],
          "metrics": [{
            "key": "sleep", "label": "Sleep", "group": "Sleep", "kind": "daily",
            "days": [{"date": "2026-11-26", "state": "missing"}, {"date": "2026-11-27", "state": "pending"}],
            "present": 0, "expected": 1, "pct": 0, "missing": 1,
            "longestGap": {"start": "2026-11-26", "end": "2026-11-26", "days": 1}, "gapCount": 1,
            "lastDate": null, "status": "none", "affects": "Missing nights skew sleep debt."
          }, {
            "key": "spo2", "label": "Blood oxygen (SpO2)", "group": "Recovery", "kind": "daily",
            "days": [], "present": 0, "expected": 0, "pct": null, "missing": 0, "longestGap": null,
            "gapCount": 0, "lastDate": null, "status": "not-recorded", "affects": "Info."
          }],
          "overallPct": null,
          "warnings": [{"kind": "duplicate-sleep", "date": "2026-11-20", "title": "2 main sleeps on one day", "detail": "d"}],
          "warningTotal": 1,
          "sync": [{"source": "manual", "label": "Manual sync", "lastOkAt": null,
                    "lastErrorAt": "2026-11-27T14:00:00.000Z", "failing": "Whoop 503"}],
          "latestDataDate": null,
          "requirements": [{"key": "sleep-plan", "feature": "Tonight's sleep plan", "need": 5, "have": 2,
                            "lookbackDays": 14, "met": false, "explanation": "Needs more."}]
        }
        """
        let p = try JSONDecoder().decode(DataHealthPayload.self, from: Data(json.utf8))
        XCTAssertEqual(p.window, 30)
        XCTAssertEqual(p.windows, [30, 90])
        XCTAssertNil(p.overallPct)
        XCTAssertEqual(p.metrics.count, 2)
        XCTAssertEqual(p.metrics[0].longestGap?.days, 1)
        XCTAssertTrue(p.metrics[1].isNotRecorded)
        XCTAssertEqual(p.sync.first?.failing, "Whoop 503")
        XCTAssertEqual(p.requirements.first?.lookbackDays, 14)
        // Not-recorded sensors are left out of the daily totals, as on web.
        XCTAssertEqual(DataHealthLogic.dailyMetrics(p).map(\.key), ["sleep"])
        XCTAssertEqual(DataHealthLogic.totalMissing(p), 1)
        XCTAssertFalse(DataHealthLogic.hasAnyData(p))
    }

    // MARK: Dates

    func testShortDateAndGapRange() {
        XCTAssertEqual(DataHealthLogic.shortDate("2026-11-27"), "Nov 27")
        XCTAssertEqual(DataHealthLogic.shortDate("bogus"), "bogus")
        XCTAssertEqual(DataHealthLogic.gapRange(start: "2026-11-10", end: "2026-11-12"), "Nov 10–Nov 12")
        XCTAssertEqual(DataHealthLogic.gapRange(start: "2026-11-10", end: "2026-11-10"), "Nov 10")
    }

    func testDaysBetweenAcrossDST() {
        XCTAssertEqual(DataHealthLogic.daysBetween("2026-10-31", "2026-11-02"), 2)
        XCTAssertEqual(DataHealthLogic.daysBetween("2026-11-27", "2026-11-27"), 0)
        XCTAssertNil(DataHealthLogic.daysBetween("x", "2026-11-27"))
    }

    func testInstantInUserZone() {
        XCTAssertEqual(DataHealthLogic.instant("2026-11-27T14:00:00.000Z", tz: "America/New_York"), "Nov 27, 9:00 AM")
        XCTAssertEqual(DataHealthLogic.instant("2026-11-27T14:00:00Z", tz: "UTC"), "Nov 27, 2:00 PM")
        XCTAssertEqual(DataHealthLogic.instant("2026-11-27T14:00:00Z", tz: "Not/AZone"), "Nov 27, 2:00 PM")
    }

    func testNewestCaption() {
        XCTAssertEqual(DataHealthLogic.newestCaption(latest: nil, today: "2026-11-27"), "No Whoop data yet")
        XCTAssertEqual(DataHealthLogic.newestCaption(latest: "2026-11-27", today: "2026-11-27"), "Up to date (today)")
        XCTAssertEqual(DataHealthLogic.newestCaption(latest: "2026-11-26", today: "2026-11-27"), "1 day ago")
        XCTAssertEqual(DataHealthLogic.newestCaption(latest: "2026-11-20", today: "2026-11-27"), "7 days ago")
    }

    // MARK: Metric rows (same copy as the web view)

    func testMetricRowWording() {
        let full = metric()
        XCTAssertEqual(DataHealthLogic.metricSubtitle(full), "No gaps")
        XCTAssertEqual(DataHealthLogic.metricValue(full), "100%")
        XCTAssertEqual(DataHealthLogic.metricCaption(full), "30/30 days · Complete")

        let gappy = metric(status: "good", present: 27, pct: 90, missing: 3,
                           gap: .init(start: "2026-11-10", end: "2026-11-12", days: 3))
        XCTAssertEqual(DataHealthLogic.metricSubtitle(gappy), "Longest gap 3d · Nov 10–Nov 12")
        XCTAssertEqual(DataHealthLogic.metricCaption(gappy), "27/30 days · Good")

        let poor = metric(status: "poor", present: 5, pct: 17)
        XCTAssertEqual(DataHealthLogic.metricCaption(poor), "5/30 days · Sparse")

        let empty = metric(status: "none", present: 0, pct: 0)
        XCTAssertEqual(DataHealthLogic.metricSubtitle(empty), "Nothing recorded yet")

        let workouts = metric(key: "workouts", kind: "activity", status: "activity", present: 1, pct: 3)
        XCTAssertEqual(DataHealthLogic.metricSubtitle(workouts), "1 active day")
        XCTAssertEqual(DataHealthLogic.metricValue(workouts), "1/30")
        XCTAssertEqual(DataHealthLogic.metricCaption(workouts), "Activity")
        XCTAssertEqual(DataHealthLogic.stripAccessibilityLabel(workouts), "Recovery score: 1 of 30 days had a workout")

        let spo2 = metric(key: "spo2", status: "not-recorded", present: 0, expected: 0, pct: nil)
        XCTAssertEqual(DataHealthLogic.metricValue(spo2), "—")
        XCTAssertEqual(DataHealthLogic.metricCaption(spo2), "Not recorded")
        XCTAssertEqual(DataHealthLogic.metricSubtitle(spo2), "Your device didn't report this metric in this window")
    }

    func testTotalsAndGappyExcludeActivityAndNotRecorded() {
        let p = payload(metrics: [
            metric(key: "recovery", status: "good", present: 27, pct: 90, missing: 3),
            metric(key: "workouts", kind: "activity", status: "activity", present: 2, missing: 0),
            metric(key: "spo2", status: "not-recorded", present: 0, pct: nil),
            metric(key: "sleep", status: "patchy", present: 20, pct: 67, missing: 10),
        ])
        XCTAssertEqual(DataHealthLogic.totalMissing(p), 13)
        XCTAssertEqual(DataHealthLogic.dailyMetrics(p).count, 2)
        XCTAssertEqual(DataHealthLogic.gappy(p).map(\.key), ["recovery", "sleep"])
        XCTAssertTrue(DataHealthLogic.hasAnyData(p))
        XCTAssertEqual(DataHealthLogic.hubCaption(p), "13 missing metric-days · newest Nov 27")
        XCTAssertEqual(DataHealthLogic.hubCaption(payload(metrics: [], latest: nil)), "0 missing metric-days · no data yet")
    }

    // MARK: Requirements, warnings, sync

    func testRequirementMeta() {
        let r = DataHealthPayload.Requirement(key: "sleep-plan", feature: "Tonight's sleep plan", need: 5, have: 2,
                                              lookbackDays: 14, met: false, explanation: "")
        XCTAssertEqual(DataHealthLogic.requirementMeta(r), "2/5 days · last 14d · Needs more data")
        let ok = DataHealthPayload.Requirement(key: "x", feature: "", need: 5, have: 9, lookbackDays: 14, met: true, explanation: "")
        XCTAssertEqual(DataHealthLogic.requirementMeta(ok), "9/5 days · last 14d · Ready")
    }

    func testMoreWarningsNote() {
        let w = DataHealthPayload.Warning(kind: "overlap", date: "2026-11-20", title: "t", detail: "d")
        XCTAssertNil(DataHealthLogic.moreWarningsNote(payload(metrics: [], warnings: [w], warningTotal: 1)))
        XCTAssertEqual(DataHealthLogic.moreWarningsNote(payload(metrics: [], warnings: [w], warningTotal: 25)),
                       "Showing the newest 1 of 25.")
    }

    func testSyncBadgeAndDetail() {
        let failing = DataHealthPayload.SyncSource(source: "manual", label: "Manual sync",
                                                   lastOkAt: "2026-11-26T13:14:00.000Z",
                                                   lastErrorAt: "2026-11-27T14:00:00.000Z", failing: "Whoop 503")
        XCTAssertEqual(DataHealthLogic.syncBadge(failing).text, "Last attempt failed")
        XCTAssertEqual(DataHealthLogic.syncBadge(failing).tone, .bad)
        XCTAssertEqual(DataHealthLogic.syncDetail(failing, tz: "America/New_York"),
                       "Last success Nov 26, 8:14 AM · failed Nov 27, 9:00 AM: Whoop 503")

        let ok = DataHealthPayload.SyncSource(source: "webhook", label: "Real-time updates",
                                              lastOkAt: "2026-11-27T14:00:00Z", lastErrorAt: nil, failing: nil)
        XCTAssertEqual(DataHealthLogic.syncBadge(ok).text, "OK")

        let never = DataHealthPayload.SyncSource(source: "coach", label: "Coach-triggered sync",
                                                 lastOkAt: nil, lastErrorAt: "2026-11-27T14:00:00Z", failing: nil)
        XCTAssertEqual(DataHealthLogic.syncBadge(never).text, "Never succeeded")
        XCTAssertEqual(DataHealthLogic.syncDetail(never, tz: "UTC"), "No successful sync yet")

        XCTAssertEqual(DataHealthLogic.emptySyncText(latest: nil), "No sync history recorded.")
        XCTAssertEqual(DataHealthLogic.emptySyncText(latest: "2026-11-27"),
                       "No sync history recorded. Your newest data is from Nov 27.")
    }

    // MARK: Feature gate

    func testFeatureOffIsOnly404() {
        XCTAssertTrue(DataHealthLogic.isFeatureOff(APIError.serverError(404)))
        XCTAssertFalse(DataHealthLogic.isFeatureOff(APIError.serverError(500)))
        XCTAssertFalse(DataHealthLogic.isFeatureOff(APIError.unauthorized))
        XCTAssertEqual(DataHealthLogic.describe(APIError.serverError(404)), "Data health isn't available right now.")
        XCTAssertEqual(DataHealthLogic.describe(APIError.serverError(500)), "The server had a problem (500).")
    }
}
