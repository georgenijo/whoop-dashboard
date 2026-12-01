import Foundation
import XCTest
@testable import Coach

final class SleepRegularityTests: XCTestCase {
    private let okJSON = """
    {
      "status": "ok", "window_days": 30, "windows": [14, 30], "min_nights": 7, "min_sri_pairs": 5,
      "start": "2026-10-29", "end": "2026-11-27",
      "nights": [
        {"date": "2026-11-27", "bed_date": "2026-11-26", "bed_from_anchor": 3, "wake_from_anchor": 7, "hours": 8, "weekend": false}
      ],
      "sri": 84.4, "match_pct": 92.2, "sri_pairs": 29,
      "bedtime": {"median": 23, "sd_min": 12.5, "earliest": {"hour": 22.5, "date": "2026-11-02"}, "latest": {"hour": 0.25, "date": "2026-11-08"}},
      "wake": {"median": 7, "sd_min": 50, "earliest": {"hour": 6, "date": "2026-11-03"}, "latest": {"hour": 9.5, "date": "2026-11-09"}},
      "social_jetlag": {"minutes": 75, "weekday_mid": 3, "weekend_mid": 4.25, "weekday_nights": 20, "weekend_nights": 8},
      "rating": {"label": "Very regular", "tone": "good", "basis": "sri"},
      "tip": "Keep it up."
    }
    """

    private let insufficientJSON = """
    {
      "status": "insufficient", "window_days": 14, "windows": [14, 30], "min_nights": 7, "min_sri_pairs": 5,
      "start": "2026-11-14", "end": "2026-11-27", "nights": [],
      "sri": null, "match_pct": null, "sri_pairs": null, "bedtime": null, "wake": null,
      "social_jetlag": null, "rating": null, "tip": null
    }
    """

    private func decode(_ json: String) throws -> SleepRegularityPayload {
        try JSONDecoder().decode(SleepRegularityPayload.self, from: Data(json.utf8))
    }

    // MARK: Decoding

    func testDecodesOkPayload() throws {
        let p = try decode(okJSON)
        XCTAssertEqual(p.status, .ok)
        XCTAssertEqual(p.windowDays, 30)
        XCTAssertEqual(p.nights.first?.bedDate, "2026-11-26")
        XCTAssertEqual(p.bedtime?.sdMin, 12.5)
        XCTAssertEqual(p.socialJetlag?.weekendNights, 8)
        XCTAssertEqual(p.rating?.tone, .good)
        XCTAssertEqual(p.rating?.basis, .sri)
    }

    func testDecodesInsufficientPayload() throws {
        let p = try decode(insufficientJSON)
        XCTAssertEqual(p.status, .insufficient)
        XCTAssertNil(p.sri)
        XCTAssertNil(p.rating)
        XCTAssertEqual(
            SleepRegularityFormat.insufficientMessage(p),
            "Regularity needs at least 7 recorded nights in the last 14 days — 0 so far."
        )
    }

    // MARK: Formatting (mirrors the web formatClock / formatMinutes)

    func testClock() {
        XCTAssertEqual(SleepRegularityFormat.clock(23), "11:00pm")
        XCTAssertEqual(SleepRegularityFormat.clock(0), "12:00am")
        XCTAssertEqual(SleepRegularityFormat.clock(12), "12:00pm")
        XCTAssertEqual(SleepRegularityFormat.clock(7.5), "7:30am")
        XCTAssertEqual(SleepRegularityFormat.clock(24.25), "12:15am")
        XCTAssertEqual(SleepRegularityFormat.clock(-0.5), "11:30pm")
        XCTAssertEqual(SleepRegularityFormat.clock(23.999), "12:00am")
    }

    func testMinutes() {
        XCTAssertEqual(SleepRegularityFormat.minutes(12.4), "12 min")
        XCTAssertEqual(SleepRegularityFormat.minutes(-45), "45 min")
        XCTAssertEqual(SleepRegularityFormat.minutes(60), "1h")
        XCTAssertEqual(SleepRegularityFormat.minutes(80), "1h 20m")
    }

    func testCaptions() throws {
        let p = try decode(okJSON)
        XCTAssertEqual(SleepRegularityFormat.sri(p.sri), "84")
        XCTAssertEqual(SleepRegularityFormat.sri(nil), "—")
        // Ties round toward +∞ like the web's Math.round.
        XCTAssertEqual(SleepRegularityFormat.sri(-2.5), "-2")
        XCTAssertEqual(SleepRegularityFormat.sri(2.5), "3")
        XCTAssertEqual(SleepRegularityFormat.sri(-2.6), "-3")
        XCTAssertEqual(SleepRegularityFormat.sriCaption(p), "92% same state 24h later · 29 night pairs")
        XCTAssertEqual(SleepRegularityFormat.jetlagCaption(p.socialJetlag), "Weekend mid-sleep 4:15am vs weekday 3:00am")
        XCTAssertEqual(SleepRegularityFormat.jetlagCaption(nil), "Needs both weekday and weekend nights")
        XCTAssertEqual(SleepRegularityFormat.ratingCaption(.timing), "From bed/wake variability")

        let insufficient = try decode(insufficientJSON)
        XCTAssertEqual(SleepRegularityFormat.sriCaption(insufficient), "Needs 5 back-to-back nights (0 so far)")
    }

    // MARK: Chart geometry

    func testAxisGeometry() throws {
        let night = try decode(okJSON).nights[0]
        // 11pm bedtime = 5h after 6pm; 8h in bed ends 13h after 6pm (7am).
        XCTAssertEqual(SleepRegularityFormat.bedOffset(night), 5)
        XCTAssertEqual(SleepRegularityFormat.axisOffset(clock: 23), 5)
        XCTAssertEqual(SleepRegularityFormat.axisOffset(clock: 7), 13)
        XCTAssertEqual(SleepRegularityFormat.yFraction(10), 0.5)
        XCTAssertEqual(SleepRegularityFormat.yFraction(-3), 0)
        XCTAssertEqual(SleepRegularityFormat.yFraction(30), 1)
        XCTAssertEqual(SleepRegularityFormat.tickLabel(0), "6pm")
        XCTAssertEqual(SleepRegularityFormat.tickLabel(8), "2am")
        XCTAssertEqual(SleepRegularityFormat.dayIndex(start: "2026-10-29", date: "2026-11-27"), 29)
        XCTAssertEqual(SleepRegularityFormat.dayIndex(start: "2026-10-29", date: "2026-10-29"), 0)
        // Santiago's DST starts at local midnight on Sep 6, 2026; days must not collide.
        XCTAssertEqual(SleepRegularityFormat.dayIndex(start: "2026-09-06", date: "2026-09-07"), 1)
        XCTAssertEqual(SleepRegularityFormat.dayIndex(start: "2026-09-05", date: "2026-09-07"), 2)
        XCTAssertEqual(SleepRegularityFormat.nightSummary(night).hasSuffix("11:00pm → 7:00am (8.0h)"), true)
    }
}
