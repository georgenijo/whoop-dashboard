import Foundation

final class DataHealthService {
    private let api: APIClient
    init(api: APIClient) { self.api = api }

    /// The server picks "today" in the user's zone; `window` is 30 or 90 days
    /// (anything else falls back to the server default). 404 = feature off.
    func load(window: Int) async throws -> DataHealthPayload {
        try await api.get(
            "/api/ios/data-health",
            query: [URLQueryItem(name: "window", value: String(window))]
        )
    }
}
