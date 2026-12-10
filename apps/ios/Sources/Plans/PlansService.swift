import Foundation

final class PlansService {
    private let api: APIClient
    init(api: APIClient) { self.api = api }

    /// The plans are the page; yesterday's load and the running log only
    /// sharpen the guidance and the empty state, so their failure is not one.
    func load(now: Date = Date()) async throws -> PlansResult {
        async let dashboard = loadFacts(now: now)
        async let activity = loadBuildContext()
        async let upcoming = loadScheduled()
        let response: PlansResponse = try await api.get("/api/plans")
        return PlansResult(plans: response.plans, recovery: response.recovery,
                           facts: await dashboard, buildOn: await activity, scheduled: await upcoming)
    }

    /// The Garmin workouts Coach scheduled; none when the read fails, so Plans
    /// never waits on Garmin or says it failed.
    private func loadScheduled() async -> [GarminScheduledWorkout] {
        (try? await GarminConnectService(api: api).upcoming()) ?? []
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
    /// Workouts Coach scheduled on Garmin, today through the next four weeks.
    var scheduled: [GarminScheduledWorkout] = []
}
