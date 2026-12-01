import Foundation

final class RecoveryOutlookService {
    private let api: APIClient
    init(api: APIClient) { self.api = api }

    /// The outlook to show, or nil when the server has the feature off.
    /// Independent of the range picker: the server always uses its fixed lookback.
    func load() async throws -> RecoveryOutlook? {
        let payload: RecoveryOutlookPayload = try await api.get("/api/ios/recovery/outlook")
        return payload.enabled ? payload.outlook : nil
    }
}

/// The outlook on screen and how fetch results change it. Requests may
/// overlap (range change, refresh, foreground, day change), so each carries
/// the generation `begin()` gave it:
/// - a server answer (feature off, or an outlook) commits when it is newer
///   than the last committed answer, even if a later request is still out;
/// - a failure never restores or keeps an answer the server has replaced; it
///   only expires an outlook computed on an earlier day, whose "tomorrow" is
///   now wrong. A failure older than the last committed answer is ignored, and
///   an expiry counts as committed, so a response from a request that began
///   before it cannot bring the stale outlook back.
struct RecoveryOutlookUpdate: Equatable {
    enum Result: Equatable {
        /// The server has the feature off.
        case disabled
        case loaded(RecoveryOutlook)
        /// Network or server error, including an older server without the route.
        case failed
    }

    private(set) var outlook: RecoveryOutlook?
    private var issued = 0
    private var committed = 0

    mutating func begin() -> Int {
        issued += 1
        return issued
    }

    mutating func apply(_ result: Result, generation: Int, today: String) {
        switch result {
        case .failed:
            guard generation > committed, let outlook, Self.isStale(outlook, today: today) else { return }
            committed = generation
            self.outlook = nil
        case .disabled, .loaded:
            guard generation > committed else { return }
            committed = generation
            if case .loaded(let fresh) = result { outlook = fresh } else { outlook = nil }
        }
    }

    /// True when a ready outlook was computed for a date before `today`.
    static func isStale(_ outlook: RecoveryOutlook, today: String) -> Bool {
        guard case .ok(let ready) = outlook else { return false }
        return ready.today < today
    }
}
