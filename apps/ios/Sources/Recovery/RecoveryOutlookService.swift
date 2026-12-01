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
