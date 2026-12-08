import Foundation

/// `GET /api/ios/activity?weeks=6&before=YYYY-MM-DD`: the training log, one
/// calendar week (Monday to Sunday, in the user's timezone) per entry.
/// Mirrors `apps/web/src/app/api/ios/activity/contract.ts` one-to-one.
struct ActivityPayload: Decodable, Equatable {
    /// User-local today, `yyyy-MM-dd`.
    let today: String
    /// Newest first.
    let weeks: [Week]
    /// The 12 weeks ending with the newest returned week, oldest first.
    let runDistanceByWeek: [WeekDistance]
    let records: Records
    let year: Year
    /// Pass as `before` for the next page back; nil when history is exhausted.
    let nextBefore: String?

    struct Session: Decodable, Equatable, Identifiable {
        let id: String
        /// User-local calendar date of the start, `yyyy-MM-dd`.
        let date: String
        /// UTC ISO start time.
        let start: String?
        let sport: String
        let durationSec: Double
        let distanceM: Double?
        let strain: Double?
        let avgHr: Double?
        let sources: [String]
        let hasRoute: Bool

        enum CodingKeys: String, CodingKey {
            case id, date, start, sport, strain, sources
            case durationSec = "duration_sec"
            case distanceM = "distance_m"
            case avgHr = "avg_hr"
            case hasRoute = "has_route"
        }

        init(id: String, date: String, start: String? = nil, sport: String, durationSec: Double,
             distanceM: Double? = nil, strain: Double? = nil, avgHr: Double? = nil,
             sources: [String] = [], hasRoute: Bool = false) {
            self.id = id
            self.date = date
            self.start = start
            self.sport = sport
            self.durationSec = durationSec
            self.distanceM = distanceM
            self.strain = strain
            self.avgHr = avgHr
            self.sources = sources
            self.hasRoute = hasRoute
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(String.self, forKey: .id)
            date = try c.decode(String.self, forKey: .date)
            start = try c.decodeIfPresent(String.self, forKey: .start)
            sport = try c.decode(String.self, forKey: .sport)
            durationSec = try c.decode(Double.self, forKey: .durationSec)
            distanceM = try c.decodeIfPresent(Double.self, forKey: .distanceM)
            strain = try c.decodeIfPresent(Double.self, forKey: .strain)
            avgHr = try c.decodeIfPresent(Double.self, forKey: .avgHr)
            sources = (try? c.decodeIfPresent([String].self, forKey: .sources)) ?? []
            hasRoute = (try? c.decodeIfPresent(Bool.self, forKey: .hasRoute)) ?? false
        }
    }

    struct Totals: Decodable, Equatable {
        let sessions: Int
        let durationSec: Double
        let runDistanceM: Double

        enum CodingKeys: String, CodingKey {
            case sessions
            case durationSec = "duration_sec"
            case runDistanceM = "run_distance_m"
        }

        init(sessions: Int, durationSec: Double, runDistanceM: Double) {
            self.sessions = sessions
            self.durationSec = durationSec
            self.runDistanceM = runDistanceM
        }
    }

    struct Week: Decodable, Equatable, Identifiable {
        /// Monday, `yyyy-MM-dd`.
        let start: String
        /// Sunday, `yyyy-MM-dd`.
        let end: String
        let isCurrent: Bool
        /// Newest first.
        let sessions: [Session]
        let totals: Totals
        let recoveryAvg: Double?
        let sleepAvgHours: Double?

        var id: String { start }

        enum CodingKeys: String, CodingKey {
            case start, end, sessions, totals
            case isCurrent = "is_current"
            case recoveryAvg = "recovery_avg"
            case sleepAvgHours = "sleep_avg_hours"
        }

        init(start: String, end: String, isCurrent: Bool = false, sessions: [Session], totals: Totals? = nil,
             recoveryAvg: Double? = nil, sleepAvgHours: Double? = nil) {
            self.start = start
            self.end = end
            self.isCurrent = isCurrent
            self.sessions = sessions
            self.totals = totals ?? Totals(
                sessions: sessions.count, durationSec: sessions.reduce(0) { $0 + $1.durationSec },
                runDistanceM: 0)
            self.recoveryAvg = recoveryAvg
            self.sleepAvgHours = sleepAvgHours
        }
    }

