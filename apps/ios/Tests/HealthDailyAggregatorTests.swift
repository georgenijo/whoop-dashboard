import HealthKit
import XCTest
@testable import Coach

final class HealthDailyAggregatorTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    /// "2026-03-01 23:00" in the test calendar's (New York) local time.
    private func at(_ text: String) -> Date {
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f.date(from: text)!
    }

    private func sleep(
        _ start: String,
        _ end: String,
        _ stage: SleepStageKind,
        watch: Bool = true,
        source: String = "com.apple.health.watch"
    ) -> SleepSampleInput {
        SleepSampleInput(start: at(start), end: at(end), stage: stage, sourceId: source, isAppleWatch: watch)
    }

    private func reading(_ start: String, _ value: Double, watch: Bool = true) -> QuantitySampleInput {
        QuantitySampleInput(start: at(start), end: at(start), value: value, isAppleWatch: watch)
    }

    private let hour = 3_600_000

    // MARK: - Sleep

    func testStagesMapToLightDeepRemAwakeAndFileOnTheWakeDate() {
        let samples = [
            sleep("2026-03-01 22:50", "2026-03-02 07:00", .inBed, watch: false, source: "com.apple.phone"),
            sleep("2026-03-01 23:00", "2026-03-02 02:00", .light),
            sleep("2026-03-02 02:00", "2026-03-02 03:00", .deep),
            sleep("2026-03-02 03:00", "2026-03-02 04:00", .rem),
            sleep("2026-03-02 04:00", "2026-03-02 06:30", .light),
            sleep("2026-03-02 06:30", "2026-03-02 06:40", .awake),
        ]
        let nights = HealthDailyAggregator.nights(from: samples, calendar: calendar)
        XCTAssertEqual(Array(nights.keys), ["2026-03-02"])
        let night = try! XCTUnwrap(nights["2026-03-02"])
        XCTAssertEqual(night.lightMs, 5 * hour + hour / 2)
        XCTAssertEqual(night.deepMs, hour)
        XCTAssertEqual(night.remMs, hour)
        // In bed is the union of every sleep sample: 22:50 to 07:00.
        XCTAssertEqual(night.inBedMs, 8 * hour + hour / 6)
        // Awake is whatever of that is not asleep (10 min explicit + the in-bed-only edges).
        XCTAssertEqual(night.inBedMs, night.asleepMs + night.awakeMs)
        XCTAssertEqual(night.awakeMs, 40 * 60_000)
    }

    func testOverlappingSourcesAreNotDoubleCountedAndTheWatchWins() {
        let samples = [
            // The phone says "asleep" for the whole night, no stages.
            sleep("2026-03-01 22:00", "2026-03-02 06:00", .unspecified, watch: false, source: "com.phone.app"),
            // The Watch has the stages for the middle of it, with a wake-up.
            sleep("2026-03-01 23:00", "2026-03-02 01:00", .deep),
            sleep("2026-03-02 01:00", "2026-03-02 01:30", .awake),
            sleep("2026-03-02 01:30", "2026-03-02 03:00", .rem),
        ]
        let night = try! XCTUnwrap(HealthDailyAggregator.nights(from: samples, calendar: calendar)["2026-03-02"])
        XCTAssertEqual(night.deepMs, 2 * hour)
        XCTAssertEqual(night.remMs, hour + hour / 2)
        // The phone only keeps the time the Watch did not claim: 22-23 and 03-06.
        XCTAssertEqual(night.lightMs, 4 * hour)
        // Asleep never exceeds the eight hours between 22:00 and 06:00 minus the 30 awake minutes.
        XCTAssertEqual(night.asleepMs, 7 * hour + hour / 2)
        XCTAssertEqual(night.inBedMs, 8 * hour)
        XCTAssertEqual(night.awakeMs, hour / 2)
    }

    func testDuplicateSamplesFromTheSameSourceCountOnce() {
        let one = sleep("2026-03-01 23:00", "2026-03-02 05:00", .light)
        let night = try! XCTUnwrap(
            HealthDailyAggregator.nights(from: [one, one], calendar: calendar)["2026-03-02"]
        )
        XCTAssertEqual(night.lightMs, 6 * hour)
        XCTAssertEqual(night.inBedMs, 6 * hour)
    }

    func testAWatchDuplicateOfAnotherSourceKeepsTheWatchStage() {
        let samples = [
            sleep("2026-03-01 23:00", "2026-03-02 05:00", .light, watch: false, source: "com.other"),
            sleep("2026-03-01 23:00", "2026-03-02 05:00", .deep),
        ]
        let night = try! XCTUnwrap(HealthDailyAggregator.nights(from: samples, calendar: calendar)["2026-03-02"])
        XCTAssertEqual(night.deepMs, 6 * hour)
        XCTAssertEqual(night.lightMs, 0)
    }

    func testNightIsFiledByLocalWakeDateNotUTC() {
        // 23:30 EST on Mar 1 is already Mar 2 in UTC; 07:30 EST is Mar 2 in both.
        // A late sleep that ends at 22:30 EST on Mar 1 would be Mar 2 in UTC only.
        let samples = [sleep("2026-03-01 15:00", "2026-03-01 22:30", .light)]
        let nights = HealthDailyAggregator.nights(from: samples, calendar: calendar)
        XCTAssertEqual(Array(nights.keys), ["2026-03-01"])
    }

    func testLongestSleepWinsTheDayAndShortNapsAreDropped() {
        let samples = [
            sleep("2026-03-01 23:00", "2026-03-02 06:00", .light),
            // A 90 minute nap the same day.
            sleep("2026-03-02 14:00", "2026-03-02 15:30", .light),
            // A 10 minute doze the day before: below the minimum, no row at all.
            sleep("2026-03-01 13:00", "2026-03-01 13:10", .light),
        ]
        let nights = HealthDailyAggregator.nights(from: samples, calendar: calendar)
        XCTAssertEqual(Array(nights.keys), ["2026-03-02"])
        XCTAssertEqual(nights["2026-03-02"]?.lightMs, 7 * hour)
    }

    func testAShortGapStaysOneNightAndALongGapSplitsIt() {
        let oneNight = [
            sleep("2026-03-01 23:00", "2026-03-02 02:00", .light),
            // 90 minutes awake, then back to sleep: still one night.
            sleep("2026-03-02 03:30", "2026-03-02 07:00", .light),
        ]
        let night = try! XCTUnwrap(
            HealthDailyAggregator.nights(from: oneNight, calendar: calendar)["2026-03-02"]
        )
        XCTAssertEqual(night.lightMs, 6 * hour + hour / 2)
        // The gap itself is not time in bed.
        XCTAssertEqual(night.inBedMs, 6 * hour + hour / 2)

        let twoSleeps = [
            sleep("2026-03-01 23:00", "2026-03-02 02:00", .light),
            sleep("2026-03-02 05:00", "2026-03-02 09:00", .light),
        ]
        // Three hours apart: two sleeps on the same wake date; the longer one wins.
        let split = try! XCTUnwrap(
            HealthDailyAggregator.nights(from: twoSleeps, calendar: calendar)["2026-03-02"]
        )
        XCTAssertEqual(split.lightMs, 4 * hour)
    }

    func testNoSamplesOrOnlyInBedMeansNoNight() {
        XCTAssertTrue(HealthDailyAggregator.nights(from: [], calendar: calendar).isEmpty)
        let inBedOnly = [sleep("2026-03-01 23:00", "2026-03-02 07:00", .inBed, watch: false)]
        XCTAssertTrue(HealthDailyAggregator.nights(from: inBedOnly, calendar: calendar).isEmpty)
    }

    func testZeroAndNegativeLengthSamplesAreIgnored() {
        let samples = [
            sleep("2026-03-01 23:00", "2026-03-01 23:00", .deep),
            sleep("2026-03-02 05:00", "2026-03-02 04:00", .deep),
            sleep("2026-03-01 23:00", "2026-03-02 05:00", .light),
        ]
        let night = try! XCTUnwrap(HealthDailyAggregator.nights(from: samples, calendar: calendar)["2026-03-02"])
        XCTAssertEqual(night.deepMs, 0)
        XCTAssertEqual(night.lightMs, 6 * hour)
    }

    // MARK: - Days

    func testBuildDaysCombinesTheNightWithItsRecoveryReadings() {
        var inputs = HealthDailyInputs()
        inputs.sleep = [sleep("2026-03-01 23:00", "2026-03-02 07:00", .light)]
        inputs.hrv = [
            reading("2026-03-02 03:00", 40),
            reading("2026-03-02 05:00", 50),
            // Daytime reading on the wake date: outside the night, ignored.
            reading("2026-03-02 15:00", 90),
        ]
        inputs.restingHeartRate = [reading("2026-03-02 12:00", 52.4)]
        inputs.respiratoryRate = [reading("2026-03-02 02:00", 14.0), reading("2026-03-02 04:00", 15.0)]
        inputs.oxygenSaturation = [reading("2026-03-02 03:00", 0.96), reading("2026-03-02 04:00", 0.97)]
        inputs.activeEnergyKcalByDay = ["2026-03-02": 612.4]
        inputs.averageHeartRateByDay = ["2026-03-02": 71.2]
        inputs.maxHeartRateByDay = ["2026-03-02": 167.6]

        let days = HealthDailyAggregator.buildDays(
            inputs, from: at("2026-03-01 00:00"), through: at("2026-03-03 00:00"), calendar: calendar
        )
        XCTAssertEqual(days.map { $0.date }, ["2026-03-02"])
        let day = days[0]
        XCTAssertEqual(day.hrvSdnnMs, 45.0)
        XCTAssertEqual(day.restingHr, 52)
        XCTAssertEqual(day.respiratoryRate, 14.5)
        XCTAssertEqual(day.spo2Pct, 96.5)
        XCTAssertEqual(day.activeEnergyKcal, 612)
        XCTAssertEqual(day.avgHr, 71)
        XCTAssertEqual(day.maxHr, 168)
        XCTAssertEqual(day.sleep?.lightMs, 8 * hour)
        XCTAssertEqual(day.sleep?.startLocal, "2026-03-01T23:00:00")
        XCTAssertEqual(day.sleep?.endLocal, "2026-03-02T07:00:00")
        XCTAssertEqual(day.sleep?.start, "2026-03-02T04:00:00.000Z")
    }

    func testHrvFallsBackToTheCalendarDayWithoutNightReadingsAndPrefersTheWatch() {
        var inputs = HealthDailyInputs()
        inputs.hrv = [
            reading("2026-03-04 10:00", 30, watch: true),
            reading("2026-03-04 11:00", 50, watch: true),
            reading("2026-03-04 12:00", 200, watch: false),
        ]
        let days = HealthDailyAggregator.buildDays(
            inputs, from: at("2026-03-04 00:00"), through: at("2026-03-04 00:00"), calendar: calendar
        )
        XCTAssertEqual(days.first?.hrvSdnnMs, 40.0)
        XCTAssertNil(days.first?.sleep)
    }

    func testRestingHeartRateIsTheDaysLatestReading() {
        var inputs = HealthDailyInputs()
        inputs.restingHeartRate = [reading("2026-03-04 08:00", 50), reading("2026-03-04 20:00", 54)]
        let days = HealthDailyAggregator.buildDays(
            inputs, from: at("2026-03-04 00:00"), through: at("2026-03-04 00:00"), calendar: calendar
        )
        XCTAssertEqual(days.first?.restingHr, 54)
    }

    func testDaysWithNoDataAreOmittedAndZeroEnergyIsNotSent() {
        var inputs = HealthDailyInputs()
        inputs.activeEnergyKcalByDay = ["2026-03-03": 0, "2026-03-04": 300]
        let days = HealthDailyAggregator.buildDays(
            inputs, from: at("2026-03-02 00:00"), through: at("2026-03-05 00:00"), calendar: calendar
        )
        XCTAssertEqual(days.map { $0.date }, ["2026-03-04"])
        XCTAssertTrue(
            HealthDailyAggregator.buildDays(
                HealthDailyInputs(), from: at("2026-03-02 00:00"), through: at("2026-03-05 00:00"), calendar: calendar
            ).isEmpty
        )
    }

    func testOnlyTheRequestedWindowIsEmitted() {
        var inputs = HealthDailyInputs()
        inputs.sleep = [
            sleep("2026-02-27 23:00", "2026-02-28 07:00", .light),
            sleep("2026-03-01 23:00", "2026-03-02 07:00", .light),
        ]
        let days = HealthDailyAggregator.buildDays(
            inputs, from: at("2026-03-01 00:00"), through: at("2026-03-03 00:00"), calendar: calendar
        )
        XCTAssertEqual(days.map { $0.date }, ["2026-03-02"])
    }

    // MARK: - Wire format

    func testRequestEncodesSnakeCaseAndOmitsAbsentFields() throws {
        let day = HealthKitIngestDailyMetrics(
            date: "2026-03-02", sleep: nil, hrvSdnnMs: 45.5, restingHr: 52, respiratoryRate: nil,
            spo2Pct: nil, activeEnergyKcal: nil, avgHr: nil, maxHr: nil
        )
        let with = try JSONSerialization.jsonObject(
            with: JSONEncoder().encode(HealthKitIngestRequest(workouts: [], daily: [], dailyMetrics: [day]))
        ) as! [String: Any]
        let rows = try XCTUnwrap(with["daily_metrics"] as? [[String: Any]])
        XCTAssertEqual(rows[0]["date"] as? String, "2026-03-02")
        XCTAssertEqual(rows[0]["hrv_sdnn_ms"] as? Double, 45.5)
        XCTAssertEqual(rows[0]["resting_hr"] as? Int, 52)
        XCTAssertNil(rows[0]["spo2_pct"])
        XCTAssertNil(rows[0]["sleep"])

        // The workout/steps-only request is unchanged: no daily_metrics key.
        let without = try JSONSerialization.jsonObject(
            with: JSONEncoder().encode(HealthKitIngestRequest(workouts: [], daily: []))
        ) as! [String: Any]
        XCTAssertNil(without["daily_metrics"])
        XCTAssertNotNil(without["workouts"])
        XCTAssertNotNil(without["daily"])
    }

    func testResponseDecodesWithAndWithoutDailyMetrics() throws {
        let old = #"{"matched":0,"inserted":1,"enriched":0,"skipped":0,"steps":{"upserted":2,"skipped":0}}"#
        let decodedOld = try JSONDecoder().decode(HealthKitIngestResponse.self, from: Data(old.utf8))
        XCTAssertEqual(decodedOld.inserted, 1)
        XCTAssertNil(decodedOld.dailyMetrics)
        let new = #"{"matched":0,"inserted":0,"enriched":0,"skipped":0,"steps":{"upserted":0,"skipped":0},"daily_metrics":{"upserted":3,"skipped":1}}"#
        let decodedNew = try JSONDecoder().decode(HealthKitIngestResponse.self, from: Data(new.utf8))
        XCTAssertEqual(decodedNew.dailyMetrics?.upserted, 3)
    }

    // MARK: - HealthKit mapping

    func testHealthKitSleepValuesMapToStages() {
        XCTAssertEqual(HealthKitService.sleepStage(rawValue: HKCategoryValueSleepAnalysis.inBed.rawValue), .inBed)
        XCTAssertEqual(HealthKitService.sleepStage(rawValue: HKCategoryValueSleepAnalysis.awake.rawValue), .awake)
        XCTAssertEqual(HealthKitService.sleepStage(rawValue: HKCategoryValueSleepAnalysis.asleepCore.rawValue), .light)
        XCTAssertEqual(HealthKitService.sleepStage(rawValue: HKCategoryValueSleepAnalysis.asleepDeep.rawValue), .deep)
        XCTAssertEqual(HealthKitService.sleepStage(rawValue: HKCategoryValueSleepAnalysis.asleepREM.rawValue), .rem)
        XCTAssertEqual(
            HealthKitService.sleepStage(rawValue: HKCategoryValueSleepAnalysis.asleepUnspecified.rawValue),
            .unspecified
        )
        XCTAssertNil(HealthKitService.sleepStage(rawValue: 99))
    }
}

