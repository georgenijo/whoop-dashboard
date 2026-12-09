import Foundation

struct HealthKitHRSeries: Encodable {
    let intervalSec: Int
    let startOffsetSec: Int
    let bpm: [Int?]

    enum CodingKeys: String, CodingKey {
        case intervalSec = "interval_sec"
        case startOffsetSec = "start_offset_sec"
        case bpm
    }
}

struct HealthKitIngestWorkout: Encodable {
    let externalId: String
    let sport: String
    let start: String
    let end: String
    let sourceName: String?
    let kilojoule: Double?
    let distanceM: Double?
    let avgHr: Int?
    let maxHr: Int?
    let hrSeries: HealthKitHRSeries?

    enum CodingKeys: String, CodingKey {
        case externalId = "external_id"
        case sport
        case start
        case end
        case sourceName = "source_name"
        case kilojoule
        case distanceM = "distance_m"
        case avgHr = "avg_hr"
        case maxHr = "max_hr"
        case hrSeries = "hr_series"
    }
}

struct HealthKitIngestDaily: Encodable {
    let date: String
    let steps: Int
    /// Walking + running distance in meters; nil when Health has none.
    var distanceM: Double?

    enum CodingKeys: String, CodingKey {
        case date, steps
        case distanceM = "distance_m"
    }
}

/// The night's sleep inside a daily-metrics record. Millisecond totals; the
/// server derives efficiency and has no sleep need or performance to store.
struct HealthKitIngestSleep: Encodable, Equatable {
    let start: String
    let end: String
    let startLocal: String
    let endLocal: String
    let inBedMs: Int
    let lightMs: Int
    let deepMs: Int
    let remMs: Int
    let awakeMs: Int

    enum CodingKeys: String, CodingKey {
        case start
        case end
        case startLocal = "start_local"
        case endLocal = "end_local"
        case inBedMs = "in_bed_ms"
        case lightMs = "light_ms"
        case deepMs = "deep_ms"
        case remMs = "rem_ms"
        case awakeMs = "awake_ms"
    }
}

/// One local calendar day of Apple Health recovery/sleep/activity aggregates.
/// Absent (nil) fields are omitted from the JSON; Apple has no recovery or
/// strain score, so none is sent.
struct HealthKitIngestDailyMetrics: Encodable, Equatable {
    let date: String
    let sleep: HealthKitIngestSleep?
    /// Mean SDNN in milliseconds (not RMSSD).
    let hrvSdnnMs: Double?
    let restingHr: Int?
    let respiratoryRate: Double?
    /// Percent, 0-100.
    let spo2Pct: Double?
    let activeEnergyKcal: Int?
    let avgHr: Int?
    let maxHr: Int?

    enum CodingKeys: String, CodingKey {
        case date
        case sleep
        case hrvSdnnMs = "hrv_sdnn_ms"
        case restingHr = "resting_hr"
        case respiratoryRate = "respiratory_rate"
        case spo2Pct = "spo2_pct"
        case activeEnergyKcal = "active_energy_kcal"
        case avgHr = "avg_hr"
        case maxHr = "max_hr"
    }

    var isEmpty: Bool {
        sleep == nil && hrvSdnnMs == nil && restingHr == nil && respiratoryRate == nil
            && spo2Pct == nil && activeEnergyKcal == nil && avgHr == nil && maxHr == nil
    }
}

struct HealthKitIngestRequest: Encodable {
    let workouts: [HealthKitIngestWorkout]
    let daily: [HealthKitIngestDaily]
    /// Optional: servers and builds from before Apple Health became a main
    /// device ignore or never send it.
    var dailyMetrics: [HealthKitIngestDailyMetrics]? = nil

    enum CodingKeys: String, CodingKey {
        case workouts
        case daily
        case dailyMetrics = "daily_metrics"
    }
}

struct HealthKitIngestResponse: Decodable {
    let matched: Int
    let inserted: Int
    let enriched: Int
    let skipped: Int
    let steps: StepsResult?
    let dailyMetrics: StepsResult?

    enum CodingKeys: String, CodingKey {
        case matched, inserted, enriched, skipped, steps
        case dailyMetrics = "daily_metrics"
    }

    struct StepsResult: Decodable {
        let upserted: Int
        let skipped: Int
    }
}
