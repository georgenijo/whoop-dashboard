import SwiftUI

struct DashboardView: View {
    var onOpenSettings: () -> Void = {}
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.api) private var api
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var phase: Phase = .loading
    @State private var lastFetched: Date?
    @State private var isLoading = false
    @State private var loads = DashboardLoadCoordinator()
    @State private var briefIsWriting = false
    @State private var refreshError: String?
    @State private var detail: KPITile.Href?
    /// The last analysis, shown from the quiet link under the capsule.
    @State private var analysis: DashboardPayload.AIInsight?
    /// The device's current instant, refreshed when the day changes or the app
    /// returns to the foreground, so today's workouts can't outlive midnight.
    @State private var now = Date()
    /// Whether Day detail is on (DAY_DETAIL=1); nil until the first probe.
    @State private var dayDetailAvailable: Bool?

    private static let staleInterval: TimeInterval = 300

    enum Phase {
        case loading
        case loaded(DashboardPayload)
        case error(String)
    }

    var body: some View {
        NavigationStack {
            content
            // The page title is drawn by the screen itself, in its own type.
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .background(Theme.Palette.canvas)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: onOpenSettings) {
                        Label("Settings", systemImage: "person.crop.circle")
                            .labelStyle(.iconOnly)
                            .frame(minWidth: 44, minHeight: 44)
                    }
                }
            }
            .refreshable { await load(showSpinner: false) }
            .sheet(item: $analysis) { insight in
                InsightFullSheet(insight: insight, historical: !insight.isCurrent)
            }
            .navigationDestination(item: $detail) { href in
                switch href {
                case .recovery: RecoveryView()
                case .sleep: SleepView()
                case .strain: StrainView()
                case .steps: StepsView()
                }
            }
        }
        .task { await load(showSpinner: true) }
        .task(id: pollKey) { await pollWhileWriting() }
        .onReceive(NotificationCenter.default.publisher(for: .coachDataDidSync)) { _ in
            Task { await load(showSpinner: false) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .coachFeatureFlagsDidChange)) { _ in
            Task { await load(showSpinner: false) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            now = Date()
            Task { await load(showSpinner: false) }
        }
        .onChange(of: scenePhase) { _, newPhase in
            guard newPhase == .active else { return }
            now = Date()
            guard !isLoading else { return }
            if briefIsWriting { Task { await load(showSpinner: false) }; return }
            if let last = lastFetched, Date().timeIntervalSince(last) < Self.staleInterval {
                return
            }
            Task { await load(showSpinner: false) }
        }
    }

    private var content: some View {
        // Read the viewport and fold in the same layout pass. A cached width
        // can briefly retain the open display's columns after the view shrinks.
        GeometryReader { viewport in
            let fold = FoldGeometry.measure(viewport)
            let pane = PaneGeometry.resolve(fold: fold, isRegular: sizeClass == .regular)
            Group {
                switch phase {
                case .loading:
                    screen(Self.placeholder, pane: pane, interactive: false)
                        .redacted(reason: .placeholder)
                        .allowsHitTesting(false)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Loading today")
                        .accessibilityAddTraits(.updatesFrequently)
                case .loaded(let payload):
                    screen(payload, pane: pane, interactive: true)
                case .error(let message):
                    errorView(message, pane: pane)
                }
            }
            .environment(\.foldGeometry, fold)
        }
        .ignoresSafeArea(.container, edges: .bottom)
    }

    private func screen(_ payload: DashboardPayload, pane: PaneGeometry, interactive: Bool) -> some View {
        let brief = TodayBriefContent(
            insight: payload.aiInsight, isFallback: payload.isFallback, isRefreshing: payload.insightRefreshing)
        let workouts = interactive
            ? TodayWorkoutsLogic.currentWorkouts(payload.today, now: now)
            : payload.today?.workouts
        let showsEarlier = interactive ? dayDetailAvailable == true : dayDetailAvailable != false
        return TodayScreen(
            facts: TodayFacts(payload: payload, now: now),
            trend: payload.recoveryTrend,
            workouts: workouts,
            earlierDay: showsEarlier ? TodayWorkoutsLogic.yesterdayKey(now: now) : nil,
            analysisTitle: Self.analysisTitle(payload.aiInsight),
            refreshFailed: interactive && refreshError != nil,
            now: now, pane: pane, interactive: interactive,
            onOpen: { detail = $0 },
            onReview: { NotificationCenter.default.post(name: .coachComposeRequested, object: brief.prompt) },
            onOpenAnalysis: { analysis = payload.aiInsight },
            onRetry: { Task { await load(showSpinner: false) } })
        .sensoryFeedback(.selection, trigger: detail)
    }

    /// "Today's analysis", or "Last analysis, Dec 3". Nil without a written analysis.
    static func analysisTitle(_ insight: DashboardPayload.AIInsight?, calendar: Calendar = .current,
                              locale: Locale = .current) -> String? {
        guard let insight, insight.text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false else { return nil }
        if insight.isCurrent { return "Today's analysis" }
        guard let date = InsightDate.parse(insight.createdAt) else { return "Last analysis" }
        return "Last analysis, \(TodayCopyContext(locale: locale, calendar: calendar).monthDay(date))"
    }

    private func errorView(_ message: String, pane: PaneGeometry) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            Text("Couldn't load today")
                .typeRole(.rowLabel)
                .foregroundStyle(Theme.Palette.ink)
            Text(message)
                .typeRole(.rowNote)
                .foregroundStyle(Theme.Palette.ink2)
                .fixedSize(horizontal: false, vertical: true)
            InkCapsule(title: "Retry") { Task { await load(showSpinner: true) } }
                .padding(.top, Theme.Spacing.xs)
        }
        .frame(width: pane.leftWidth, alignment: .leading)
        .padding(.leading, pane.leadingEdge)
        .padding(.top, pane.titleTop + 64)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @MainActor
    private func load(showSpinner: Bool, polling: Bool = false) async {
        let generation: Int
        if polling {
            guard let token = loads.beginPoll() else { return }
            generation = token
        } else {
            generation = loads.beginExplicit()
        }
        isLoading = true
        defer {
            if !polling { loads.endExplicit() }
            if loads.isCurrent(generation) { isLoading = false }
        }

        let hadLoadedData: Bool
        if case .loaded = phase { hadLoadedData = true } else { hadLoadedData = false }

        if showSpinner, !hadLoadedData {
            phase = .loading
        }

        let failure: String
        do {
            let payload = try await DashboardServiceV2(api: api).load(range: .d30)
            guard loads.isCurrent(generation) else { return }
            withAnimation(reduceMotion ? nil : .snappy) { phase = .loaded(payload) }
            briefIsWriting = TodayBriefContent(
                insight: payload.aiInsight, isFallback: payload.isFallback, isRefreshing: payload.insightRefreshing
            ).shouldPoll
            refreshError = nil
            lastFetched = Date()
            Task { await probeDayDetail(generation: generation) }
            return
        } catch where APIError.isCancellation(error) || Task.isCancelled {
            // Abandoned, not failed: keep whatever is on screen and say nothing.
            return
        } catch APIError.unauthorized {
            failure = "Your session expired. Sign in again."
        } catch APIError.network(let err) {
            failure = err.localizedDescription
        } catch APIError.serverError(let code) {
            failure = "The server returned an error (\(code))."
        } catch APIError.decode, APIError.badResponse {
            failure = "The server sent a response the app couldn't read."
        } catch {
            failure = "Something went wrong. Pull down or tap Retry."
        }
        guard loads.shouldSurfaceFailure(token: generation, polling: polling) else { return }
        if hadLoadedData {
            refreshError = failure
        } else {
            phase = .error(failure)
        }
    }

    private struct PollKey: Equatable {
        let active: Bool
        let writing: Bool
        let suspended: Bool
    }

    /// Polling is suspended while an explicit load is in flight and re-armed
    /// (a fresh schedule) when it settles, because the key changes both times.
    private var pollKey: PollKey {
        PollKey(active: scenePhase == .active, writing: briefIsWriting, suspended: loads.explicitInFlight > 0)
    }

    /// Bounded: at most four re-fetches at 6, 12, 24 and 48 seconds from arming,
    /// ending early once the brief is no longer being written. SwiftUI cancels
    /// this task when the key changes or the view goes away.
    @MainActor
    private func pollWhileWriting() async {
        let key = pollKey
        guard key.writing, key.active, !key.suspended else { return }
        var schedule = BriefPollSchedule()
        schedule.arm(at: Date())
        while let deadline = schedule.nextDeadline {
            let wait = deadline.timeIntervalSinceNow
            if wait > 0 {
                do { try await Task.sleep(for: .seconds(wait)) } catch { return }
            }
            if Task.isCancelled { return }
            schedule.recordAttempt()
            await load(showSpinner: false, polling: true)
            if Task.isCancelled || !briefIsWriting { return }
        }
    }

    /// A 404 (DAY_DETAIL off) hides the earlier-days row; any other failure
    /// leaves it as it was, as on Trends.
    @MainActor
    private func probeDayDetail(generation: Int) async {
        do {
            let available = try await DayDetailService(api: api).probe() != nil
            guard loads.isCurrent(generation) else { return }
            dayDetailAvailable = available
        } catch {}
    }

    private static let placeholder: DashboardPayload = {
        let tile = { (key: KPITile.Key, label: String, value: Double, unit: String) in
            KPITile(key: key, label: label, value: value, unit: unit, precision: 0,
                    delta: .init(label: "↑ 0 vs yesterday", dir: .flat), href: nil, colorHex: "#6b6b74")
        }
        let trend = (0..<30).map { i in
            TrendPoint(date: ChartDate.key(Date().addingTimeInterval(Double(i - 29) * 86_400)),
                       raw: 60, ma7: 60, ma30: nil)
        }
        return DashboardPayload(
            dataDate: nil,
            isFallback: false,
            recoveryHero: .init(score: nil, hrvMs: nil, rhrBpm: nil, updatedAt: nil),
            aiInsight: .init(
                text: "## Key Findings\n- Placeholder finding text that fills a line\n## Action Items\n- First placeholder action item\n- Second placeholder action",
                createdAt: nil,
                isStale: false
            ),
            kpi: [
                tile(.hrv, "HRV", 50, "ms"), tile(.rhr, "RHR", 55, "bpm"), tile(.sleep, "Sleep", 7, "h"),
                tile(.strain, "Strain", 10, ""), tile(.steps, "Steps", 8000, ""), tile(.spo2, "SpO2", 96, "%")
            ],
            prs: .init(bestHrv: nil, lowestRhr: nil, recoveryStreak: nil, sleepPerfStreak: nil, loggingStreak: nil),
            recoveryTrend: trend,
            today: .init(date: ChartDate.key(Date()), workouts: [
                .init(id: "placeholder", sport: "Running", startTimeIso: nil, durationSec: 1800,
                      distanceM: nil, avgHr: 140, maxHr: nil, strain: 8.0)
            ]),
            brief: .init(
                sleepNeedHours: 8, hrvAvg30d: 50, rhrAvg30d: 55,
                yesterday: .init(date: ChartDate.key(Date().addingTimeInterval(-86_400)), strain: 10, steps: 8000),
                stepsToday: 2000)
        )
    }()
}

#Preview {
    DashboardView()
}

extension DashboardPayload.AIInsight: Identifiable {
    var id: String { createdAt ?? text ?? "analysis" }
}
