import XCTest
@testable import Coach

final class DayDetailTests: XCTestCase {
    private let us = Locale(identifier: "en_US")

    func testHoursMinutesMatchesWebFormatHm() {
        XCTAssertEqual(DayDetailFormat.hm(ms: 7 * 3_600_000 + 5 * 60_000), "7h 05m")
        XCTAssertEqual(DayDetailFormat.hm(ms: 42 * 60_000), "42m")
        XCTAssertEqual(DayDetailFormat.hm(ms: 0), "0m")
        XCTAssertEqual(DayDetailFormat.hm(ms: -5_000), "0m")
        XCTAssertEqual(DayDetailFormat.hm(ms: nil), "—")
    }

    func testFixedUsesDashForMissing() {
        XCTAssertEqual(DayDetailFormat.fixed(nil, unit: " ms"), "—")
        XCTAssertEqual(DayDetailFormat.fixed(61.6), "62")
        XCTAssertEqual(DayDetailFormat.fixed(14.25, digits: 1, unit: "%"), "14.3%")
        XCTAssertEqual(DayDetailFormat.fixed(-0.5), "-1")
        // Web toFixed parity: decided on the stored double, not a scaled copy.
        XCTAssertEqual(DayDetailFormat.fixed(13.95, digits: 1), "13.9")
        XCTAssertEqual(DayDetailFormat.fixed(96.5), "97")
        XCTAssertEqual(DayDetailFormat.fixed(1.005, digits: 2), "1.00")
        XCTAssertEqual(DayDetailFormat.fixed(10.35, digits: 1), "10.3")
        XCTAssertEqual(DayDetailFormat.fixed(-0.04, digits: 1), "-0.0")
        XCTAssertEqual(DayDetailFormat.fixed(99.96, digits: 1), "100.0")
        XCTAssertEqual(DayDetailFormat.fixed(9.5), "10")
        XCTAssertEqual(DayDetailFormat.fixed(.nan), "—")
    }

    func testCalendarDatesNeverShiftWithDeviceTimezone() {
        // UTC formatting: the key's own calendar day, whatever the device tz.
        XCTAssertEqual(DayDetailFormat.long("2026-11-28", locale: us), "Saturday, Nov 28, 2026")
        XCTAssertEqual(DayDetailFormat.short("2026-11-28", locale: us), "Sat, Nov 28, 2026")
        XCTAssertEqual(DayDetailFormat.title("2026-01-01", locale: us), "Thu, Jan 1")
        XCTAssertEqual(DayDetailFormat.long("garbage", locale: us), "garbage")
    }

    func testSleepWindowAndWorkoutLine() {
        let sleep = DayDetailPayload.Sleep(
            asleepMs: nil, inBedMs: 8 * 3_600_000 + 3 * 60_000, needMs: nil, performance: nil,
            efficiency: nil, consistency: nil, disturbances: nil, bedtime: "11:02 PM", wake: "6:41 AM", stages: []
        )
        XCTAssertEqual(DayDetailFormat.sleepWindow(sleep), "11:02 PM → 6:41 AM · 8h 03m in bed")
        let bare = DayDetailPayload.Sleep(
            asleepMs: 1, inBedMs: nil, needMs: nil, performance: nil, efficiency: nil,
            consistency: nil, disturbances: nil, bedtime: "11:02 PM", wake: nil, stages: []
        )
        XCTAssertNil(DayDetailFormat.sleepWindow(bare))

        let run = DayDetailPayload.Workout(
            id: "w", sport: "Running", startTime: "6:00 AM", durationSec: 1920, strain: 9.14,
            avgHr: 142.4, maxHr: 170, kcal: 410, distanceKm: 5.019
        )
        XCTAssertEqual(DayDetailFormat.workoutLine(run), "32m · strain 9.1 · 142 bpm avg · 410 kcal · 5.02 km")
        let sparse = DayDetailPayload.Workout(
            id: "x", sport: "Yoga", startTime: nil, durationSec: nil, strain: nil,
            avgHr: nil, maxHr: nil, kcal: nil, distanceKm: nil
        )
        XCTAssertEqual(DayDetailFormat.workoutLine(sparse), "— · strain —")
    }

