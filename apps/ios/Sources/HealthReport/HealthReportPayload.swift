import Foundation

/// `/api/ios/health-report` — the iOS twin of the web `/report` page
/// (HEALTH_REPORT=1). Numbers arrive raw; `HealthReportFormat` renders them the
/// way the web report does.
struct HealthReportPayload: Decodable, Equatable {
    let days: Int
    let dayOptions: [Int]
    let start: String
    let end: String
    let coverage: Coverage
    let metrics: [Metric]
    let skinTempMaxDeviation: NotableDay?
    let workouts: Workouts
    let notable: Notable
    let empty: Bool

    struct Coverage: Decodable, Equatable {
        let days: Int
        let recoveryDays: Int
        let sleepNights: Int
        let strainDays: Int

        enum CodingKeys: String, CodingKey {
            case days
            case recoveryDays = "recovery_days"
            case sleepNights = "sleep_nights"
            case strainDays = "strain_days"
        }
    }

    struct Metric: Decodable, Equatable, Identifiable {
        let key: String
        let label: String
        let unit: String
        let decimals: Int
        let stat: Stat?

        var id: String { key }
    }

    struct Stat: Decodable, Equatable {
        let avg: Double
        let min: Double
        let max: Double
        let minDate: String
        let maxDate: String
        let n: Int

        enum CodingKeys: String, CodingKey {
            case avg, min, max, n
            case minDate = "min_date"
            case maxDate = "max_date"
        }
    }

    struct NotableDay: Decodable, Equatable {
        let date: String
        let value: Double
    }

    struct Workouts: Decodable, Equatable {
        let count: Int
        let totalSec: Double

        enum CodingKeys: String, CodingKey {
            case count
            case totalSec = "total_sec"
        }
    }

    struct Notable: Decodable, Equatable {
        let bestRecovery: NotableDay?
        let worstRecovery: NotableDay?
        let longestSleep: NotableDay?

        enum CodingKeys: String, CodingKey {
            case bestRecovery = "best_recovery"
            case worstRecovery = "worst_recovery"
            case longestSleep = "longest_sleep"
        }
    }

    enum CodingKeys: String, CodingKey {
        case days, start, end, coverage, metrics, workouts, notable, empty
        case dayOptions = "day_options"
        case skinTempMaxDeviation = "skin_temp_max_deviation"
    }

    /// Skin temperature is hidden when no day carries a reading, as on web.
    var visibleMetrics: [Metric] {
        metrics.filter { $0.key != "skinTemp" || $0.stat != nil }
    }

    /// `payload` only when it was loaded for `selected` (and agrees on the
    /// day count), so a stale period is never shown or shared mid-switch.
    static func matching(_ payload: HealthReportPayload?, loadedRange: DateRange?,
                         selected: DateRange) -> HealthReportPayload? {
        guard let payload, loadedRange == selected, payload.days == selected.days else { return nil }
        return payload
    }
}
