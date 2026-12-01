import Foundation

/// `/api/ios/load`: the web `/load` page's acute:chronic workload model
/// (`buildLoadSummary` in `apps/web/src/lib/analytics/acwr.ts`), snake_cased.
struct TrainingLoadPayload: Decodable {
    let today: String
    let acuteWindowDays: Int
    let chronicWindowDays: Int
    let current: Point
    /// 12 weeks ending today, oldest first, one entry per calendar day.
    let series: [Point]
    let historyDays: Int
    let baselineDaysRemaining: Int
    let projection: Projection
    let suggestion: String
    let zones: [ZoneBand]

    struct Point: Decodable, Hashable, Identifiable {
        let date: String
        let acute: Double?
        let chronic: Double?
        let ratio: Double?
        let zone: String?
        let status: String
        let acuteDays: Int
        let chronicDays: Int

        var id: String { date }

        enum CodingKeys: String, CodingKey {
            case date, acute, chronic, ratio, zone, status
            case acuteDays = "acute_days"
            case chronicDays = "chronic_days"
        }
    }

    struct Projection: Decodable {
        let date: String
        let rest: Point
        let hard: Point
        let restStrain: Double
        let hardStrain: Double

        enum CodingKeys: String, CodingKey {
            case date, rest, hard
            case restStrain = "rest_strain"
            case hardStrain = "hard_strain"
        }
    }

    /// Zone thresholds from the server classifier; `max == nil` is open-ended.
    struct ZoneBand: Decodable, Hashable, Identifiable {
        let zone: String
        let label: String
        let min: Double
        let max: Double?

        var id: String { zone }
    }

    enum CodingKeys: String, CodingKey {
        case today, current, series, projection, suggestion, zones
        case acuteWindowDays = "acute_window_days"
        case chronicWindowDays = "chronic_window_days"
        case historyDays = "history_days"
        case baselineDaysRemaining = "baseline_days_remaining"
    }
}
