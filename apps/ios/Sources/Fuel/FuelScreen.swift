import SwiftUI

/// What the page says right after food is logged, and the way back.
struct FuelLoggedNote: Equatable {
    var line: String
    var estimateId: String
}

/// Fuel, drawn from plain values so it can be rendered in any pose. One focal
/// point, the calories eaten; protein, carbs and fat and every logged food are
/// `MarginRow`s; "Log food" is the one capsule; the last two weeks are the
/// ground.
///
/// Layout follows `PaneGeometry`, the way Today does:
/// - landscape: title and figure on the left page, the macros and meals on the
///   right in a window over the pinned capsule, the ground under the left page;
/// - portrait: title and figure across the upper page; the macros and the
///   meals in two columns on the lower page, the capsule under the meals;
/// - folded (iPhone, iPhone Duo closed): one column in a window over the
///   capsule, pinned 32 pt above the bottom as on a plan; no ground.
struct FuelScreen: View {
    let day: FuelDay
    let pane: PaneGeometry
    var now = Date()
    var isToday = true
    var interactive = true
    var context = TodayCopyContext.current
    var logged: FuelLoggedNote?
    /// The day's own stepping controls and its date line; nil draws Fuel as it
    /// was (today, no controls: previews and renders).
    var days: FuelDays?
    var onLog: () -> Void = {}
    var onTargets: () -> Void = {}
    var onUndo: () -> Void = {}
    var onDelete: (FuelEntry) -> Void = { _ in }

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.drawsPageTitle) private var drawsPageTitle

    private var hero: FuelCopy.Hero { FuelCopy.hero(day, isToday: isToday, context: context) }
    private var macros: [FuelCopy.Row] { FuelCopy.macroRows(day, context: context) }
    private var ground: FuelCopy.Ground? { FuelCopy.ground(day, context: context) }

    /// At accessibility text sizes nothing is pinned: the page is one scroll.
    private var pinsActions: Bool { !dynamicTypeSize.isAccessibilitySize }

    private var columnWidth: CGFloat {
        pane.columns.map { $0.leading.upperBound - $0.leading.lowerBound } ?? pane.leftWidth / 2
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if pinsActions, pane.pose != .folded { landformLayer }
            if !pinsActions {
                flowing
            } else {
                switch pane.pose {
                case .landscape: landscape
                case .portrait: portrait
                case .folded: folded
                }
            }
        }
        .environment(\.paneGeometry, pane)
        // One figure column for every row on the page, as wide as the widest.
        .marginFigures(figures, rowWidth: pane.pose == .portrait ? columnWidth : pane.rightWidth ?? pane.leftWidth,
                       base: pane.figureColumn)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .dayCapsule(days?.navigation, pane: pane)
        .accessibilityIdentifier("fuel-page")
    }

    /// What changes with the day slides and cross-fades under the title.
    private var slideKey: String { days?.selected?.key ?? "today" }

    private var figures: [MarginRow.Figure] {
        macros.map(\.figure) + day.meals.flatMap(\.entries).map { FuelCopy.entryRow($0, context: context).figure }
    }

    // MARK: Ground

    @ViewBuilder
    private func landform(size: CGSize) -> some View {
        if let ground {
            let frame = CGSize(width: pane.pose == .landscape ? pane.bleedTrailing : size.width, height: size.height)
            let shape = LandformShape.make(samples: ground.samples, days: ground.days, average: ground.average,
                                           layout: .pane(pane, frame: frame), sigma: LandformShape.Sigma.metricMonth)
            Landform(shape: shape, fill: .ground, averageLabel: ground.averageLabel,
                     startLabel: ground.startLabel, endLabel: "Yesterday",
                     leadingEdge: pane.leftPage.lowerBound, trailingEdge: pane.leftPage.upperBound)
        }
    }

    private var landformLayer: some View {
        GeometryReader { proxy in landform(size: proxy.size) }
            .ignoresSafeArea(.container, edges: [.bottom, .horizontal])
            .allowsHitTesting(false)
            .accessibilityHidden(ground == nil)
    }

    // MARK: Poses

    private var landscape: some View {
        let right = pane.rightPage ?? pane.leftPage
        let pageWidth = pane.leftPage.upperBound + PaneGeometry.pageGap
        return ZStack(alignment: .topLeading) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    titleBlock
                    heroBlock.padding(.top, max(Theme.Spacing.xl, pane.heroTop - (pane.titleTop + pane.titleBlockHeight)))
                }
                .frame(width: pane.leftWidth, alignment: .topLeading)
                .padding(.top, pane.titleTop)
                .padding(.leading, pane.leftPage.lowerBound)
                .frame(width: pageWidth, alignment: .topLeading)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(width: pageWidth, height: pane.size.height, alignment: .topLeading)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    macroRows.padding(.top, pane.rowsTop)
                    meals.padding(.top, Theme.Spacing.xl)
                }
                .padding(.bottom, 24)
                .frame(width: pane.rightWidth, alignment: .topLeading)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(width: pane.rightWidth, height: pane.capsuleTop - 12, alignment: .topLeading)
            .fadesBottomEdge()
            .padding(.leading, right.lowerBound)
            actions
                .frame(width: pane.rightWidth, height: PaneGeometry.actionsHeight, alignment: .topLeading)
                .padding(.leading, right.lowerBound)
                .padding(.top, pane.capsuleTop)
        }
    }

    private var portrait: some View {
        let columns = pane.columns
        let widthOne = columnWidth
        let heroSize = pane.activityHeroSize(for: hero.figure)
        let top = pane.contentTop(drawsTitle: drawsPageTitle)
        let heroTop = pane.portraitHeroTop(drawsTitle: drawsPageTitle)
        let lowerTop = max(pane.lowerPageTop ?? 507, heroTop + heroSize + Theme.Spacing.xl)
        // Over the ground the capsule sits where Today's does, two and a half
        // rows down the lower page; with no ground it takes the bottom slot.
        let capsuleTop = ground == nil ? pane.capsuleTop : min(pane.capsuleTop, lowerTop + 2.5 * pane.rowMinHeight + 22)
        return ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 0) {
                titleBlock.frame(minHeight: heroTop - top, alignment: .topLeading)
                HStack(alignment: .lastTextBaseline, spacing: PaneGeometry.columnGap) {
                    heroFigure.frame(width: pane.portraitHeroColumn(figure: hero.figure, unit: hero.unit, size: heroSize,
                                                                    minimum: widthOne),
                                     alignment: .leading)
                    heroCaption.frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(width: pane.leftWidth, alignment: .leading)
                .daySlide(key: slideKey, travel: days?.travel ?? 0)
            }
            .padding(.leading, pane.leftPage.lowerBound)
            .padding(.top, top)
            macroRows
                .frame(width: widthOne, alignment: .topLeading)
                .padding(.leading, columns?.leading.lowerBound ?? pane.leftPage.lowerBound)
                .padding(.top, lowerTop)
            ScrollView {
                meals.frame(width: widthOne, alignment: .topLeading).padding(.bottom, 12)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(width: widthOne, height: max(0, capsuleTop - 22 - lowerTop), alignment: .topLeading)
            .fadesBottomEdge()
            .padding(.leading, columns?.trailing.lowerBound ?? pane.leftPage.lowerBound)
            .padding(.top, lowerTop)
            actions
                .frame(width: widthOne, height: PaneGeometry.actionsHeight, alignment: .topLeading)
                .padding(.leading, columns?.trailing.lowerBound ?? pane.leftPage.lowerBound)
                .padding(.top, capsuleTop)
        }
    }

    private var folded: some View {
        let compact = pane.size.height < 700
        return ZStack(alignment: .topLeading) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    titleBlock
                    heroBlock.padding(.top, compact ? 8 : 20)
                    macroRows.padding(.top, compact ? 16 : 24)
                    meals.padding(.top, Theme.Spacing.xl)
                }
                .padding(.leading, pane.leftPage.lowerBound)
                .padding(.trailing, pane.size.width - pane.leftPage.upperBound)
                .padding(.top, pane.foldedContentTop(drawsTitle: drawsPageTitle))
                .padding(.bottom, 24)
                .frame(width: pane.size.width, alignment: .topLeading)
            }
            .scrollBounceBehavior(.basedOnSize)
            // A row that does not fit fades out above the capsule instead of
            // being cut through its figure.
            .mask {
                VStack(spacing: 0) {
                    Rectangle().padding(.top, -WholeRowWindow<EmptyView>.titleBleed)
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                        .frame(height: Theme.Spacing.lg)
                }
            }
            .frame(width: pane.size.width, height: pane.capsuleTop - 12, alignment: .topLeading)
            actions
                .frame(width: pane.leftWidth, height: PaneGeometry.actionsHeight, alignment: .topLeading)
                .padding(.leading, pane.leftPage.lowerBound)
                .padding(.top, pane.capsuleTop)
        }
    }

    /// The accessibility-size fallback: nothing pinned, the capsule in the flow.
    private var flowing: some View {
        FlowingPane(pane: pane) {
            VStack(alignment: .leading, spacing: Theme.Spacing.xl) {
                titleBlock
                heroBlock
            }
        } trailing: {
            VStack(alignment: .leading, spacing: Theme.Spacing.xl) {
                macroRows
                meals
                actions
            }
        }
    }

    // MARK: Pieces

    /// The line under the title, on every day: "Thursday, December 10".
    private var dateLine: String {
        let today = CalendarDay.today(now, timeZone: context.calendar.timeZone)
        let shown = days?.selected ?? (isToday ? today : CalendarDay(key: day.date)) ?? today
        return DayTitle.fullDate(shown, today: today, locale: context.locale)
    }

    private var titleBlock: some View {
        PageTitleView(title: "Fuel", subtitle: dateLine)
            .dayFade(slideKey)
    }

    private var heroBlock: some View {
        VStack(alignment: .leading, spacing: pane.heroCaptionGap) {
            heroFigure
            heroCaption.frame(maxWidth: dynamicTypeSize.isAccessibilitySize ? .infinity : 356, alignment: .leading)
        }
        .daySlide(key: slideKey, travel: days?.travel ?? 0)
    }

    private var heroFigure: some View {
        HeroFigureView(figure: hero.figure, unit: hero.unit, size: pane.activityHeroSize(for: hero.figure))
    }

    private var heroCaption: some View {
        HeroCaptionView(lead: hero.lead, rest: hero.rest, quiet: hero.quiet)
            .accessibilityIdentifier("fuel-hero-caption")
    }

    private var macroRows: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(macros) { row in
                MarginRow(figure: row.figure, label: row.label, note: row.note)
            }
        }
        .daySlide(key: slideKey, travel: days?.travel ?? 0)
        .accessibilityIdentifier("fuel-macros")
    }

    /// The day's meals, newest first: a quiet heading, then each food.
    private var meals: some View {
        mealList.daySlide(key: slideKey, travel: days?.travel ?? 0)
    }

    @ViewBuilder
    private var mealList: some View {
        if day.meals.isEmpty {
            Text(isToday ? "Meals you log show here." : "No meals this day.")
                .typeRole(.rowNote)
                .foregroundStyle(Theme.Palette.ink2)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .accessibilityIdentifier("fuel-no-meals")
        } else {
            VStack(alignment: .leading, spacing: Theme.Spacing.lg) {
                ForEach(day.meals) { meal in
                    VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                        Text(FuelCopy.mealHeading(meal, context: context))
                            .typeRole(.sectionLabel)
                            .foregroundStyle(Theme.Palette.ink2)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.isHeader)
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(meal.entries) { entry in entryRow(entry) }
                        }
                    }
                }
            }
            .accessibilityIdentifier("fuel-meals")
        }
    }

    @ViewBuilder
    private func entryRow(_ entry: FuelEntry) -> some View {
        let row = FuelCopy.entryRow(entry, context: context)
        let view = MarginRow(figure: row.figure, label: row.label, note: row.note, noteLineLimit: 2)
        if interactive {
            view
                .contextMenu {
                    Button(role: .destructive) { onDelete(entry) } label: { Label("Delete", systemImage: "trash") }
                }
                .accessibilityAction(named: "Delete") { onDelete(entry) }
        } else {
            view
        }
    }

    /// The one primary action, and one quiet link under it: Undo right after
    /// a log, otherwise the targets.
    private var actions: some View {
        VStack(alignment: .leading, spacing: 14) {
            InkCapsule(title: "Log food", action: onLog)
                .accessibilityIdentifier("fuel-log-food")
            if let logged {
                InkLink(title: "\(logged.line) Undo", chevron: false, action: onUndo)
                    .accessibilityLabel("Undo")
                    .accessibilityValue(logged.line)
                    .accessibilityIdentifier("fuel-undo")
            } else if !isToday, let days {
                // A link that goes back carries no chevron.
                InkLink(title: "Back to today", chevron: false, action: days.onToday)
                    .accessibilityIdentifier("fuel-back-to-today")
            } else {
                InkLink(title: day.profile == nil ? "Set your targets" : "Change targets", action: onTargets)
                    .accessibilityIdentifier("fuel-targets")
            }
        }
        .allowsHitTesting(interactive)
        .daySlide(key: slideKey, travel: days?.travel ?? 0)
    }
}

