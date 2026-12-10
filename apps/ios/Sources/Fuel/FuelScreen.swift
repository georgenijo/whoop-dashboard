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
        .accessibilityIdentifier("fuel-page")
    }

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

    private var titleBlock: some View {
        PageTitleView(title: "Fuel", subtitle: isToday ? TodayScreen.dateText(now, locale: context.locale,
                                                                              calendar: context.calendar) : nil)
    }

    private var heroBlock: some View {
        VStack(alignment: .leading, spacing: pane.heroCaptionGap) {
            heroFigure
            heroCaption.frame(maxWidth: dynamicTypeSize.isAccessibilitySize ? .infinity : 356, alignment: .leading)
        }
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
        .accessibilityIdentifier("fuel-macros")
    }

    /// The day's meals, newest first: a quiet heading, then each food.
    @ViewBuilder
    private var meals: some View {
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
            } else {
                InkLink(title: day.profile == nil ? "Set your targets" : "Change targets", action: onTargets)
                    .accessibilityIdentifier("fuel-targets")
            }
        }
        .allowsHitTesting(interactive)
    }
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

/// Loads today's Fuel and draws it; the log sheet and the first-run questions
/// open from here.
struct FuelView: View {
    @Environment(\.api) private var api
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase: Phase = .loading
    @State private var generation = 0
    @State private var logging = false
    @State private var settingTargets = false
    @State private var logged: FuelLoggedNote?
    @State private var actionFailure: String?
    @State private var now = Date()

    enum Phase {
        case loading
        case loaded(FuelDay)
        case failed(LoadFailure)
    }

    private var day: FuelDay? {
        if case .loaded(let day) = phase { return day }
        return nil
    }

    var body: some View {
        PaneReader { pane in
            Group {
                switch phase {
                case .loading:
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                case .loaded(let day):
                    TitledPane(pane: pane) {
                        FuelScreen(day: day, pane: $0, now: now, logged: logged,
                                   onLog: { logging = true },
                                   onTargets: { settingTargets = true },
                                   onUndo: { Task { await undo() } },
                                   onDelete: { entry in Task { await delete(entry) } })
                    }
                case .failed(let failure):
                    LoadFailurePage(title: "Fuel", failure: failure, subject: "your food log", pane: pane) {
                        await load(retrying: true)
                    }
                }
            }
        }
        .background(Theme.Palette.canvas)
        .pageTitle("Fuel")
        .trackScreen("fuel", tab: "today")
        .task { await load() }
        .refreshable { await load(retrying: true) }
        .sheet(isPresented: $logging) {
            LogFoodSheet(date: day?.date) { result, estimate, meal in
                logging = false
                logged = FuelLoggedNote(line: FuelCopy.loggedLine(items: result.ids.count, meal: meal),
                                        estimateId: estimate.estimateId)
                withAnimation(reduceMotion ? nil : .snappy) { phase = .loaded(result.day) }
                NotificationCenter.default.post(name: .coachFuelDidChange, object: nil)
                AccessibilityNotification.Announcement(logged?.line ?? "Logged").post()
            } onCancel: {
                logging = false
            }
            .environment(\.api, api)
        }
        .fullScreenCover(isPresented: $settingTargets) {
            FuelOnboardingView(current: day?.profile) { saved in
                settingTargets = false
                if saved != nil {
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

    @MainActor
    private func load(retrying: Bool = false) async {
        generation += 1
        let mine = generation
        if !retrying, day == nil { phase = .loading }
        do {
            let loaded = try await FuelService(api: api).day()
            guard mine == generation else { return }
            now = Date()
            phase = .loaded(loaded)
            // The first time Fuel opens it asks its few questions, once.
            if loaded.profile == nil, !FuelOnboardingState.skipped, !settingTargets {
                settingTargets = true
            }
        } catch {
            guard mine == generation, !Task.isCancelled, !APIError.isCancellation(error) else { return }
            if day == nil { phase = .failed(LoadFailure(error)) }
        }
    }

    @MainActor
    private func undo() async {
        guard let note = logged else { return }
        do {
            let undone = try await FuelService(api: api).undo(estimateId: note.estimateId)
            logged = nil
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