    func testStepsCalendarDaysAndStopsAtToday() {
        XCTAssertEqual(DayDetailFormat.addDays("2026-03-01", -1), "2026-02-28")
        XCTAssertEqual(DayDetailFormat.addDays("2024-02-28", 1), "2024-02-29")
        XCTAssertEqual(DayDetailFormat.addDays("2026-12-31", 1), "2027-01-01")
        // DST weekend in the US: still exactly one calendar day.
        XCTAssertEqual(DayDetailFormat.addDays("2026-03-08", 1), "2026-03-09")
        XCTAssertNil(DayDetailFormat.addDays("2026-02-30", 1))
        XCTAssertNil(DayDetailFormat.addDays("nope", 1))
        XCTAssertEqual(DayDetailFormat.nextDay(after: "2026-11-27", today: "2026-11-28"), "2026-11-28")
        XCTAssertNil(DayDetailFormat.nextDay(after: "2026-11-28", today: "2026-11-28"))
    }

    func testNapsPlural() {
        XCTAssertEqual(DayDetailFormat.naps(.init(count: 1, totalMs: 0)), "1 nap")
        XCTAssertEqual(DayDetailFormat.naps(.init(count: 2, totalMs: 0)), "2 naps")
    }

    func testOnlyA404MeansFeatureOff() {
        XCTAssertTrue(DayDetailService.isFeatureOff(APIError.serverError(404)))
        XCTAssertFalse(DayDetailService.isFeatureOff(APIError.serverError(400)))
        XCTAssertFalse(DayDetailService.isFeatureOff(APIError.serverError(500)))
        XCTAssertFalse(DayDetailService.isFeatureOff(APIError.unauthorized))
        XCTAssertFalse(DayDetailService.isFeatureOff(URLError(.notConnectedToInternet)))
    }

    func testDecodesServerPayload() throws {
        let json = """
        {"date":"2026-11-27","today":"2026-11-28","isToday":false,"prevDate":"2026-11-26","nextDate":"2026-11-28",
         "prevWithData":"2026-11-26","nextWithData":null,"hasAnyData":true,
         "recovery":{"score":72,"band":"green","hrv":61,"rhr":52,"spo2":null,"skinTemp":33.4,"respiratoryRate":14.2},
         "sleep":{"asleepMs":23400000,"inBedMs":28800000,"needMs":null,"performance":88,"efficiency":91,
                  "consistency":null,"disturbances":3,"bedtime":"11:02 PM","wake":"6:41 AM",
                  "stages":[{"key":"deep","label":"Deep","ms":5400000,"pct":18.75}]},
         "naps":{"count":0,"totalMs":0},
         "strain":{"strain":12.3,"kcal":2390,"avgHr":70,"maxHr":160},
         "workouts":[{"id":"w-1","sport":"Running","startTime":"6:00 AM","durationSec":1800,"strain":9.1,
                      "avgHr":null,"maxHr":null,"kcal":359,"distanceKm":5}],
         "journal":[{"title":null,"content":"Slept well","mood":"good","tags":["caffeine"]}],
         "recap":"Green recovery at 72%.","pickerDates":["2026-11-27","2026-11-26"]}
        """
        let day = try JSONDecoder().decode(DayDetailPayload.self, from: Data(json.utf8))
        XCTAssertEqual(day.recovery?.band, .green)
        XCTAssertEqual(day.recovery?.band?.label, "Green")
        XCTAssertEqual(day.sleep?.stages.first?.key, .deep)
        XCTAssertNil(day.nextWithData)
        XCTAssertEqual(day.workouts.first?.distanceKm, 5)
        XCTAssertEqual(day.journal.first?.tags, ["caffeine"])
        XCTAssertEqual(day.pickerDates.count, 2)
    }
}
