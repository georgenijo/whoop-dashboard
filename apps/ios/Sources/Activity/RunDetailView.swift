import SwiftUI

/// The page of one workout: loads it, then draws `RunDetailScreen`. Opened
/// from the log, from Today's workouts and from a day's detail.
struct RunDetailView: View {
    let id: String
    /// The Activity tab's store, when opened from the log; the page then reuses
    /// its unit and records instead of asking again.
    var store: ActivityStore?

    @Environment(\.api) private var api
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var phase: Phase = .loading

    enum Phase {
        case loading
        case loaded(RunDetailModel)
        case failed(String)
    }

    var body: some View {
        GeometryReader { viewport in
            let fold = FoldGeometry.measure(viewport)
            let pane = PaneGeometry.resolve(fold: fold, isRegular: sizeClass == .regular)
            Group {
                switch phase {
                case .loading:
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .accessibilityLabel("Loading workout")
                case .loaded(let model):
                    RunDetailScreen(model: model, pane: pane) {
                        NotificationCenter.default.post(name: .coachComposeRequested, object: model.coachPrompt)
                    }
                case .failed(let message):
                    VStack(alignment: .leading, spacing: 8) {
                        Text(message).typeRole(.rowNote).foregroundStyle(Theme.Palette.ink2)
                        InkLink(title: "Retry") { Task { await load(force: true) } }
                    }
                    .padding(.leading, pane.leadingEdge)
                    .padding(.top, 96)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
            .environment(\.foldGeometry, fold)
        }
        .background(Theme.Palette.canvas)
        .ignoresSafeArea(.container, edges: .bottom)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .trackScreen("activity.run")
        .task { await load(force: false) }
    }

    private static func fetchActivity(api: APIClient, needed: Bool) async -> ActivityPayload? {
        needed ? (try? await ActivityService(api: api).load(weeks: 12)) : nil
    }

    private static func fetchUnit(api: APIClient, needed: Bool) async -> String? {
        needed ? await ActivityService(api: api).distanceUnitSetting() : nil
    }

    @MainActor
    private func load(force: Bool) async {
        if !force, case .loaded = phase { return }
        phase = .loading
        let api = api
        let store = store
        async let detail = WorkoutDetailService(api: api).load(id: id)
        // Everything but the workout is optional: a miss only drops a sentence.
        async let strain = try? StrainService(api: api).load(range: .d90)
        // Twelve weeks, for the ground of a session with no heart-rate series.
        async let activity = Self.fetchActivity(api: api, needed: true)
        async let unitSetting = Self.fetchUnit(api: api, needed: store == nil)
        do {
            let workout = try await detail
            let strainPayload = await strain
            let saved = await unitSetting
            let units = store?.units ?? ActivityUnits(serverValue: saved)
            let page = await activity
            let records = store?.records ?? page?.records
            let todayKey = store?.today ?? page?.today
            let dayStrain = strainPayload?.strainTrend.first { $0.date == workout.date }?.raw
            let context = RunDetailBuilder.Context(
                units: units, locale: .current, records: records, today: todayKey.flatMap(CalendarDay.init(key:)),
                weeks: page?.weeks ?? store?.weeks ?? [], runDistanceByWeek: page?.runDistanceByWeek ?? store?.runDistanceByWeek ?? [],
                dayStrain: dayStrain)
            phase = .loaded(RunDetailBuilder.build(workout, context: context))
        } catch APIError.unauthorized {
            phase = .failed("Session expired. Sign in again.")
        } catch APIError.serverError(let code) {
            phase = .failed(code == 404 ? "Workout not found." : "Server error (\(code))")
        } catch APIError.network(let err) {
            phase = .failed("Network error: \(err.localizedDescription)")
        } catch {
            guard !Task.isCancelled else { return }
            phase = .failed("Could not load")
        }
    }
}
