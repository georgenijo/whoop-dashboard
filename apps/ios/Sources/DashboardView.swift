import SwiftUI

/// Non-UI bookkeeping for `DashboardView`: mutating these never invalidates
/// SwiftUI's view tree (preventing redundant `TodayScreen` + `Landform` rebuilds
/// during pull-to-refresh and day stepping).
@MainActor
private final class DashboardRuntime {
    var lastFetched: Date?
    var isLoading = false
    var loads = DashboardLoadCoordinator()
    var stepTask: Task<Void, Never>?
    var dayLoading: Set<String> = []
    /// Background-prefetched past days kept out of `@State` so prefetch completion
    /// never triggers a SwiftUI body rebuild or animation on the currently visible day.
    var prefetched: [String: DayEntry] = [:]
}

struct DashboardView: View {
    /// Settings is a page pushed onto this tab's stack while the root says so
    /// (the account button, ⌘, and a Whoop reconnect push).
    var showsSettings: Binding<Bool> = .constant(false)
    var onSignOut: () -> Void = {}
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.api) private var api
    @Environment(\.scenePhase) private var scenePhase
    @State private var phase: Phase = .loading
    @State private var runtime = DashboardRuntime()
    @State private var explicitInFlight = 0
    @State private var briefIsWriting = false
    @State private var refreshError: LoadFailure?
    @State private var detail: MetricDestination?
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
    /// The month of sleep and strain behind recovery on the ground. Nil until
    /// it loads, or when both requests fail.
    @State private var range: TodayRangeData?
    /// The first try for the range has ended (or taken too long): until then
    /// Today holds the ground back, so it draws in once.
    @State private var rangeSettled = false

    /// The day Fuel opens on: the one Today was showing when Calories was tapped.
    @State private var fuelStart: CalendarDay?

    // MARK: Past days

    /// The day on screen; nil is today, and stays today when midnight passes.
    @State private var selectedDay: CalendarDay?
    /// Where the buttons and the swipe have sent the page. `selectedDay`
    /// follows a frame later, so the content leaving already knows which way
    /// it is going.
    @State private var wantedDay: CalendarDay?
    /// Which way the last step went: -1 back, +1 forward.
    @State private var travel = 0
    /// Past days already fetched, by `yyyy-MM-dd`; kept for the life of the page.
    @State private var entries: [String: DayEntry] = [:]
    @State private var dayFailures: [String: LoadFailure] = [:]
    /// Every day with a recovery score: the calendar, and where the first day is.
    @State private var dayCalendar: DayCalendarPayload?
    @State private var showsPicker = false
    /// The ground of the last older day shown, held while the next one loads.
    @State private var heldGround: GroundBasis?

    private static let staleInterval: TimeInterval = 300

    /// What the ground draws for the day on screen.
    struct GroundBasis: Equatable {
        var trend: [TrendPoint]
        /// The window's last day; nil is today.
        var end: Date?
        var average: Double?
        /// The day's place in the window; nil keeps the dot on the last reading.
        var mark: Int?
    }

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
            .tabActions(openSettings: { showsSettings.wrappedValue = true }) {
                if PageBars.shared.onSideRail, case .loaded = phase, !DevicesPresentation.needsSetupPrompt(devices) {
                    DayButtons(navigation: todayDays(past: nil).navigation)
                }
            }
            .trackScreen("today", tab: "today")
            .refreshable { await refresh() }
            .sheet(item: $analysis) { insight in
                InsightFullSheet(insight: insight, historical: !insight.isCurrent)
            }
            .sheet(isPresented: $showsPicker) {
                DayPickerSheet(calendar: dayCalendar, selected: wantedDay, today: today,
                               onPick: { go(to: $0) }, onToday: { go(to: today) })
                    .task { if dayCalendar == nil { await loadCalendar() } }
            }
            .settingsDestination(isPresented: showsSettings, tab: "today", onSignOut: onSignOut)
            .navigationDestination(item: $detail) { href in
                MetricHistoryView(kind: href.kind, initialDay: href.day)
            }
            .navigationDestination(isPresented: $showsFuel) {
                FuelView(day: fuelStart)
            }
        }
        .task { await loadIfNeeded() }
        .task(id: pollKey) { await pollWhileWriting() }
        .onReceive(NotificationCenter.default.publisher(for: .coachDataDidSync)) { _ in
            Task { await load(showSpinner: false) }
            Task { await reloadSelectedDay() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .coachDevicesDidChange)) { _ in
            Task { await load(showSpinner: false) }
            Task { await reloadSelectedDay() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .coachFuelDidChange)) { _ in
            Task { await loadFuel() }
            Task { await reloadSelectedDay() }
        }
        .fullScreenCover(isPresented: $showsDeviceOnboarding) {
            DeviceOnboardingView {
                showsDeviceOnboarding = false
                NotificationCenter.default.post(name: .coachDevicesDidChange, object: nil)
            }
            .environment(\.api, api)
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            // Today stays today, and a past day stays on its date: only what
            // they are called ("Yesterday" becomes "Sunday") follows the clock.
            now = Date()
            Task { await load(showSpinner: false) }
            Task { await loadCalendar() }
        }
        .onChange(of: scenePhase) { _, newPhase in
            guard newPhase == .active else { return }
            now = Date()
            Task { await reloadSelectedDay(ifStale: true) }
            guard !runtime.isLoading else { return }
            if briefIsWriting { Task { await load(showSpinner: false) }; return }
            if let last = runtime.lastFetched, Date().timeIntervalSince(last) < Self.staleInterval {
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
                    } else if let day = selectedDay, entries[day.key] == nil, runtime.prefetched[day.key] == nil,
                              let failure = dayFailures[day.key] {
                        dayFailurePage(day, failure: failure, pane: pane)
                    } else {
                        // One screen for today and every other day, so the ground stays mounted.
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
        let todayAverage = facts.recoveryAverage
        let past = selectedDay.map { pastDay($0, today: payload, todayAverage: todayAverage) }
        return TodayScreen(
            facts: past?.facts ?? facts,
            trend: past?.ground.trend ?? payload.recoveryTrend,
            workouts: past?.workouts ?? workouts,
            analysisTitle: Self.analysisTitle(payload.aiInsight),
            analysisShortTitle: Self.analysisTitle(payload.aiInsight, short: true),
            refreshFailure: interactive ? refreshError : nil,
            loading: past?.loading ?? false,
            now: now, pane: pane, interactive: interactive && !(past?.loading ?? false),
            fuel: past != nil ? past?.fuel : fuel,
            range: range,
            holdsGround: interactive && !rangeSettled,
            days: todayDays(past: past),
            onOpen: { kind in
                let reading = facts.readingDay(for: kind, sleepDate: payload.sleepDate)
                // Current readings follow the account day across midnight.
                let historical = reading?.key == payload.today?.date ? nil : reading
                detail = MetricDestination(kind: kind, day: selectedDay ?? historical)
            },
            onOpenFuel: { fuelStart = selectedDay; showsFuel = true },
            // The button says Review, so the question is asked on the tap.
            onReview: {
                NotificationCenter.default.post(name: .coachComposeRequested,
                                                object: selectedDay.map { TodayCopy.pastDayPrompt($0, today: today) } ?? brief.prompt,
                                                userInfo: CoachComposeRequest.sendsOnOpen)
            },
            onOpenAnalysis: { analysis = payload.aiInsight },
            onRetry: { Task { await load(showSpinner: false) } })
        .sensoryFeedback(.selection, trigger: detail)
        .sensoryFeedback(.selection, trigger: selectedDay)
    }

    // MARK: Past days

    private var today: CalendarDay { CalendarDay.today(now) }

    /// What the page shows for a day before today.
    private struct PastDay {
        var facts: TodayFacts
        var workouts: [StrainPayload.TodayWorkout]?
        var fuel: FuelDay?
        var ground: GroundBasis
        /// The figures are still on their way: quiet dashes.
        var loading: Bool
        /// The score to colour the ground by while they are.
        var fillScore: Double?
    }

    /// The date as a moment at noon on the device's calendar, for the ground's window.
    private func moment(_ day: CalendarDay) -> Date? {
        TodayCopyContext.current.calendar.date(from: DateComponents(year: day.year, month: day.month, day: day.day, hour: 12))
    }

    private func pastDay(_ day: CalendarDay, today payload: DashboardPayload, todayAverage: Double?) -> PastDay {
        let ago = day.days(until: today)
        let entry = entries[day.key] ?? runtime.prefetched[day.key]
        let inWindow = ago <= TodayLandform.days - 1
        var ground: GroundBasis
        if inWindow {
            // Inside the 30 days ending today the ground is today's, and only the dot moves.
            ground = GroundBasis(trend: payload.recoveryTrend, end: nil, average: todayAverage,
                                 mark: TodayLandform.days - 1 - ago)
        } else if let entry {
            ground = GroundBasis(trend: entry.payload.recoveryTrend, end: moment(day),
                                 average: entry.payload.averages?.recovery30d, mark: TodayLandform.days - 1)
        } else {
            // Waiting on an older day: the ground of the last one stays under it.
            ground = heldGround ?? GroundBasis(trend: payload.recoveryTrend, end: nil, average: todayAverage, mark: nil)
        }
        guard let entry else {
            return PastDay(facts: TodayFacts(), workouts: nil, fuel: nil, ground: ground, loading: true,
                           fillScore: dayCalendar?.scores[day.key])
        }
        return PastDay(facts: TodayFacts(day: entry.payload), workouts: entry.payload.workouts, fuel: entry.fuel,
                       ground: ground, loading: false, fillScore: nil)
    }

    private func todayDays(past: PastDay?) -> TodayDays {
        let lines = DayTitle.lines(for: selectedDay ?? today, today: today)
        let wanted = wantedDay
        return TodayDays(
            selected: selectedDay, today: today, lines: lines, travel: travel,
            groundEnd: past?.ground.end, groundAverage: past?.ground.average,
            markUnit: past?.ground.mark, fillScore: past?.fillScore,
            navigation: DayNavigation(
                canGoBack: DayStepping.canGoBack(from: wanted ?? today, first: dayCalendar?.firstDay),
                canGoForward: wanted != nil, identifierPrefix: "today",
                onPrevious: { goBack() }, onPick: { openPicker() }, onNext: { goForward() }),
            onToday: { go(to: today) },
            onSwipe: { $0 < 0 ? goBack() : goForward() })
    }

    /// A past day that could not be fetched, under its own title and the
    /// capsule, so a failure never strands the page on a day with no way out.
    private func dayFailurePage(_ day: CalendarDay, failure: LoadFailure, pane: PaneGeometry) -> some View {
        DayFailurePage(lines: DayTitle.lines(for: day, today: today), failure: failure, pane: pane,
                       navigation: todayDays(past: nil).navigation) {
            // The failure stays up, its button busy, until this returns.
            await loadDay(day, force: true)
        }
    }

    /// Steps to the day before; off at the first day with any data.
    private func goBack() {
        guard let before = DayStepping.previous(of: wantedDay ?? today, first: dayCalendar?.firstDay) else { return }
        go(to: before, travel: -1)
    }

    private func goForward() {
        guard let wantedDay, let after = DayStepping.next(of: wantedDay, today: today) else { return }
        go(to: after, travel: 1)
    }

    private func openPicker() {
        showsPicker = true
        Task { await loadCalendar() }
    }

    /// Goes to `day` (today ends up as no selection at all). The direction
    /// is set first and the day a frame later, so the content leaving already
    /// knows which way it is going.
    private func go(to day: CalendarDay, travel direction: Int? = nil) {
        let target = DayStepping.selection(day, today: today)
        guard target != wantedDay else { return }
        let from = wantedDay ?? today
        wantedDay = target
        travel = direction ?? (day < from ? -1 : 1)
        runtime.stepTask?.cancel()
        runtime.stepTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(20))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.28)) { selectedDay = target }
            if let target { await loadDay(target) }
        }
    }

    /// Pull to refresh reloads the day on screen.
    @MainActor
    private func refresh() async {
        if let day = selectedDay {
            await loadDay(day, force: true)
        } else {
            await load(showSpinner: false)
        }
    }

    @MainActor
    private func reloadSelectedDay(ifStale: Bool = false) async {
        if !ifStale { invalidateDays() }
        guard let day = selectedDay else { return }
        if ifStale, let entry = entries[day.key] ?? runtime.prefetched[day.key],
           !entry.isStale(now: Date(), after: Self.staleInterval) { return }
        await loadDay(day, force: true)
    }

    /// What was fetched may have changed (a sync, a meal logged): every kept
    /// day is shown as it is and fetched again when it is next on screen.
    private func invalidateDays() {
        for key in entries.keys { entries[key]?.fetchedAt = .distantPast }
        for key in runtime.prefetched.keys { runtime.prefetched[key]?.fetchedAt = .distantPast }
    }

    /// Fetches a day (and that day's Fuel), then the day before it, so
    /// stepping back is instant. A day on screen that has no figures yet shows
    /// quiet dashes meanwhile; one already kept is shown and refreshed.
    @MainActor
    private func loadDay(_ day: CalendarDay, force: Bool = false, prefetch: Bool = false) async {
        let key = day.key
        if let cached = entries[key] ?? runtime.prefetched[key], !force, !cached.isStale(now: Date(), after: Self.staleInterval) {
            if !prefetch {
                // `pastDay` already reads `runtime.prefetched[key]`, so avoid mutating
                // `@State entries` when the prefetched day is already on screen.
                await prefetchBefore(day)
            }
            return
        }
        guard !runtime.dayLoading.contains(key) else { return }
        runtime.dayLoading.insert(key)
        if !prefetch, dayFailures[key] != nil { dayFailures[key] = nil }
        defer { runtime.dayLoading.remove(key) }
        do {
            async let loaded = DayService(api: api).load(date: day)
            async let fuel: FuelDay? = try? await FuelService(api: api).day(date: key, summary: true)
            let payload = try await loaded
            let eaten = await fuel
            let entry = DayEntry(payload: payload, fuel: eaten, fetchedAt: Date())
            if prefetch && selectedDay?.key != key {
                runtime.prefetched[key] = entry
                return
            }
            if day.days(until: today) > TodayLandform.days - 1 {
                heldGround = GroundBasis(trend: payload.recoveryTrend, end: moment(day),
                                         average: payload.averages?.recovery30d, mark: TodayLandform.days - 1)
            }
            withAnimation(reduceMotion ? nil : .snappy) { entries[key] = entry }
            if !prefetch { await prefetchBefore(day) }
        } catch where APIError.isCancellation(error) || Task.isCancelled {
            return
        } catch {
            // Only a day the page has nothing for says so; a failed refresh or prefetch is quiet.
            if !prefetch, entries[key] == nil { dayFailures[key] = LoadFailure(error, canBeMissing: false) }
        }
    }

    /// The day before `day`, fetched out of sight.
    @MainActor
    private func prefetchBefore(_ day: CalendarDay) async {
        guard let before = DayStepping.previous(of: day, first: dayCalendar?.firstDay) else { return }
        await loadDay(before, prefetch: true)
    }

    @MainActor
    private func loadCalendar() async {
        do {
            let loaded = try await DayService(api: api).calendar()
            if dayCalendar != loaded { dayCalendar = loaded }
        } catch {}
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
        if case .loaded = phase, let last = runtime.lastFetched, Date().timeIntervalSince(last) < Self.staleInterval {
            return
        }
        await load(showSpinner: true)
    }

    @MainActor
    private func load(showSpinner: Bool, polling: Bool = false) async {
        let generation: Int
        if polling {
            guard let token = runtime.loads.beginPoll() else { return }
            generation = token
        } else {
            generation = runtime.loads.beginExplicit()
            if briefIsWriting { explicitInFlight = runtime.loads.explicitInFlight }
        }
        runtime.isLoading = true
        defer {
            if !polling {
                runtime.loads.endExplicit()
                if explicitInFlight != 0 { explicitInFlight = runtime.loads.explicitInFlight }
            }
            if runtime.loads.isCurrent(generation) { runtime.isLoading = false }
        }

        let hadLoadedData: Bool
        if case .loaded = phase { hadLoadedData = true } else { hadLoadedData = false }

        if showSpinner, !hadLoadedData {
            phase = .loading
        }

        let failure: LoadFailure
        do {
            let payload = try await DashboardServiceV2(api: api).load(range: .d30)
            guard runtime.loads.isCurrent(generation) else { return }
            if hadLoadedData {
                phase = .loaded(payload)
            } else {
                withAnimation(reduceMotion ? nil : .snappy) { phase = .loaded(payload) }
            }
            let nextWriting = TodayBriefContent(
                insight: payload.aiInsight, isFallback: payload.isFallback, isRefreshing: payload.insightRefreshing
            ).shouldPoll
            if briefIsWriting != nextWriting { briefIsWriting = nextWriting }
            if refreshError != nil { refreshError = nil }
            runtime.lastFetched = Date()
            Task { await probeDevices(generation: generation) }
            Task { await loadFuel() }
            Task { await loadRange() }
            if !rangeSettled { Task { await settleRange(after: Self.rangeWait) } }
            if !polling { Task { await loadCalendar() } }
            return
        } catch where APIError.isCancellation(error) || Task.isCancelled {
            // Abandoned, not failed: keep whatever is on screen and say nothing.
            return
        } catch {
            failure = LoadFailure(error, canBeMissing: false)
        }
        guard runtime.loads.shouldSurfaceFailure(token: generation, polling: polling) else { return }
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
        PollKey(active: scenePhase == .active, writing: briefIsWriting, suspended: explicitInFlight > 0)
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
            let loaded = try await FuelService(api: api).day(summary: true)
            if fuel != loaded { fuel = loaded }
        } catch {}
    }

    /// How long Today holds the ground back for the range before drawing
    /// what it has.
    private static let rangeWait: Duration = .seconds(2)

    /// The same 30 days of sleep and strain the Sleep and
    /// Strain pages read, for the ridges behind recovery. A failure keeps the
    /// range as it was (or the one recovery landform): Today never waits long
    /// on it or says it failed.
    @MainActor
    private func loadRange() async {
        async let sleep: SleepPayload? = try? SleepService(api: api).load(range: .d30)
        async let strain: StrainPayload? = try? StrainService(api: api).load(range: .d30)
        let (nights, days) = await (sleep, strain)
        if nights != nil || days != nil {
            let next = TodayRangeData(sleep: nights?.durationTrend ?? range?.sleep ?? [],
                                      strain: days?.strainTrend ?? range?.strain ?? [])
            if range != next { range = next }
        }
        if !rangeSettled { rangeSettled = true }
    }

    @MainActor
    private func settleRange(after wait: Duration) async {
        guard !rangeSettled else { return }
        try? await Task.sleep(for: wait)
        if !rangeSettled { rangeSettled = true }
    }

    /// A 404 (Multiple devices off) clears the setup prompt and the vitals
    /// hero; any other failure leaves them as they were.
    @MainActor
    private func probeDevices(generation: Int) async {
        do {
            let loaded = try await DevicesService(api: api).load()
            guard runtime.loads.isCurrent(generation) else { return }
            if devices != loaded { devices = loaded }
        } catch {}
    }

}

/// A past day that could not be fetched: its own title and the failure, with
/// the day capsule still in the title's row.
private struct DayFailurePage: View {
    let lines: DayTitle.Lines
    let failure: LoadFailure
    let pane: PaneGeometry
    let navigation: DayNavigation
    let retry: () async -> Void
    @Environment(\.hasTitleRowActions) private var hasTitleRowActions

    var body: some View {
        LoadFailurePage(title: lines.title, subtitle: lines.dateLine, failure: failure,
                        subject: "that day’s readings", pane: pane,
                        titleReserve: PageBars.shared.onSideRail ? 0 : DayTitleLayout.reserve(settingsInRow: hasTitleRowActions), retry: retry)
            .dayCapsule(PageBars.shared.onSideRail ? nil : navigation, pane: pane)
    }
}

#Preview {
    DashboardView()
}

extension DashboardPayload.AIInsight: Identifiable {
    var id: String { createdAt ?? text ?? "analysis" }
}
