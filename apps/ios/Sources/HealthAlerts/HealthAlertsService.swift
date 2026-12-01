import Foundation

final class HealthAlertsService {
    private let api: APIClient
    init(api: APIClient) { self.api = api }

    /// Nil when the server has the feature off (`HEALTH_ALERTS` unset → 404).
    func load() async throws -> HealthAlertsPayload? {
        do {
            // Off is the production default; a 404 is expected, not logged.
            let payload: HealthAlertsPayload = try await api.get("/api/ios/health-alerts", quietStatuses: [404])
            return payload
        } catch APIError.serverError(404) {
            return nil
        }
    }
}
