import Foundation

final class YearReviewService {
    private let api: APIClient
    init(api: APIClient) { self.api = api }

    /// `year` nil asks for the server's current year in the user's timezone.
    /// Throws `APIError.serverError(404)` while `YEAR_REVIEW` is off.
    func load(year: Int?) async throws -> YearReviewPayload {
        try await api.get(
            "/api/ios/year",
            query: year.map { [URLQueryItem(name: "y", value: String($0))] }
        )
    }

    /// True for the server's "feature off" answer, as opposed to a failure.
    static func isDisabled(_ error: Error) -> Bool {
        if case APIError.serverError(404) = error { return true }
        return false
    }
}
