import Foundation
import HealthKit

actor HealthKitService {
    static let shared = HealthKitService()

    let store = HKHealthStore()
    let api: APIClient
    private var isSyncing = false
    private var observerRegistered = false

    private static let batchSize = 25
    private static let targetMaxPoints = 600
    private static let baseIntervalSec = 5
    /// Steps re-send the last 14 days on every run (late Watch syncs revise
    /// them) and catch up after a gap, up to 90 days (HealthSyncWindow).
    private static let stepsRollingDays = 14
    private static let stepsMaxDays = 90
    private static let stepsBatchSize = 30
    private static let stepsLastUploadKey = "com.georgenijo.coach.healthkit.stepsLastUpload"

    private static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    init(api: APIClient = APIClient()) {
        self.api = api
    }

    // MARK: - Public entry points

    func bootstrap() async {
        #if DEBUG || COACH_LAB
        if DemoSession.isActive { return }  // the demo never asks for Health
        #endif
        guard HKHealthStore.isHealthDataAvailable() else { return }
        guard await requestAuthorization() else { return }
        registerObserver()
        await sync()
    }

    func sync() async {
        #if DEBUG || COACH_LAB
        if DemoSession.isActive { return }
        #endif
        guard HKHealthStore.isHealthDataAvailable() else { return }
        if isSyncing { return }
        isSyncing = true
        defer { isSyncing = false }

        let anchor = HealthKitAnchorStore.load()
        let workouts: [HKWorkout]
        let newAnchor: HKQueryAnchor?
        do {
            (workouts, newAnchor) = try await fetchWorkouts(anchor: anchor)
        } catch {
            // A locked phone keeps Health data encrypted; the next unlocked
            // sync picks up where this one stopped, so it isn't a failure.
            if Self.isLockedDeviceError(error) { return }
            ClientLogger.shared.warn(
                "healthkit_fetch_failed",
                details: ["error": String(describing: error)]
            )
            return
        }

        guard !workouts.isEmpty else {
            if let newAnchor { HealthKitAnchorStore.save(newAnchor) }
            await syncSteps()
            await syncDailyMetrics()
            return
        }

        var payloads: [HealthKitIngestWorkout] = []
        payloads.reserveCapacity(workouts.count)
        for workout in workouts {
            payloads.append(await buildPayload(for: workout))
        }

        var index = 0
        while index < payloads.count {
            let end = min(index + Self.batchSize, payloads.count)
            let batch = Array(payloads[index..<end])
            do {
                let _: HealthKitIngestResponse = try await api.post(
                    "/api/ingest/healthkit",
                    body: HealthKitIngestRequest(workouts: batch, daily: [])
                )
            } catch {
                // Don't advance the anchor on a failed upload — the next run
                // re-pulls the same workouts and the backend dedupes by
                // external_id, so nothing is lost or duplicated.
                ClientLogger.shared.warn(
                    "healthkit_upload_failed",
                    details: [
                        "error": String(describing: error),
                        "uploaded": index,
                        "remaining": payloads.count - index,
                    ]
                )
                return
            }
            index = end
        }

        if let newAnchor { HealthKitAnchorStore.save(newAnchor) }
        ClientLogger.shared.lifecycle(
            "healthkit_sync",
            details: ["uploaded": payloads.count]
        )
        await syncSteps()
        await syncDailyMetrics()
    }

    private func syncSteps() async {
        let defaults = UserDefaults.standard
        let lastUpload = defaults.object(forKey: Self.stepsLastUploadKey) as? Date
        let now = Date()
        let days = HealthSyncWindow.days(
            lastUpload: lastUpload,
            now: now,
            overlapDays: Self.stepsRollingDays,
            maxDays: Self.stepsMaxDays,
            calendar: Calendar.current
        )
        let daily: [HealthKitIngestDaily]
        do {
            daily = try await fetchDailySteps(days: days)
        } catch {
            if Self.isLockedDeviceError(error) { return }
            ClientLogger.shared.warn(
                "healthkit_steps_fetch_failed",
                details: ["error": String(describing: error)]
            )
            return
        }
        guard !daily.isEmpty else { return }

        // The server takes at most 60 step days per request.
        var index = 0
        while index < daily.count {
            let end = min(index + Self.stepsBatchSize, daily.count)
            do {
                let _: HealthKitIngestResponse = try await api.post(
                    "/api/ingest/healthkit",
                    body: HealthKitIngestRequest(workouts: [], daily: Array(daily[index..<end]))
                )
            } catch {
                ClientLogger.shared.warn(
                    "healthkit_steps_upload_failed",
                    details: [
                        "error": String(describing: error),
                        "uploaded": index,
                        "remaining": daily.count - index,
                    ]
                )
                return
            }
            index = end
        }
        defaults.set(now, forKey: Self.stepsLastUploadKey)
        ClientLogger.shared.lifecycle(
            "healthkit_steps_sync",
            details: ["uploaded": daily.count, "days": days]
        )
    }

    /// HealthKit refuses reads while the device is locked
    /// (`errorDatabaseInaccessible`, "Protected health data is inaccessible").
    /// Background deliveries hit it routinely.
    static func isLockedDeviceError(_ error: Error) -> Bool {
        (error as? HKError)?.code == .errorDatabaseInaccessible
    }

    // MARK: - Authorization

    private static let readTypes: Set<HKObjectType> = [
        HKObjectType.workoutType(),
        HKQuantityType(.heartRate),
        HKQuantityType(.stepCount),
        HKQuantityType(.distanceWalkingRunning),
        // Apple Watch as a main device: nightly sleep and recovery signals.
        HKCategoryType(.sleepAnalysis),
        HKQuantityType(.heartRateVariabilitySDNN),
        HKQuantityType(.restingHeartRate),
        HKQuantityType(.respiratoryRate),
        HKQuantityType(.oxygenSaturation),
        HKQuantityType(.activeEnergyBurned),
    ]

    /// Whether iOS has already shown its Health access sheet for these
    /// types. It shows the sheet once; after that, access changes only in the
    /// Health app. HealthKit never says whether reading was allowed.
    nonisolated func accessWasRequested() async -> Bool {
        #if DEBUG || COACH_LAB
        if DemoSession.isActive { return false }
        #endif
        guard HKHealthStore.isHealthDataAvailable() else { return false }
        let status = try? await store.statusForAuthorizationRequest(toShare: [], read: Self.readTypes)
        return status == .unnecessary
    }

    private func requestAuthorization() async -> Bool {
        do {
            try await store.requestAuthorization(toShare: [], read: Self.readTypes)
            return true
        } catch {
            ClientLogger.shared.warn(
                "healthkit_auth_failed",
                details: ["error": String(describing: error)]
            )
            return false
        }
    }

    // MARK: - Observer + background delivery

    private func registerObserver() {
        guard !observerRegistered else { return }
        observerRegistered = true

        let workoutType = HKObjectType.workoutType()
        let query = HKObserverQuery(
            sampleType: workoutType,
            predicate: nil
        ) { [weak self] _, completionHandler, error in
            guard let self else { completionHandler(); return }
            if error != nil { completionHandler(); return }
            Task {
                await self.sync()
                completionHandler()
            }
        }
        store.execute(query)

        store.enableBackgroundDelivery(for: workoutType, frequency: .immediate) { success, error in
            if !success {
                ClientLogger.shared.warn(
                    "healthkit_background_delivery_failed",
                    details: ["error": String(describing: error)]
                )
            }
        }
    }

    // MARK: - Queries

    private func fetchWorkouts(
        anchor: HKQueryAnchor?
    ) async throws -> (workouts: [HKWorkout], newAnchor: HKQueryAnchor?) {
        try await withCheckedThrowingContinuation { continuation in
            let query = HKAnchoredObjectQuery(
                type: HKObjectType.workoutType(),
                predicate: nil,
                anchor: anchor,
                limit: HKObjectQueryNoLimit
            ) { _, samples, _, newAnchor, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                let workouts = (samples as? [HKWorkout]) ?? []
                continuation.resume(returning: (workouts, newAnchor))
            }
            store.execute(query)
        }
    }

    private func fetchHeartRate(
        for workout: HKWorkout
    ) async throws -> [(date: Date, bpm: Double)] {
        let hrType = HKQuantityType(.heartRate)
        let predicate = HKQuery.predicateForSamples(
            withStart: workout.startDate,
            end: workout.endDate,
            options: []
        )
        let sort = NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: true)
        let unit = HKUnit.count().unitDivided(by: .minute())

        return try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: hrType,
                predicate: predicate,
                limit: HKObjectQueryNoLimit,
                sortDescriptors: [sort]
            ) { _, samples, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                let points = (samples as? [HKQuantitySample] ?? []).map {
                    (date: $0.startDate, bpm: $0.quantity.doubleValue(for: unit))
                }
                continuation.resume(returning: points)
            }
            store.execute(query)
        }
    }

    /// Daily step totals, each with the day's walking + running distance
    /// when Health has one. A distance read that fails (or is not yet
    /// authorized) still sends the steps.
    private func fetchDailySteps(days: Int) async throws -> [HealthKitIngestDaily] {
        let steps = try await dailySums(of: HKQuantityType(.stepCount), unit: .count(), days: days)
        let meters = (try? await dailySums(
            of: HKQuantityType(.distanceWalkingRunning), unit: .meter(), days: days
        )) ?? [:]
        return steps.keys.sorted().compactMap { date in
            let count = Int((steps[date] ?? 0).rounded())
            guard count > 0 else { return nil }
            return HealthKitIngestDaily(date: date, steps: count, distanceM: meters[date].map { $0.rounded() })
        }
    }

    /// One cumulative sum per local day over the last `days` days, keyed by
    /// `yyyy-MM-dd`.
    private func dailySums(of type: HKQuantityType, unit: HKUnit, days: Int) async throws -> [String: Double] {
        let calendar = Calendar.current
        let end = calendar.startOfDay(for: Date())
        guard
            let start = calendar.date(
                byAdding: .day,
                value: -(days - 1),
                to: end
            )
        else {
            return [:]
        }

        return try await withCheckedThrowingContinuation { continuation in
            var interval = DateComponents()
            interval.day = 1

            let query = HKStatisticsCollectionQuery(
                quantityType: type,
                quantitySamplePredicate: nil,
                options: .cumulativeSum,
                anchorDate: end,
                intervalComponents: interval
            )

            query.initialResultsHandler = { _, collection, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                guard let collection else {
                    continuation.resume(returning: [:])
                    return
                }

                let formatter = DateFormatter()
                formatter.calendar = calendar
                formatter.locale = Locale(identifier: "en_US_POSIX")
                formatter.timeZone = calendar.timeZone
                formatter.dateFormat = "yyyy-MM-dd"

                var sums: [String: Double] = [:]
                collection.enumerateStatistics(from: start, to: calendar.date(byAdding: .day, value: 1, to: end)!) { stats, _ in
                    guard let quantity = stats.sumQuantity() else { return }
                    sums[formatter.string(from: stats.startDate)] = quantity.doubleValue(for: unit)
                }
                continuation.resume(returning: sums)
            }
            store.execute(query)
        }
    }

    // MARK: - Payload assembly

    private func buildPayload(for workout: HKWorkout) async -> HealthKitIngestWorkout {
        let points = (try? await fetchHeartRate(for: workout)) ?? []
        let downsampled = Self.downsample(
            points: points,
            start: workout.startDate,
            end: workout.endDate
        )

        return HealthKitIngestWorkout(
            externalId: workout.uuid.uuidString,
            sport: HealthKitSportMapper.sport(for: workout.workoutActivityType),
            start: Self.iso.string(from: workout.startDate),
            end: Self.iso.string(from: workout.endDate),
            sourceName: workout.sourceRevision.source.name,
            kilojoule: workout.totalEnergyBurned?.doubleValue(for: HKUnit.jouleUnit(with: .kilo)),
            distanceM: workout.totalDistance?.doubleValue(for: .meter()),
            avgHr: downsampled.avg,
            maxHr: downsampled.max,
            hrSeries: downsampled.series
        )
    }

    private static func downsample(
        points: [(date: Date, bpm: Double)],
        start: Date,
        end: Date
    ) -> (series: HealthKitHRSeries?, avg: Int?, max: Int?) {
        guard !points.isEmpty else { return (nil, nil, nil) }

        let duration = Swift.max(0, end.timeIntervalSince(start))
        var interval = baseIntervalSec
        while duration / Double(interval) > Double(targetMaxPoints) {
            interval += baseIntervalSec
        }

        let bucketCount = Swift.max(1, Int(ceil(duration / Double(interval))))
        var sums = [Double](repeating: 0, count: bucketCount)
        var counts = [Int](repeating: 0, count: bucketCount)

        for point in points {
            let offset = point.date.timeIntervalSince(start)
            guard offset >= 0 else { continue }
            let idx = Swift.min(bucketCount - 1, Int(offset / Double(interval)))
            sums[idx] += point.bpm
            counts[idx] += 1
        }

        let bpm: [Int?] = (0..<bucketCount).map { i in
            counts[i] > 0 ? Int((sums[i] / Double(counts[i])).rounded()) : nil
        }

        let allBpm = points.map { $0.bpm }
        let avg = Int((allBpm.reduce(0, +) / Double(allBpm.count)).rounded())
        let maxBpm = Int((allBpm.max() ?? 0).rounded())

        let series = HealthKitHRSeries(
            intervalSec: interval,
            startOffsetSec: 0,
            bpm: bpm
        )
        return (series, avg, maxBpm)
    }
}
