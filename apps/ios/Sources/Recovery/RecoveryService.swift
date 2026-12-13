import Foundation

final class RecoveryService {
    private let api: APIClient
    init(api: APIClient) { self.api = api }

    func load(range: DateRange, end: String? = nil) async throws -> RecoveryPayload {
        try await api.get(
            "/api/ios/recovery",
            query: range.query(end: end)
        )
    }
}
