import Foundation

final class DayDetailService {
    private let api: APIClient
    init(api: APIClient) { self.api = api }

    /// `date` nil = today in the user's timezone (resolved server-side).
    func load(date: String?) async throws -> DayDetailPayload {
        try await api.get(
            "/api/ios/day",
            query: date.map { [URLQueryItem(name: "date", value: $0)] }
        )
    }

    /// Today's payload, or nil when the server reports the feature off
    /// (404 while `DAY_DETAIL` is unset). Any other failure throws, so a
    /// flaky refresh doesn't hide an entry point that was already showing.
    func probe() async throws -> DayDetailPayload? {
        do {
            return try await load(date: nil)
        } catch {
            if Self.isFeatureOff(error) { return nil }
            throw error
        }
    }

    static func isFeatureOff(_ error: Error) -> Bool {
        if case APIError.serverError(404) = error { return true }
        return false
    }
}
