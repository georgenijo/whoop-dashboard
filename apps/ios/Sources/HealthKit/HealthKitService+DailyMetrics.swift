import Foundation
import HealthKit

// Apple Watch as a main device: fetch the raw sleep/HRV/resting-HR/etc.
// samples, aggregate them on the phone (HealthDailyAggregator) and post one
// record per local calendar day. Runs on the same triggers as the workout and
// steps sync (launch, sign-in, foreground, the workout observer), after them.
//
// Denied or missing read permission shows up in HealthKit as "no samples", so
// it simply yields no days and nothing is posted. A locked phone is not a
// failure either. The first successful run backfills ~90 days; later runs
// cover everything since the last successful upload (see HealthSyncWindow),
// which the server upserts idempotently.

/// How many days back a HealthKit upload reads.
///
/// With no recorded upload (a new install, or one from before this was
/// tracked) it backfills `maxDays`. After that it covers every day since the
/// last successful upload plus `overlapDays` re-sent before it, so a week
/// without opening the app is caught up instead of left blank. A fixed
/// "last N days" window silently skipped any day older than N.
/// Always between `overlapDays` and `maxDays`.
enum HealthSyncWindow {
    static func days(
        lastUpload: Date?,
        now: Date,
        overlapDays: Int,
        maxDays: Int,
        calendar: Calendar
    ) -> Int {
        guard let lastUpload else { return maxDays }
        let gap = calendar.dateComponents(
            [.day],
            from: calendar.startOfDay(for: lastUpload),
            to: calendar.startOfDay(for: now)
        ).day ?? maxDays
        return min(maxDays, max(overlapDays, gap + overlapDays))
    }
}

extension HealthKitService {
    static let dailyBackfillDays = 90
    static let dailyRollingDays = 4
    private static let dailyBatchSize = 30
    private static let dailyLastUploadKey = "com.georgenijo.coach.healthkit.dailyMetricsLastUpload"

    func syncDailyMetrics() async {
        guard HKHealthStore.isHealthDataAvailable() else { return }
        let defaults = UserDefaults.standard
        let lastUpload = defaults.object(forKey: Self.dailyLastUploadKey) as? Date

        let calendar = Calendar.current
        let now = Date()
        let days = HealthSyncWindow.days(
            lastUpload: lastUpload,
            now: now,
            overlapDays: Self.dailyRollingDays,
            maxDays: Self.dailyBackfillDays,
            calendar: calendar
        )
        let today = calendar.startOfDay(for: now)
        guard
            let firstDay = calendar.date(byAdding: .day, value: -(days - 1), to: today),
            // A night that ends on the first day starts the evening before.
            let queryStart = calendar.date(byAdding: .day, value: -1, to: firstDay),
            let queryEnd = calendar.date(byAdding: .day, value: 1, to: today)
        else { return }

        let inputs: HealthDailyInputs
        do {
            inputs = try await fetchDailyInputs(
                queryStart: queryStart,
                queryEnd: queryEnd,
                firstDay: firstDay,
                lastDay: today,
                calendar: calendar
            )
        } catch {
            if Self.isLockedDeviceError(error) { return }
            ClientLogger.shared.warn(
                "healthkit_daily_fetch_failed",
                details: ["error": String(describing: error)]
            )
            return
        }

        let records = HealthDailyAggregator.buildDays(
            inputs,
            from: firstDay,
            through: today,
            calendar: calendar
        )
        guard !records.isEmpty else {
            // Nothing readable (permission denied, no watch, no data yet).
            // No upload is recorded, so a later grant still backfills.
            return
        }

        var index = 0
        while index < records.count {
            let end = min(index + Self.dailyBatchSize, records.count)
            do {
                let _: HealthKitIngestResponse = try await api.post(
                    "/api/ingest/healthkit",
                    body: HealthKitIngestRequest(
                        workouts: [],
                        daily: [],
                        dailyMetrics: Array(records[index..<end])
                    )
                )
            } catch {
                ClientLogger.shared.warn(
                    "healthkit_daily_upload_failed",
                    details: [
                        "error": String(describing: error),
                        "uploaded": index,
                        "remaining": records.count - index,
                    ]
                )
                return
            }
            index = end
        }
        defaults.set(now, forKey: Self.dailyLastUploadKey)
        ClientLogger.shared.lifecycle(
            "healthkit_daily_sync",
            details: ["uploaded": records.count, "days": days, "backfill": lastUpload == nil]
        )
    }

    // MARK: - Queries

