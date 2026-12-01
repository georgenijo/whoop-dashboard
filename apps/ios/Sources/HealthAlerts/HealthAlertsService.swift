import Foundation

final class HealthAlertsService {
    private let api: APIClient
    init(api: APIClient) { self.api = api }

    /// Nil when the server has the feature off (`HEALTH_ALERTS` unset → 404).
    func load() async throws -> HealthAlertsPayload? {
        do {
            let payload: HealthAlertsPayload = try await api.get("/api/ios/health-alerts")
            return payload
        } catch APIError.serverError(404) {
            return nil
        }
    }
}