/// What Fuel needs to step through days: the day on screen, the way the last
/// step went, and the capsule's actions.
struct FuelDays {
    /// The day on screen; nil is today.
    var selected: CalendarDay?
    var travel = 0
    var navigation = DayNavigation(identifierPrefix: "fuel")
    var onToday: () -> Void = {}
}

/// Remembers that the person put off the first-run questions, so the page
/// stops opening them by itself. The link on the page still does.
enum FuelOnboardingState {
    private static let key = "fuel.onboarding.skipped"

    static var skipped: Bool {
        get { UserDefaults.standard.bool(forKey: key) }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }
}

/// Loads a day of Fuel and draws it: today's, or the day it was opened on. It
/// holds its own selected day, steps through days with the same capsule as
/// Today, and logs to the day on screen; the log sheet and the first-run
/// questions open from here.
struct FuelView: View {
    /// The day to open on; nil is today.
    var day: CalendarDay?

    @Environment(\.api) private var api
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase: Phase = .loading
    @State private var generation = 0
    @State private var logging = false
    @State private var settingTargets = false
    @State private var logged: FuelLoggedNote?
    @State private var actionFailure: String?
    @State private var now = Date()
    /// The day on screen; nil is today.
    @State private var selectedDay: CalendarDay?
    /// Where the controls have sent the page; `selectedDay` follows a frame later (see Today).
    @State private var wantedDay: CalendarDay?
    @State private var travel = 0
    @State private var stepTask: Task<Void, Never>?
    @State private var started = false
    /// Days already fetched, by `yyyy-MM-dd`.
    @State private var kept: [String: FuelDay] = [:]
    @State private var dayCalendar: DayCalendarPayload?
    @State private var showsPicker = false

