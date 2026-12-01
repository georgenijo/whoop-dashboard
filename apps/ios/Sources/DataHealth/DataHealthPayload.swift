import Foundation

/// `/api/ios/data-health`: the web `/data-health` page's `buildDataHealth`
/// summary as-is (its own camelCase keys), plus the user's timezone and the
/// windows the server accepts.
struct DataHealthPayload: Decodable, Equatable {
    let today: String
    let window: Int
    let windows: [Int]
    let tz: String
    let start: String
    let dates: [String]
    let metrics: [Metric]
    /// Coverage across recovery, sleep and strain (the three daily pillars).
    let overallPct: Int?
    let warnings: [Warning]
    let warningTotal: Int
    let sync: [SyncSource]
    /// Newest date with any recovery, sleep or strain row.
    let latestDataDate: String?
    let requirements: [Requirement]

    struct Day: Decodable, Equatable, Hashable {
        let date: String
        /// "present" | "missing" | "pending" | "idle"
        let state: String
    }

    struct Gap: Decodable, Equatable {
        let start: String
        let end: String
        let days: Int
    }

    struct Metric: Decodable, Equatable, Identifiable {
        let key: String
        let label: String
        /// "Recovery" | "Sleep" | "Strain"
        let group: String
        /// "daily" should exist every day; "activity" only on active days.
        let kind: String
        let days: [Day]
        let present: Int
        let expected: Int
        let pct: Int?
        let missing: Int
        let longestGap: Gap?
        let gapCount: Int
        let lastDate: String?
        /// complete | good | patchy | poor | none | not-recorded | activity
        let status: String
        let affects: String

        var id: String { key }
        var isActivity: Bool { kind == "activity" }
        var isNotRecorded: Bool { status == "not-recorded" }
    }

    struct Warning: Decodable, Equatable {
        /// "duplicate-sleep" | "overlap"
        let kind: String
        let date: String
        let title: String
        let detail: String
    }

    struct SyncSource: Decodable, Equatable, Identifiable {
        let source: String
        let label: String
        let lastOkAt: String?
        let lastErrorAt: String?
        /// Error message of the newest attempt, when that attempt failed.
        let failing: String?

        var id: String { source }
    }

    struct Requirement: Decodable, Equatable, Identifiable {
        let key: String
        let feature: String
        let need: Int
        let have: Int
        let lookbackDays: Int
        let met: Bool
        let explanation: String

        var id: String { key }
    }
}
