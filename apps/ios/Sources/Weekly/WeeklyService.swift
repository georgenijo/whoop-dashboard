import Foundation

final class WeeklyService {
    private let api: APIClient
    init(api: APIClient) { self.api = api }

    /// `nil` when the server has the Weekly Review turned off (404, the same
    /// gate as the web `/weekly` page). Other failures throw.
    func load() async throws -> WeeklyPayload? {
        do {
            return try await api.get("/api/ios/weekly")
        } catch APIError.serverError(404) {
            return nil
        }
    }
}