    enum Phase {
        case loading
        case loaded(FuelDay)
        case failed(LoadFailure)
    }

    private var loadedDay: FuelDay? {
        if case .loaded(let day) = phase { return day }
        return nil
    }

    private var today: CalendarDay { CalendarDay.today(now) }

    /// The day the page names: its own, or today.
    private var current: CalendarDay { selectedDay ?? today }

    private var days: FuelDays {
        FuelDays(
            selected: selectedDay, travel: travel,
            navigation: DayNavigation(
                canGoBack: DayStepping.canGoBack(from: wantedDay ?? today, first: dayCalendar?.firstDay),
                canGoForward: wantedDay != nil, identifierPrefix: "fuel",
                onPrevious: { goBack() }, onPick: { openPicker() }, onNext: { goForward() }),
            onToday: { go(to: today) })
    }

    var body: some View {
        PaneReader { pane in
            Group {
                switch phase {
                case .loading:
                    loadingPage(pane: pane)
                case .loaded(let loaded):
                    TitledPane(pane: pane) {
                        FuelScreen(day: loaded, pane: $0, now: now, isToday: selectedDay == nil, logged: logged,
                                   days: days,
                                   onLog: { logging = true },
                                   onTargets: { settingTargets = true },
                                   onUndo: { Task { await undo() } },
                                   onDelete: { entry in Task { await delete(entry) } })
                    }
                case .failed(let failure):
                    LoadFailurePage(title: "Fuel", subtitle: DayTitle.fullDate(current, today: today),
                                    failure: failure, subject: "your food log", pane: pane,
                                    titleReserve: DayCapsule.width + DayTitleLayout.gap) {
                        await load(retrying: true)
                    }
                    .dayCapsule(days.navigation, pane: pane)
                }
            }
        }
        .background(Theme.Palette.canvas)
        // The page draws its title everywhere: it shares the row with the day capsule.
        .drawnPageTitle("Fuel")
        .trackScreen("fuel", tab: "today")
        .task {
            guard !started else { return }
            started = true
            selectedDay = DayStepping.selection(day ?? today, today: today)
            wantedDay = selectedDay
            await load()
            Task { await loadCalendar() }
        }
        .refreshable { await load(retrying: true) }
        .sensoryFeedback(.selection, trigger: selectedDay)
        .sheet(isPresented: $showsPicker) {
            DayPickerSheet(calendar: dayCalendar, selected: wantedDay, today: today,
                           onPick: { go(to: $0) }, onToday: { go(to: today) })
                .task { if dayCalendar == nil { await loadCalendar() } }
        }
        .sheet(isPresented: $logging) {
            // Logs to the day on screen.
            LogFoodSheet(date: selectedDay?.key ?? loadedDay?.date) { result, estimate, meal in
                logging = false
                logged = FuelLoggedNote(line: FuelCopy.loggedLine(items: result.ids.count, meal: meal),
                                        estimateId: estimate.estimateId)
                kept[current.key] = result.day
                withAnimation(reduceMotion ? nil : .snappy) { phase = .loaded(result.day) }
                NotificationCenter.default.post(name: .coachFuelDidChange, object: nil)
                AccessibilityNotification.Announcement(logged?.line ?? "Logged").post()
            } onCancel: {
                logging = false
            }
            .environment(\.api, api)
        }
        .fullScreenCover(isPresented: $settingTargets) {
            FuelOnboardingView(current: loadedDay?.profile) { saved in
                settingTargets = false
                if saved != nil {
                    kept = [:]
                    Task { await load(retrying: true) }
                    NotificationCenter.default.post(name: .coachFuelDidChange, object: nil)
                }
            }
            .environment(\.api, api)
        }
        .alert(actionFailure ?? "", isPresented: Binding(get: { actionFailure != nil }, set: { if !$0 { actionFailure = nil } })) {
            Button("OK", role: .cancel) { actionFailure = nil }
        }
    }