    struct WeekDistance: Decodable, Equatable {
        let start: String
        let distanceM: Double

        enum CodingKeys: String, CodingKey {
            case start
            case distanceM = "distance_m"
        }

        init(start: String, distanceM: Double) {
            self.start = start
            self.distanceM = distanceM
        }
    }

    struct LongestRun: Decodable, Equatable {
        let workoutId: String
        let date: String
        let distanceM: Double
        /// The longest run before this one; nil when it is the first run.
        let previousBestM: Double?

        enum CodingKeys: String, CodingKey {
            case date
            case workoutId = "workout_id"
            case distanceM = "distance_m"
            case previousBestM = "previous_best_m"
        }

        init(workoutId: String, date: String, distanceM: Double, previousBestM: Double? = nil) {
            self.workoutId = workoutId
            self.date = date
            self.distanceM = distanceM
            self.previousBestM = previousBestM
        }
    }

    struct BiggestRunWeek: Decodable, Equatable {
        /// Monday of the week.
        let start: String
        let distanceM: Double
        /// The biggest earlier week of the same year; nil when there is none.
        let previousBestM: Double?

        enum CodingKeys: String, CodingKey {
            case start
            case distanceM = "distance_m"
            case previousBestM = "previous_best_m"
        }

        init(start: String, distanceM: Double, previousBestM: Double? = nil) {
            self.start = start
            self.distanceM = distanceM
            self.previousBestM = previousBestM
        }
    }

    struct Records: Decodable, Equatable {
        let longestRun: LongestRun?
        let biggestRunWeek: BiggestRunWeek?

        enum CodingKeys: String, CodingKey {
            case longestRun = "longest_run"
            case biggestRunWeek = "biggest_run_week"
        }

        init(longestRun: LongestRun? = nil, biggestRunWeek: BiggestRunWeek? = nil) {
            self.longestRun = longestRun
            self.biggestRunWeek = biggestRunWeek
        }
    }

    struct SportCount: Decodable, Equatable {
        let sport: String
        let sessions: Int

        init(sport: String, sessions: Int) {
            self.sport = sport
            self.sessions = sessions
        }
    }

    struct Year: Decodable, Equatable {
        let year: Int
        let sessions: Int
        let durationSec: Double
        let runDistanceM: Double
        /// Most sessions first.
        let sports: [SportCount]
        let previousYearSessions: Int

        enum CodingKeys: String, CodingKey {
            case year, sessions, sports
            case durationSec = "duration_sec"
            case runDistanceM = "run_distance_m"
            case previousYearSessions = "previous_year_sessions"
        }

        init(year: Int, sessions: Int, durationSec: Double, runDistanceM: Double,
             sports: [SportCount], previousYearSessions: Int = 0) {
            self.year = year
            self.sessions = sessions
            self.durationSec = durationSec
            self.runDistanceM = runDistanceM
            self.sports = sports
            self.previousYearSessions = previousYearSessions
        }
    }

    enum CodingKeys: String, CodingKey {
        case today, weeks, records, year
        case runDistanceByWeek = "run_distance_by_week"
        case nextBefore = "next_before"
    }

    init(today: String, weeks: [Week], runDistanceByWeek: [WeekDistance], records: Records, year: Year,
         nextBefore: String?) {
        self.today = today
        self.weeks = weeks
        self.runDistanceByWeek = runDistanceByWeek
        self.records = records
        self.year = year
        self.nextBefore = nextBefore
    }
}

final class ActivityService {
    private let api: APIClient
    init(api: APIClient) { self.api = api }

    /// One page of the log. Pass the previous page's `nextBefore` as `before`.
    func load(weeks: Int = 6, before: String? = nil) async throws -> ActivityPayload {
        var query = [URLQueryItem(name: "weeks", value: String(weeks))]
        if let before { query.append(URLQueryItem(name: "before", value: before)) }
        return try await api.get("/api/ios/activity", query: query)
    }

    /// The user's saved distance unit (`/api/settings`); nil when unset or unreadable.
    func distanceUnitSetting() async -> String? {
        let settings: InstructionSettings? = try? await api.get("/api/settings")
        return settings?.distanceUnit
    }
}
