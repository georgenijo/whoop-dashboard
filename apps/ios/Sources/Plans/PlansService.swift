import Foundation

final class PlansService {
    private let api: APIClient
    init(api: APIClient) { self.api = api }

    /// The plans are the page; yesterday's load and the running log only
    /// sharpen the guidance and the empty state, so their failure is not one.
    func load(now: Date = Date()) async throws -> PlansResult {
        async let dashboard = loadFacts(now: now)
        async let activity = loadBuildContext()
        let response: PlansResponse = try await api.get("/api/plans")
        return PlansResult(plans: response.plans, recovery: response.recovery,
                           facts: await dashboard, buildOn: await activity)
    }

    private func loadFacts(now: Date) async -> TodayFacts? {
        guard let payload = try? await DashboardServiceV2(api: api).load(range: .d30) else { return nil }
        return TodayFacts(payload: payload, now: now)
    }

    private func loadBuildContext() async -> PlanBuildContext? {
        try? await api.get("/api/ios/activity")
    }
}

struct PlansResult {
    let plans: [WorkoutPlan]
    let recovery: PlanRecovery?
    var facts: TodayFacts?
    var buildOn: PlanBuildContext?
}