    /// The day's title and the capsule, and nothing under them yet: no spinner.
    private func loadingPage(pane: PaneGeometry) -> some View {
        TitledPane(pane: pane) { pane in
            VStack(alignment: .leading, spacing: 0) {
                PageTitleView(title: "Fuel", subtitle: DayTitle.fullDate(current, today: today))
                    .dayFade(current.key)
            }
            .frame(width: pane.leftWidth, alignment: .leading)
            .padding(.leading, pane.leftPage.lowerBound)
            .padding(.top, pane.contentTop(drawsTitle: true))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .dayCapsule(days.navigation, pane: pane)
            .environment(\.paneGeometry, pane)
        }
        .accessibilityIdentifier("fuel-page")
    }

    // MARK: Days

    // Fuel is pushed, so a drag across it is the back swipe: days step by the capsule only.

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

    /// Goes to `day`; the direction is set a frame before the day (see Today).
    private func go(to target: CalendarDay, travel direction: Int? = nil) {
        let next = DayStepping.selection(target, today: today)
        guard next != wantedDay else { return }
        let from = wantedDay ?? today
        wantedDay = next
        travel = direction ?? (target < from ? -1 : 1)
        stepTask?.cancel()
        stepTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(20))
            guard !Task.isCancelled else { return }
            logged = nil
            let key = (next ?? today).key
            withAnimation(.easeInOut(duration: 0.28)) {
                selectedDay = next
                phase = kept[key].map { Phase.loaded($0) } ?? Phase.loading
            }
            await load()
        }
    }

    @MainActor
    private func loadCalendar() async {
        do { dayCalendar = try await DayService(api: api).calendar() } catch {}
    }

    /// The service's answer for a day: today is asked for with no date.
    private func fetch(_ day: CalendarDay?) async throws -> FuelDay {
        try await FuelService(api: api).day(date: day?.key)
    }

    @MainActor
    private func load(retrying: Bool = false) async {
        generation += 1
        let mine = generation
        let target = selectedDay
        if !retrying, loadedDay == nil { phase = .loading }
        do {
            let loaded = try await fetch(target)
            guard mine == generation else { return }
            now = Date()
            kept[(target ?? today).key] = loaded
            withAnimation(reduceMotion ? nil : .snappy) { phase = .loaded(loaded) }
            // The first time Fuel opens it asks its few questions, once.
            if target == nil, loaded.profile == nil, !FuelOnboardingState.skipped, !settingTargets {
                settingTargets = true
            }
            await prefetchBefore(target ?? today)
        } catch {
            guard mine == generation, !Task.isCancelled, !APIError.isCancellation(error) else { return }
            if loadedDay == nil { phase = .failed(LoadFailure(error)) }
        }
    }

    /// The day before the one on screen, fetched out of sight so stepping back is quick.
    @MainActor
    private func prefetchBefore(_ day: CalendarDay) async {
        guard let before = DayStepping.previous(of: day, first: dayCalendar?.firstDay), kept[before.key] == nil else { return }
        if let loaded = try? await fetch(before) { kept[before.key] = loaded }
    }

    @MainActor
    private func undo() async {
        guard let note = logged else { return }
        do {
            let undone = try await FuelService(api: api).undo(estimateId: note.estimateId)
            logged = nil
            kept[current.key] = undone.day
            phase = .loaded(undone.day)
            NotificationCenter.default.post(name: .coachFuelDidChange, object: nil)
            AccessibilityNotification.Announcement("Removed").post()
        } catch {
            guard !APIError.isCancellation(error) else { return }
            actionFailure = "Couldn’t undo that. Try again."
        }
    }

    @MainActor
    private func delete(_ entry: FuelEntry) async {
        do {
            try await FuelService(api: api).delete(entry: entry.id)
            if logged?.estimateId == entry.estimateId { logged = nil }
            await load(retrying: true)
            NotificationCenter.default.post(name: .coachFuelDidChange, object: nil)
        } catch {
            guard !APIError.isCancellation(error) else { return }
            actionFailure = "Couldn’t delete \(entry.name). Try again."
        }
    }
}
