import Foundation

final class TrainingLoadService {
    private let api: APIClient
    init(api: APIClient) { self.api = api }

    /// Fixed 12-week window; the server picks "today" in the user's zone.
    func load() async throws -> TrainingLoadPayload {
        try await api.get("/api/ios/load")
    }
}
