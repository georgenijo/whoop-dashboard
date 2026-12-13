import Foundation

final class StepsService {
    private let api: APIClient
    init(api: APIClient) { self.api = api }

    func load(range: DateRange, end: String? = nil, fromActivity: Bool = false) async throws -> StepsPayload {
        var query = range.query(end: end)
        if fromActivity { query.append(URLQueryItem(name: "source", value: "activity")) }
        return try await api.get(
            "/api/ios/steps",
            query: query
        )
    }
}
