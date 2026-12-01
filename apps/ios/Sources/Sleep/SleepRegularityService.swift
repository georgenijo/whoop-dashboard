import Foundation

final class SleepRegularityService {
    private let api: APIClient
    init(api: APIClient) { self.api = api }

    /// `nil` when the server reports the feature off (`SLEEP_REGULARITY`
    /// unset → 404), so callers hide the screen instead of showing an error.
    func load(window: Int) async throws -> SleepRegularityPayload? {
        do {
            return try await api.get(
                "/api/ios/sleep/regularity",
                query: [URLQueryItem(name: "window", value: String(window))]
            )
        } catch APIError.serverError(404) {
            return nil
        }
    }
}
