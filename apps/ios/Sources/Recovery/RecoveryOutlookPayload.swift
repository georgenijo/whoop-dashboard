import Foundation

/// `/api/ios/recovery/outlook`: tomorrow's recovery band built only from the
/// user's own past days (web `lib/analytics/recoveryOutlook.ts`, flag
/// `RECOVERY_OUTLOOK=1`). Keys are the analytics module's camelCase as-is.
struct RecoveryOutlookPayload: Decodable {
    /// False when the server flag is off; the card is then not shown.
    let enabled: Bool
    let outlook: RecoveryOutlook?
}

enum RecoveryOutlook: Decodable, Equatable {
    case insufficient(scoredDays: Int, minDays: Int)
    case ok(Ready)

    struct Ready: Decodable, Equatable {
        let today: String
        let targetDate: String
        let todayStrain: Double?
        let strainBucket: String?
        let assumedSleep: String?
        let headline: Band
        let scenarios: [Scenario]
        let levers: [Lever]
        let scoredDays: Int
        let start: String
        let end: String
    }

    struct Band: Decodable, Equatable {
        let low: Int
        let high: Int
        let median: Int
        let n: Int
        /// "cell" | "sleep" | "strain" | "overall"
        let basis: String
        /// "low" | "medium" | "high"
        let confidence: String
    }

    struct Scenario: Decodable, Equatable, Identifiable {
        /// "short" | "fair" | "met"
        let sleep: String
        let label: String
        let band: Band
        var id: String { sleep }
    }

    struct Lever: Decodable, Equatable, Identifiable {
        let key: String
        let change: String
        let points: Int
        let n: Int
        var id: String { key }
    }

    private enum StatusKey: String, CodingKey { case status, scoredDays, minDays }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: StatusKey.self)
        switch try c.decode(String.self, forKey: .status) {
        case "insufficient":
            self = .insufficient(
                scoredDays: try c.decode(Int.self, forKey: .scoredDays),
                minDays: try c.decode(Int.self, forKey: .minDays))
        case "ok":
            self = .ok(try Ready(from: decoder))
        case let other:
            throw DecodingError.dataCorruptedError(
                forKey: .status, in: c, debugDescription: "Unknown outlook status \(other)")
        }
    }
}
