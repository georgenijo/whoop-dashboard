import Foundation

/// `GET /api/ios/day` — the web Day detail page model (`DayDetail` in
/// apps/web/src/lib/analytics/dayDetail.ts), sent unchanged. Keys are
/// already camelCase, so no CodingKeys are needed.
struct DayDetailPayload: Decodable, Hashable {
    let date: String
    let today: String
    let isToday: Bool
    let prevDate: String
    /// nil when `date` is today: the next day is in the future.
    let nextDate: String?
    let prevWithData: String?
    let nextWithData: String?
    let hasAnyData: Bool
    let recovery: Recovery?
    let sleep: Sleep?
    let naps: Naps
    let strain: Strain?
    let workouts: [Workout]
    let journal: [JournalEntry]
    let recap: String
    /// Days with data, newest first, never after `today`.
    let pickerDates: [String]

    enum Band: String, Decodable {
        case green, yellow, red

        var label: String { rawValue.capitalized }
    }

    struct Recovery: Decodable, Hashable {
        let score: Double?
        let band: Band?
        let hrv: Double?
        let rhr: Double?
        let spo2: Double?
        let skinTemp: Double?
        let respiratoryRate: Double?
    }

    struct Stage: Decodable, Hashable, Identifiable {
        enum Key: String, Decodable, Hashable { case deep, rem, light, awake }
        let key: Key
        let label: String
        let ms: Double
        let pct: Double

        var id: Key { key }
    }

    struct Sleep: Decodable, Hashable {
        let asleepMs: Double?
        let inBedMs: Double?
        let needMs: Double?
        let performance: Double?
        let efficiency: Double?
        let consistency: Double?
        let disturbances: Double?
        let bedtime: String?
        let wake: String?
        let stages: [Stage]
    }

    struct Naps: Decodable, Hashable {
        let count: Int
        let totalMs: Double
    }

    struct Strain: Decodable, Hashable {
        let strain: Double?
        let kcal: Double?
        let avgHr: Double?
        let maxHr: Double?
    }

    struct Workout: Decodable, Hashable, Identifiable {
        let id: String
        let sport: String
        let startTime: String?
        let durationSec: Double?
        let strain: Double?
        let avgHr: Double?
        let maxHr: Double?
        let kcal: Double?
        let distanceKm: Double?
    }

    struct JournalEntry: Decodable, Hashable {
        let title: String?
        let content: String?
        let mood: String?
        let tags: [String]
    }
}
