import Foundation

/// `/api/ios/weekly`: the web Weekly Review (`computeWeeklyReview`) in
/// snake_case. This week is today plus the six days before it; last week is
/// the seven days before that.
struct WeeklyPayload: Decodable, Equatable {
    let current: Window
    let previous: Window
    let currentScoredDays: Int
    let previousScoredDays: Int
    let minScoredDays: Int
    /// Both weeks have at least `minScoredDays` scored recovery days.
    let comparable: Bool
    /// This week has no recovery, sleep, strain or workout rows at all.
    let empty: Bool
    let metrics: [Metric]
    let bestRecovery: DayValue?
    let worstRecovery: DayValue?
    let shortNights: Int
    let sleepNights: Int
    let consistency: Consistency?
    let workouts: Workouts
    let highlights: [String]

    enum CodingKeys: String, CodingKey {
        case current, previous, comparable, empty, metrics, consistency, workouts, highlights
        case currentScoredDays = "current_scored_days"
        case previousScoredDays = "previous_scored_days"
        case minScoredDays = "min_scored_days"
        case bestRecovery = "best_recovery"
        case worstRecovery = "worst_recovery"
        case shortNights = "short_nights"
        case sleepNights = "sleep_nights"
    }

    struct Window: Decodable, Equatable {
        let start: String
        let end: String
    }

    struct DayValue: Decodable, Equatable {
        let date: String
        let value: Double
    }

    struct Metric: Decodable, Equatable, Identifiable {
        let key: String
        let label: String
        let unit: String
        let decimals: Int
        let current: Double?
        let previous: Double?
        let currentN: Int
        let previousN: Int
        /// current − previous; nil when either week lacks enough values.
        let delta: Double?
        let direction: Direction?
        let tone: Tone?

        var id: String { key }

        enum Direction: String, Decodable { case up, down, flat }
        enum Tone: String, Decodable { case good, bad, neutral }

        enum CodingKeys: String, CodingKey {
            case key, label, unit, decimals, current, previous, delta, direction, tone
            case currentN = "current_n"
            case previousN = "previous_n"
        }

        init(key: String, label: String, unit: String, decimals: Int,
             current: Double?, previous: Double?, currentN: Int = 0, previousN: Int = 0,
             delta: Double? = nil, direction: Direction? = nil, tone: Tone? = nil) {
            self.key = key
            self.label = label
            self.unit = unit
            self.decimals = decimals
            self.current = current
            self.previous = previous
            self.currentN = currentN
            self.previousN = previousN
            self.delta = delta
            self.direction = direction
            self.tone = tone
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            key = try c.decode(String.self, forKey: .key)
            label = try c.decode(String.self, forKey: .label)
            unit = try c.decode(String.self, forKey: .unit)
            decimals = try c.decode(Int.self, forKey: .decimals)
            current = try c.decodeIfPresent(Double.self, forKey: .current)
            previous = try c.decodeIfPresent(Double.self, forKey: .previous)
            currentN = try c.decode(Int.self, forKey: .currentN)
            previousN = try c.decode(Int.self, forKey: .previousN)
            delta = try c.decodeIfPresent(Double.self, forKey: .delta)
            // Unknown values from a newer server degrade to "no comparison"
            // instead of failing the whole screen.
            direction = (try? c.decodeIfPresent(String.self, forKey: .direction)).flatMap(Direction.init(rawValue:))
            tone = (try? c.decodeIfPresent(String.self, forKey: .tone)).flatMap(Tone.init(rawValue:))
        }
    }

    struct Consistency: Decodable, Equatable {
        let bedtimeStdMin: Double
        let wakeStdMin: Double
        let nights: Int

        enum CodingKeys: String, CodingKey {
            case nights
            case bedtimeStdMin = "bedtime_std_min"
            case wakeStdMin = "wake_std_min"
        }
    }

    struct Workouts: Decodable, Equatable {
        let count: Int
        let totalMin: Double
        let zone2Min: Double?

        enum CodingKeys: String, CodingKey {
            case count
            case totalMin = "total_min"
            case zone2Min = "zone2_min"
        }
    }
}
