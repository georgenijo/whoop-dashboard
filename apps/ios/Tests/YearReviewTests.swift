import XCTest
@testable import Coach

final class YearReviewTests: XCTestCase {
    private static let json = """
    {
      "year": 2025, "current_year": 2026, "min_year": 2012, "min_month_days": 5,
      "start": "2025-01-01", "end": "2025-12-31", "is_current_year": false,
      "days_in_year": 365, "days_elapsed": 365, "has_data": true, "days_scored": 1234,
      "averages": { "recovery": 61.5, "hrv": 58.4, "rhr": null, "sleep_hours": 7.0833, "strain": 11.26 },
      "months": [
        { "month": 1, "label": "January", "scored_days": 30, "recovery": 70.2, "hrv": 60, "rhr": 50,
          "sleep_hours": 7.5, "consistency": 72.4, "consistency_nights": 28, "partial": false }
      ],
      "best_month": { "month": 1, "label": "January", "scored_days": 30, "recovery": 70.2, "hrv": 60, "rhr": 50,
          "sleep_hours": 7.5, "consistency": 72.4, "consistency_nights": 28, "partial": false },
      "worst_month": null,
      "green_streak": { "days": 9, "start": "2025-03-04", "end": "2025-03-12" },
      "green_days": 120,
      "highest_strain_day": { "value": 19.04, "date": "2025-07-04" },
      "workouts": { "count": 210, "minutes": 9000.4, "zone_minutes": [100, 200, 300, 40, 5],
        "top_sports": [{ "sport": "Running", "count": 90, "minutes": 4000 }] },
      "consistency_trend": { "from": { "label": "January", "value": 70 }, "to": { "label": "October", "value": 64.4 }, "delta": -5.6 },
      "personal_bests": { "highest_hrv": { "value": 112.4, "date": "2025-02-01" }, "lowest_rhr": null,
        "longest_sleep_hours": { "value": 10.5, "date": "2025-12-25" } },
      "highlights": ["You were scored on 1,234 days."]
    }
    """

    private func decode() throws -> YearReviewPayload {
        try JSONDecoder().decode(YearReviewPayload.self, from: Data(Self.json.utf8))
    }

    func testDecodesServerContract() throws {
        let r = try decode()
        XCTAssertEqual(r.year, 2025)
        XCTAssertEqual(r.currentYear, 2026)
        XCTAssertNil(r.averages.rhr)
        XCTAssertEqual(r.months.first?.consistencyNights, 28)
        XCTAssertEqual(r.workouts.zoneMinutes.count, 5)
        XCTAssertEqual(r.greenStreak?.days, 9)
        XCTAssertNil(r.personalBests.lowestRhr)
    }

    func testValueMatchesWebFmt() {
        XCTAssertEqual(YearReviewFormat.value(nil, unit: "%"), "—")
        XCTAssertEqual(YearReviewFormat.value(61.5, unit: "%"), "62%")
        XCTAssertEqual(YearReviewFormat.value(11.26, dp: 1), "11.3")
        XCTAssertEqual(YearReviewFormat.value(1234, unit: " ms"), "1234 ms")
    }

    func testHoursAndInt() {
        XCTAssertEqual(YearReviewFormat.hours(7.0833), "7h 05m")
        XCTAssertEqual(YearReviewFormat.hours(nil), "—")
        XCTAssertEqual(YearReviewFormat.int(1234.6), "1,235")
    }

    func testShortDateAndCaption() throws {
        XCTAssertEqual(YearReviewFormat.shortDate("2025-03-04"), "Mar 4")
        XCTAssertEqual(YearReviewFormat.shortDate("garbage"), "garbage")
        XCTAssertEqual(YearReviewFormat.periodCaption(try decode()), "Jan 1 – Dec 31, 2025 · 365-day year")
    }

    func testConsistencyTrendLabel() throws {
        XCTAssertEqual(YearReviewFormat.consistencyTrend(try decode().consistencyTrend), "−6 pts Jan → Oct")
        XCTAssertEqual(YearReviewFormat.consistencyTrend(nil), "not enough nights for a trend")
    }

    func testConsistencyTrendRoundsLikeWeb() {
        let t = YearReviewPayload.ConsistencyTrend(from: .init(label: "January", value: 70),
                                                   to: .init(label: "June", value: 64.5), delta: -5.5)
        XCTAssertEqual(YearReviewFormat.consistencyTrend(t), "−5 pts Jan → Jun")
    }

    func testJsRoundMatchesMathRound() {
        XCTAssertEqual(YearReviewFormat.jsRound(-5.5), -5)
        XCTAssertEqual(YearReviewFormat.jsRound(5.5), 6)
        XCTAssertEqual(YearReviewFormat.jsRound(0.49999999999999994), 0)
        XCTAssertEqual(YearReviewFormat.jsRound(-0.5), 0)
    }

    func testFailureBanner() {
        XCTAssertEqual(YearReviewFormat.failureBanner(requested: 2024, shown: 2025), "Couldn't load 2024. Showing 2025.")
        XCTAssertEqual(YearReviewFormat.failureBanner(requested: nil, shown: 2025),
                       "Refresh failed. Showing previously loaded readings.")
        XCTAssertEqual(YearReviewFormat.failureBanner(requested: 2025, shown: 2025),
                       "Refresh failed. Showing previously loaded readings.")
    }

    func testYearPickerBounds() throws {
        let r = try decode()
        XCTAssertEqual(YearReviewFormat.previousYear(r), 2024)
        XCTAssertEqual(YearReviewFormat.nextYear(r), 2026)
        XCTAssertEqual(YearReviewFormat.selectableYears(r).first, 2026)
        XCTAssertEqual(YearReviewFormat.selectableYears(r).last, 2012)
    }

    func testBarFractionClamps() {
        XCTAssertEqual(YearReviewFormat.barFraction(0), 0.02)
        XCTAssertEqual(YearReviewFormat.barFraction(150), 1)
    }

    func testStandoutsWording() throws {
        let s = YearReviewStats.standouts(try decode())
        XCTAssertEqual(s[0], .init(label: "Best month", value: "January", sub: "70% avg recovery"))
        XCTAssertEqual(s[1].sub, "Needs two ranked months")
        XCTAssertEqual(s[2].sub, "Mar 4 – Mar 12 · 120 green days total")
        XCTAssertEqual(s[3].value, "19.0")
        XCTAssertEqual(s[5].sub, "150 h total")
        let pb = YearReviewStats.personalBests(try decode())
        XCTAssertEqual(pb[0].value, "112 ms")
        XCTAssertEqual(pb[1], .init(label: "Lowest RHR", value: "—", sub: "No data"))
        XCTAssertEqual(pb[2].value, "10h 30m")
    }

    func testHubSummary() throws {
        XCTAssertEqual(YearReviewFormat.hubSummary(try decode()), "2025 · 1,234 days scored · 62% avg recovery")
    }

    func testDisabledIsOnly404() {
        XCTAssertTrue(YearReviewService.isDisabled(APIError.serverError(404)))
        XCTAssertFalse(YearReviewService.isDisabled(APIError.serverError(500)))
        XCTAssertFalse(YearReviewService.isDisabled(APIError.unauthorized))
    }
}
