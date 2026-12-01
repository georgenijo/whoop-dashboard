import Foundation

final class HealthReportService {
    /// The web report's `?days=` allowlist and default.
    static let dayOptions = [7, 30, 90]
    static let defaultDays = 30
    /// Seconds between availability probes after an unknown answer.
    static let probeRetryDelays: [Double] = [5, 15, 30, 60, 120]

    private let api: APIClient
    init(api: APIClient) { self.api = api }

    func load(days: Int) async throws -> HealthReportPayload {
        try await api.get(
            "/api/ios/health-report",
            query: [URLQueryItem(name: "days", value: String(days))]
        )
    }

    /// Whether the server has the report on: true on 200, false on 404 (the
    /// route 404s before auth or any DB read when HEALTH_REPORT is off), nil
    /// when the probe failed for any other reason and the answer is unknown.
    func availability() async -> Bool? {
        do {
            _ = try await load(days: Self.dayOptions[0])
            return true
        } catch {
            return Self.availability(after: error)
        }
    }

    static func availability(after error: Error) -> Bool? {
        if case APIError.serverError(404) = error { return false }
        return nil
    }
}
