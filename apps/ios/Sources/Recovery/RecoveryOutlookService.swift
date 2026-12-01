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

/// How a fetch result changes the outlook on screen.
enum RecoveryOutlookUpdate {
    enum Result: Equatable {
        /// The server has the feature off.
        case disabled
        case loaded(RecoveryOutlook)
        /// Network or server error, including an older server without the route.
        case failed
    }

    /// Flag off always hides the card. A failed fetch keeps the last outlook
    /// unless it was computed on an earlier day, when its "tomorrow" is wrong.
    static func next(current: RecoveryOutlook?, result: Result, today: String) -> RecoveryOutlook? {
        switch result {
        case .disabled: return nil
        case .loaded(let outlook): return outlook
        case .failed: return current.flatMap { isStale($0, today: today) ? nil : $0 }
        }
    }

    /// True when a ready outlook was computed for a date before `today`.
    static func isStale(_ outlook: RecoveryOutlook, today: String) -> Bool {
        guard case .ok(let ready) = outlook else { return false }
        return ready.today < today
    }
}
