import XCTest
@testable import Coach

final class TodayWorkoutsTests: XCTestCase {
    private let utc = TimeZone(identifier: "UTC")!
    private let tokyo = TimeZone(identifier: "Asia/Tokyo")!
    private let losAngeles = TimeZone(identifier: "America/Los_Angeles")!

    private func instant(_ iso: String) -> Date {
        ISO8601DateFormatter().date(from: iso)!
    }

    private func dashboardJSON(today: String?) -> Data {
        let todayField = today.map { #","today": \#($0)"# } ?? ""
        return Data(#"""
        {
          "data_date": "2026-12-06",
          "is_fallback": false,
          "recovery_hero": {"score": 70, "hrv_ms": 55, "rhr_bpm": 50, "updated_at": null},
          "ai_insight": null,
          "kpi": [],
          "prs": {},
          "recovery_trend": []\#(todayField)
        }
        """#.utf8)
    }

    // MARK: decoding

    func testDecodesTodayWorkoutsWhenPresent() throws {
        let json = #"""
        {"date": "2026-12-06", "workouts": [
          {"id": "w2", "sport": "Cycling", "start_time_iso": "2026-12-06T18:00:00.000Z",
           "duration_sec": 3600, "distance_m": 20000, "avg_hr": 140, "max_hr": 170, "strain": 11.2},
          {"id": "w1", "sport": null, "start_time_iso": null, "duration_sec": null,
           "distance_m": null, "avg_hr": null, "max_hr": null, "strain": null}
        ]}
        """#
        let payload = try JSONDecoder().decode(DashboardPayload.self, from: dashboardJSON(today: json))
        let today = try XCTUnwrap(payload.today)
        XCTAssertEqual(today.date, "2026-12-06")
        XCTAssertEqual(today.workouts.map(\.id), ["w2", "w1"])
        XCTAssertEqual(today.workouts[0].sport, "Cycling")
        XCTAssertEqual(today.workouts[0].startTimeIso, "2026-12-06T18:00:00.000Z")
        XCTAssertEqual(today.workouts[0].strain, 11.2)
        XCTAssertNil(today.workouts[1].sport)
    }

    func testDecodesEmptyTodayAsNoWorkouts() throws {
        let payload = try JSONDecoder().decode(
            DashboardPayload.self, from: dashboardJSON(today: #"{"date": "2026-12-06", "workouts": []}"#))
        XCTAssertEqual(payload.today?.workouts.count, 0)
    }

    func testDecodesResponsesFromServersThatPredateToday() throws {
        let payload = try JSONDecoder().decode(DashboardPayload.self, from: dashboardJSON(today: nil))
        XCTAssertNil(payload.today)
        XCTAssertEqual(payload.dataDate, "2026-12-06")
        XCTAssertEqual(payload.recoveryHero.score, 70)
    }

    // MARK: midnight rollover

    private func today(_ date: String, ids: [String] = ["w"]) -> DashboardPayload.Today {
        .init(date: date, workouts: ids.map {
            .init(id: $0, sport: "Running", startTimeIso: nil, durationSec: 60, distanceM: nil,
                  avgHr: nil, maxHr: nil, strain: nil)
        })
    }

    func testDateKeyUsesTheGivenZone() {
        let moment = instant("2026-12-06T23:30:00Z")
        XCTAssertEqual(TodayWorkoutsLogic.dateKey(moment, timeZone: utc), "2026-12-06")
        XCTAssertEqual(TodayWorkoutsLogic.dateKey(moment, timeZone: tokyo), "2026-12-07")
        XCTAssertEqual(TodayWorkoutsLogic.dateKey(moment, timeZone: losAngeles), "2026-12-06")
    }

    func testWorkoutsShowWhileTheirDayIsTheDevicesToday() {
        let now = instant("2026-12-06T12:00:00Z")
        let shown = TodayWorkoutsLogic.currentWorkouts(today("2026-12-06", ids: ["a", "b"]), now: now, timeZone: utc)
        XCTAssertEqual(shown?.map(\.id), ["a", "b"])
    }

    func testWorkoutsDisappearAtLocalMidnight() {
        let payload = today("2026-12-06")
        let beforeMidnight = instant("2026-12-06T23:59:59Z")
        let afterMidnight = instant("2026-12-07T00:00:00Z")
        XCTAssertNotNil(TodayWorkoutsLogic.currentWorkouts(payload, now: beforeMidnight, timeZone: utc))
        XCTAssertNil(TodayWorkoutsLogic.currentWorkouts(payload, now: afterMidnight, timeZone: utc))
    }

    func testMidnightFollowsTheDeviceZoneNotUTC() {
        let payload = today("2026-12-06")
        // 16:00Z is already 01:00 on Dec 7 in Tokyo but still Dec 6 in Los Angeles.
        let moment = instant("2026-12-06T16:00:00Z")
        XCTAssertNil(TodayWorkoutsLogic.currentWorkouts(payload, now: moment, timeZone: tokyo))
        XCTAssertNotNil(TodayWorkoutsLogic.currentWorkouts(payload, now: moment, timeZone: losAngeles))
    }

    func testAnEmptyButCurrentDayIsDistinctFromNoData() {
        let now = instant("2026-12-06T12:00:00Z")
        XCTAssertEqual(TodayWorkoutsLogic.currentWorkouts(today("2026-12-06", ids: []), now: now, timeZone: utc)?.count, 0)
        XCTAssertNil(TodayWorkoutsLogic.currentWorkouts(nil, now: now, timeZone: utc))
    }

    func testAFutureDatedPayloadIsNotShownEither() {
        let now = instant("2026-12-06T12:00:00Z")
        XCTAssertNil(TodayWorkoutsLogic.currentWorkouts(today("2026-12-07"), now: now, timeZone: utc))
    }

    // MARK: earlier days

    func testYesterdayKeyCrossesMonthAndYearBoundaries() {
        XCTAssertEqual(TodayWorkoutsLogic.yesterdayKey(now: instant("2026-12-06T12:00:00Z"), timeZone: utc), "2026-12-05")
        XCTAssertEqual(TodayWorkoutsLogic.yesterdayKey(now: instant("2026-03-01T12:00:00Z"), timeZone: utc), "2026-02-28")
        XCTAssertEqual(TodayWorkoutsLogic.yesterdayKey(now: instant("2027-01-01T00:30:00Z"), timeZone: utc), "2026-12-31")
    }

    func testYesterdayKeyIsRelativeToTheDeviceDay() {
        let moment = instant("2026-12-06T16:00:00Z")
        XCTAssertEqual(TodayWorkoutsLogic.yesterdayKey(now: moment, timeZone: tokyo), "2026-12-06")
        XCTAssertEqual(TodayWorkoutsLogic.yesterdayKey(now: moment, timeZone: losAngeles), "2026-12-05")
    }
}