/// HealthSyncWindow: how far back each HealthKit upload reads.
final class HealthSyncWindowTests: XCTestCase {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    private func at(_ day: Int, _ hour: Int, month: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
    }

    private func days(_ lastUpload: Date?, _ now: Date, overlap: Int = 4) -> Int {
        HealthSyncWindow.days(
            lastUpload: lastUpload, now: now, overlapDays: overlap, maxDays: 90, calendar: calendar
        )
    }

    /// First day the window reads, for a window of `days` ending today.
    private func firstDay(_ days: Int, _ now: Date) -> Date {
        calendar.date(byAdding: .day, value: -(days - 1), to: calendar.startOfDay(for: now))!
    }

    func testNoRecordedUploadBackfillsTheMaximum() {
        XCTAssertEqual(days(nil, at(10, 9)), 90)
    }

    func testSameDayUploadsResendTheOverlap() {
        // Opened at 1 pm, again at 6 pm: the usual short re-send.
        XCTAssertEqual(days(at(10, 13), at(10, 18)), 4)
    }

    func testDailyUseCoversYesterdayAndTheOverlapBeforeIt() {
        let n = days(at(9, 22), at(10, 8))
        XCTAssertEqual(n, 5)
        XCTAssertEqual(firstDay(n, at(10, 8)), calendar.date(byAdding: .day, value: -3, to: at(9, 0))!)
    }

    func testAWeekAwayCatchesUpEveryMissedDay() {
        // Opened Monday Dec 7, then not again until Monday Dec 14. The old
        // fixed 4-day window read Dec 11-14 and never sent Dec 8-10.
        let lastUpload = at(7, 20)
        let now = at(14, 9)
        let n = days(lastUpload, now)
        XCTAssertEqual(n, 11)
        XCTAssertLessThanOrEqual(firstDay(n, now), calendar.startOfDay(for: lastUpload))
    }

    func testLongGapsAreCappedAtTheMaximum() {
        XCTAssertEqual(days(at(1, 9, month: 3), at(10, 9)), 90)
    }

    func testAClockThatWentBackwardsStillResendsTheOverlap() {
        XCTAssertEqual(days(at(12, 9), at(10, 9)), 4)
    }

    func testStepsUseTheirOwnOverlap() {
        XCTAssertEqual(days(at(10, 7), at(10, 18), overlap: 14), 14)
        XCTAssertEqual(days(at(1, 7), at(10, 18), overlap: 14), 23)
    }
}
