import Foundation

/// `/api/ios/year` — the web `/year` page's Year in Review, computed server-side
/// by the same analytics module (`lib/analytics/yearReview.ts`).
struct YearReviewPayload: Decodable, Hashable {
    let year: Int
    let currentYear: Int
    let minYear: Int
    let minMonthDays: Int
    let start: String
    let end: String
    let isCurrentYear: Bool
    let daysInYear: Int
    let daysElapsed: Int
    let hasData: Bool
    let daysScored: Int
    let averages: Averages
    let months: [Month]
    let bestMonth: Month?
    let worstMonth: Month?
    let greenStreak: Streak?
    let greenDays: Int
    let highestStrainDay: Dated?
    let workouts: Workouts
    let consistencyTrend: ConsistencyTrend?
    let personalBests: PersonalBests
    let highlights: [String]

    enum CodingKeys: String, CodingKey {
        case year, start, end, averages, months, workouts, highlights
        case currentYear = "current_year"
        case minYear = "min_year"
        case minMonthDays = "min_month_days"
        case isCurrentYear = "is_current_year"
        case daysInYear = "days_in_year"
        case daysElapsed = "days_elapsed"
        case hasData = "has_data"
        case daysScored = "days_scored"
        case bestMonth = "best_month"
        case worstMonth = "worst_month"
        case greenStreak = "green_streak"
        case greenDays = "green_days"
        case highestStrainDay = "highest_strain_day"
        case consistencyTrend = "consistency_trend"
        case personalBests = "personal_bests"
    }

    struct Averages: Decodable, Hashable {
        let recovery: Double?
        let hrv: Double?
        let rhr: Double?
        let sleepHours: Double?
        let strain: Double?

        enum CodingKeys: String, CodingKey {
            case recovery, hrv, rhr, strain
            case sleepHours = "sleep_hours"
        }
    }

    struct Month: Decodable, Hashable, Identifiable {
        let month: Int
        let label: String
        let scoredDays: Int
        let recovery: Double?
        let hrv: Double?
        let rhr: Double?
        let sleepHours: Double?
        let consistency: Double?
        let consistencyNights: Int
        let partial: Bool

        var id: Int { month }

        enum CodingKeys: String, CodingKey {
            case month, label, recovery, hrv, rhr, consistency, partial
            case scoredDays = "scored_days"
            case sleepHours = "sleep_hours"
            case consistencyNights = "consistency_nights"
        }
    }

    struct Streak: Decodable, Hashable {
        let days: Int
        let start: String
        let end: String
    }

    struct Dated: Decodable, Hashable {
        let value: Double
        let date: String
    }

    struct Workouts: Decodable, Hashable {
        let count: Int
        let minutes: Double
        /// HR zones 1–5 (index 0 = zone 1).
        let zoneMinutes: [Double]
        let topSports: [Sport]

        enum CodingKeys: String, CodingKey {
            case count, minutes
            case zoneMinutes = "zone_minutes"
            case topSports = "top_sports"
        }

        struct Sport: Decodable, Hashable {
            let sport: String
            let count: Int
            let minutes: Double
        }
    }

    struct ConsistencyTrend: Decodable, Hashable {
        struct Anchor: Decodable, Hashable {
            let label: String
            let value: Double
        }
        let from: Anchor
        let to: Anchor
        let delta: Double
    }

    struct PersonalBests: Decodable, Hashable {
        let highestHrv: Dated?
        let lowestRhr: Dated?
        let longestSleepHours: Dated?

        enum CodingKeys: String, CodingKey {
            case highestHrv = "highest_hrv"
            case lowestRhr = "lowest_rhr"
            case longestSleepHours = "longest_sleep_hours"
        }
    }
}