    private func fetchDailyInputs(
        queryStart: Date,
        queryEnd: Date,
        firstDay: Date,
        lastDay: Date,
        calendar: Calendar
    ) async throws -> HealthDailyInputs {
        var inputs = HealthDailyInputs()

        inputs.sleep = try await fetchSleepSamples(start: queryStart, end: queryEnd)
        inputs.hrv = try await fetchQuantity(
            .heartRateVariabilitySDNN,
            unit: .secondUnit(with: .milli),
            start: queryStart,
            end: queryEnd
        )
        let perMinute = HKUnit.count().unitDivided(by: .minute())
        inputs.restingHeartRate = try await fetchQuantity(
            .restingHeartRate, unit: perMinute, start: queryStart, end: queryEnd
        )
        inputs.respiratoryRate = try await fetchQuantity(
            .respiratoryRate, unit: perMinute, start: queryStart, end: queryEnd
        )
        inputs.oxygenSaturation = try await fetchQuantity(
            .oxygenSaturation, unit: .percent(), start: queryStart, end: queryEnd
        )

        // HealthKit's own per-day statistics de-duplicate the iPhone and the
        // Watch for cumulative values, so energy is not double counted.
        inputs.activeEnergyKcalByDay = try await fetchDailyStatistics(
            .activeEnergyBurned,
            options: .cumulativeSum,
            from: firstDay,
            through: lastDay,
            calendar: calendar
        ) { $0.sumQuantity()?.doubleValue(for: .kilocalorie()) }
        let bpm = HKUnit.count().unitDivided(by: .minute())
        inputs.averageHeartRateByDay = try await fetchDailyStatistics(
            .heartRate,
            options: .discreteAverage,
            from: firstDay,
            through: lastDay,
            calendar: calendar
        ) { $0.averageQuantity()?.doubleValue(for: bpm) }
        inputs.maxHeartRateByDay = try await fetchDailyStatistics(
            .heartRate,
            options: .discreteMax,
            from: firstDay,
            through: lastDay,
            calendar: calendar
        ) { $0.maximumQuantity()?.doubleValue(for: bpm) }
        return inputs
    }

    private func fetchSleepSamples(start: Date, end: Date) async throws -> [SleepSampleInput] {
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: [])
        let samples: [HKSample] = try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: HKCategoryType(.sleepAnalysis),
                predicate: predicate,
                limit: HKObjectQueryNoLimit,
                sortDescriptors: nil
            ) { _, samples, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: samples ?? [])
                }
            }
            store.execute(query)
        }
        return samples.compactMap { sample in
            guard
                let category = sample as? HKCategorySample,
                let stage = Self.sleepStage(rawValue: category.value)
            else { return nil }
            return SleepSampleInput(
                start: sample.startDate,
                end: sample.endDate,
                stage: stage,
                sourceId: sample.sourceRevision.source.bundleIdentifier,
                isAppleWatch: Self.isAppleWatch(sample.sourceRevision)
            )
        }
    }

    private func fetchQuantity(
        _ identifier: HKQuantityTypeIdentifier,
        unit: HKUnit,
        start: Date,
        end: Date
    ) async throws -> [QuantitySampleInput] {
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: [])
        let samples: [HKSample] = try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: HKQuantityType(identifier),
                predicate: predicate,
                limit: HKObjectQueryNoLimit,
                sortDescriptors: nil
            ) { _, samples, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: samples ?? [])
                }
            }
            store.execute(query)
        }
        return samples.compactMap { sample in
            guard let quantity = sample as? HKQuantitySample else { return nil }
            return QuantitySampleInput(
                start: sample.startDate,
                end: sample.endDate,
                value: quantity.quantity.doubleValue(for: unit),
                isAppleWatch: Self.isAppleWatch(sample.sourceRevision)
            )
        }
    }

    private func fetchDailyStatistics(
        _ identifier: HKQuantityTypeIdentifier,
        options: HKStatisticsOptions,
        from firstDay: Date,
        through lastDay: Date,
        calendar: Calendar,
        value: @escaping (HKStatistics) -> Double?
    ) async throws -> [String: Double] {
        guard let endExclusive = calendar.date(byAdding: .day, value: 1, to: lastDay) else {
            return [:]
        }
        return try await withCheckedThrowingContinuation { continuation in
            var interval = DateComponents()
            interval.day = 1
            let query = HKStatisticsCollectionQuery(
                quantityType: HKQuantityType(identifier),
                quantitySamplePredicate: nil,
                options: options,
                anchorDate: lastDay,
                intervalComponents: interval
            )
            query.initialResultsHandler = { _, collection, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                var result: [String: Double] = [:]
                collection?.enumerateStatistics(from: firstDay, to: endExclusive) { stats, _ in
                    if let v = value(stats) {
                        result[HealthDailyAggregator.dateKey(stats.startDate, calendar: calendar)] = v
                    }
                }
                continuation.resume(returning: result)
            }
            store.execute(query)
        }
    }

    // MARK: - Mapping

    static func sleepStage(rawValue: Int) -> SleepStageKind? {
        guard let value = HKCategoryValueSleepAnalysis(rawValue: rawValue) else { return nil }
        switch value {
        case .inBed: return .inBed
        case .awake: return .awake
        case .asleepCore: return .light
        case .asleepDeep: return .deep
        case .asleepREM: return .rem
        case .asleepUnspecified: return .unspecified
        @unknown default: return nil
        }
    }

    /// Apple Watch product types look like "Watch6,1".
    static func isAppleWatch(_ revision: HKSourceRevision) -> Bool {
        revision.productType?.hasPrefix("Watch") == true
    }
}
