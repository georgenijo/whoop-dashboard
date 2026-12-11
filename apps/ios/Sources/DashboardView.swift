import SwiftUI

struct DashboardView: View {
    /// Settings is a page pushed onto this tab's stack while the root says so
    /// (the account button, ⌘, and a Whoop reconnect push).
    var showsSettings: Binding<Bool> = .constant(false)
    var onSignOut: () -> Void = {}
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.api) private var api
    @Environment(\.scenePhase) private var scenePhase
    @State private var phase: Phase = .loading
    @State private var lastFetched: Date?
    @State private var isLoading = false
    @State private var loads = DashboardLoadCoordinator()
    @State private var briefIsWriting = false
    @State private var refreshError: LoadFailure?
    @State private var detail: MetricKind?
    /// The last analysis, shown from the quiet link under the capsule.
    @State private var analysis: DashboardPayload.AIInsight?
    /// The device's current instant, refreshed when the day changes or the app
    /// returns to the foreground, so today's workouts can't outlive midnight.
    @State private var now = Date()
    /// The devices, when Multiple devices is on (the route 404s otherwise, and
    /// this stays nil, so Today is exactly as before).
    @State private var devices: ConnectedDevices?
    @State private var showsDeviceOnboarding = false
    /// Today's Fuel row; nil until it loads, and left out if it never does.
    @State private var fuel: FuelDay?
    @State private var showsFuel = false
    /// Coach Lab: the month of sleep and strain behind recovery on the ground.
    /// Nil in Coach, and until it loads.
    @State private var range: TodayRangeData?
    /// The first try for the range has ended (or taken too long): until then
    /// Coach Lab holds the ground back, so it draws in once.
    @State private var rangeSettled = false

    private static let staleInterval: TimeInterval = 300

    enum Phase {
        case loading
        case loaded(DashboardPayload)
        case error(LoadFailure)
    }

    var body: some View {
        NavigationStack {
            content
            // The page title is drawn by the screen itself, in its own type.
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            // So the first page pushed from this tab already knows where the bars are.
            .measuresPageBars()
            .background(Theme.Palette.canvas)
            .tabActions { showsSettings.wrappedValue = true }
            .trackScreen("today", tab: "today")
            .refreshable { await load(showSpinner: false) }
            .sheet(item: $analysis) { insight in
                InsightFullSheet(insight: insight, historical: !insight.isCurrent)
            }
            .settingsDestination(isPresented: showsSettings, tab: "today", onSignOut: onSignOut)
            .navigationDestination(item: $detail) { href in
                MetricHistoryView(kind: href)
            }
            .navigationDestination(isPresented: $showsFuel) {
                FuelView()
            }
        }
        .task { await loadIfNeeded() }
        .task(id: pollKey) { await pollWhileWriting() }
        .onReceive(NotificationCenter.default.publisher(for: .coachDataDidSync)) { _ in
            Task { await load(showSpinner: false) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .coachDevicesDidChange)) { _ in
            Task { await load(showSpinner: false) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .coachFuelDidChange)) { _ in
            Task { await loadFuel() }
        }
        .fullScreenCover(isPresented: $showsDeviceOnboarding) {
            DeviceOnboardingView {
                showsDeviceOnboarding = false
                NotificationCenter.default.post(name: .coachDevicesDidChange, object: nil)
            }
            .environment(\.api, api)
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
        PaneReader { pane in
            Group {
                switch phase {
                case .loading:
                    // The page as it will stand, with every figure a quiet dash:
                    // no skeleton bars, and nothing pulses or loops.
                    TodayScreen(facts: TodayFacts(), trend: [], workouts: nil, analysisTitle: nil,
                                loading: true, now: now, pane: pane, interactive: false)
                        .allowsHitTesting(false)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Loading today")
                        .accessibilityAddTraits(.updatesFrequently)
                case .loaded(let payload):
                    if DevicesPresentation.needsSetupPrompt(devices) {
                        setupPrompt(pane: pane)
                    } else {
                        screen(payload, pane: pane, interactive: true)
                    }
                case .error(let failure):
                    LoadFailurePage(title: "Today", subtitle: TodayScreen.dateText(now), failure: failure,
                                    subject: "today’s readings", pane: pane) {
                        // No spinner: the failure stays up, its button busy, until this returns.
                        await load(showSpinner: false)
                    }
                }
            }
        }
    }

    private func screen(_ payload: DashboardPayload, pane: PaneGeometry, interactive: Bool) -> some View {
        let brief = TodayBriefContent(
            insight: payload.aiInsight, isFallback: payload.isFallback, isRefreshing: payload.insightRefreshing)
        let workouts = interactive
            ? TodayWorkoutsLogic.currentWorkouts(payload.today, now: now)
            : payload.today?.workouts
        var facts = TodayFacts(payload: payload, now: now)
        facts.vitalsHero = devices != nil
        if devices?.mainDevice == ConnectedDevice.garminID {
            // Coach calculates a Garmin's recovery score as it does an Apple
            // Watch's; until it has a baseline the hero leads with HRV or RHR.
            facts.vitalsNote = "Coach’s recovery score appears after a few days of Garmin data."
        }
        return TodayScreen(
            facts: facts,
            trend: payload.recoveryTrend,
            workouts: workouts,
            analysisTitle: Self.analysisTitle(payload.aiInsight),
            analysisShortTitle: Self.analysisTitle(payload.aiInsight, short: true),
            refreshFailure: interactive ? refreshError : nil,
            now: now, pane: pane, interactive: interactive,
            fuel: fuel,
            range: range,
            holdsGround: interactive && TodayLandform.rangeIsOn() && !rangeSettled,
            onOpen: { detail = $0 },
            onOpenFuel: { showsFuel = true },
            // The button says Review, so the question is asked on the tap.
            onReview: {
                NotificationCenter.default.post(name: .coachComposeRequested, object: brief.prompt,
                                                userInfo: CoachComposeRequest.sendsOnOpen)
            },
            onOpenAnalysis: { analysis = payload.aiInsight },
            onRetry: { Task { await load(showSpinner: false) } })
        .sensoryFeedback(.selection, trigger: detail)
    }

    /// "Today's analysis", or "Last analysis, Dec 3". Nil without a written analysis.
    /// `short` is the form for a line too tight for the date: "Analysis" or "Last analysis".
    static func analysisTitle(_ insight: DashboardPayload.AIInsight?, short: Bool = false, calendar: Calendar = .current,
                              locale: Locale = .current) -> String? {
        guard let insight, insight.text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false else { return nil }
        if short { return insight.isCurrent ? "Analysis" : "Last analysis" }
        if insight.isCurrent { return "Today’s analysis" }
        guard let date = InsightDate.parse(insight.createdAt) else { return "Last analysis" }
        return "Last analysis, \(TodayCopyContext(locale: locale, calendar: calendar).monthDay(date))"
    }

    /// Multiple devices is on and there is no main device: Today has nothing to
    /// show yet, so it says so and offers the one next step.
    private func setupPrompt(pane: PaneGeometry) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            Text("Today")
                .typeRole(.pageTitle)
                .foregroundStyle(Theme.Palette.ink)
                .accessibilityAddTraits(.isHeader)
            Text("Choose your main device")
                .typeRole(.rowLabel)
                .foregroundStyle(Theme.Palette.ink)
                .padding(.top, Theme.Spacing.lg)
            Text("Your main device supplies your sleep, recovery, HRV and resting heart rate. Connect Whoop, Garmin or Apple Health to fill this page.")
                .typeRole(.rowNote)
                .foregroundStyle(Theme.Palette.ink2)
                .fixedSize(horizontal: false, vertical: true)
            InkCapsule(title: "Choose your device") { showsDeviceOnboarding = true }
                .padding(.top, Theme.Spacing.xs)
                .accessibilityIdentifier("today-choose-device")
        }
        .frame(width: pane.leftWidth, alignment: .leading)
        .padding(.leading, pane.leadingEdge)
        .padding(.top, pane.titleTop)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityIdentifier("today-setup-prompt")
    }

    /// The tab's task restarts every time the tab comes back, and a tab switch
    /// cancels it. Reload only when there is nothing to show yet (the first
    /// load never finished) or what is shown has gone stale; otherwise a fast
    /// switch would refetch and rebuild the whole page each time.
    @MainActor
    private func loadIfNeeded() async {
        if case .loaded = phase, let last = lastFetched, Date().timeIntervalSince(last) < Self.staleInterval {
            return
        }
        await load(showSpinner: true)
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

        let failure: LoadFailure
        do {
            let payload = try await DashboardServiceV2(api: api).load(range: .d30)
            guard loads.isCurrent(generation) else { return }
            withAnimation(reduceMotion ? nil : .snappy) { phase = .loaded(payload) }
            briefIsWriting = TodayBriefContent(
                insight: payload.aiInsight, isFallback: payload.isFallback, isRefreshing: payload.insightRefreshing
            ).shouldPoll
            refreshError = nil
            lastFetched = Date()
            Task { await probeDevices(generation: generation) }
            Task { await loadFuel() }
            if TodayLandform.rangeIsOn() {
                Task { await loadRange() }
                Task { await settleRange(after: Self.rangeWait) }
            }
            return
        } catch where APIError.isCancellation(error) || Task.isCancelled {
            // Abandoned, not failed: keep whatever is on screen and say nothing.
            return
        } catch {
            failure = LoadFailure(error, canBeMissing: false)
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

    /// Today's Fuel summary. A failure keeps the row as it was (or leaves it
    /// out): Today never waits on it or says it failed.
    @MainActor
    private func loadFuel() async {
        do {
            fuel = try await FuelService(api: api).day(summary: true)
        } catch {}
    }

    /// How long Coach Lab holds the ground back for the range before drawing
    /// what it has.
    private static let rangeWait: Duration = .seconds(2)

    /// Coach Lab only: the same 30 days of sleep and strain the Sleep and
    /// Strain pages read, for the ridges behind recovery. A failure keeps the
    /// range as it was (or the one recovery landform): Today never waits long
    /// on it or says it failed.
    @MainActor
    private func loadRange() async {
        async let sleep: SleepPayload? = try? SleepService(api: api).load(range: .d30)
        async let strain: StrainPayload? = try? StrainService(api: api).load(range: .d30)
        let (nights, days) = await (sleep, strain)
        if nights != nil || days != nil {
            range = TodayRangeData(sleep: nights?.durationTrend ?? range?.sleep ?? [],
                                   strain: days?.strainTrend ?? range?.strain ?? [])
        }
        rangeSettled = true
    }

    @MainActor
    private func settleRange(after wait: Duration) async {
        guard !rangeSettled else { return }
        try? await Task.sleep(for: wait)
        rangeSettled = true
    }

    /// A 404 (Multiple devices off) clears the setup prompt and the vitals
    /// hero; any other failure leaves them as they were.
    @MainActor
    private func probeDevices(generation: Int) async {
        do {
            let loaded = try await DevicesService(api: api).load()
            guard loads.isCurrent(generation) else { return }
            devices = loaded
        } catch {}
    }

}

#Preview {
    DashboardView()
}

extension DashboardPayload.AIInsight: Identifiable {
    var id: String { createdAt ?? text ?? "analysis" }
}
