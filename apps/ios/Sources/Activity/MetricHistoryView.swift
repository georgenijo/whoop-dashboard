import SwiftUI

/// The selected reading above a rolling average, daily trend and related vitals.
struct MetricHistoryScreen: View {
    let kind: MetricKind
    let model: MetricHistoryModel
    @Binding var window: MetricWindow
    let pane: PaneGeometry
    var interactive = true
    /// Holds the ground's scrub on this day of the window with no finger (renders).
    var scrubUnit: Int?
    var selectDay: (CalendarDay) -> Void = { _ in }
    var openMetric: (MetricKind) -> Void = { _ in }

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.drawsPageTitle) private var drawsPageTitle

    var body: some View {
        Group {
            switch pane.pose {
            case .landscape: landscape
            case .portrait: portrait
            case .folded: folded
            }
        }
        .environment(\.paneGeometry, pane)
        // One figure column for the whole page, as wide as its widest figure
        // ("15,418"), so no figure runs into its label.
        .marginFigures((model.rows + model.vitals).map { .value($0.figure, unit: $0.unit) },
                       rowWidth: pane.rightWidth ?? pane.columns.map { $0.leading.upperBound - $0.leading.lowerBound }
                           ?? pane.leftWidth,
                       base: pane.figureColumn)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func landform(size: CGSize) -> some View {
        let frame = CGSize(width: pane.pose == .landscape ? pane.bleedTrailing : size.width, height: size.height)
        let sigma = model.days <= 30 ? LandformShape.Sigma.metricMonth : LandformShape.Sigma.quarter
        let shape = LandformShape.make(samples: model.samples, days: model.days, average: model.average,
                                       layout: .pane(pane, frame: frame), sigma: sigma)
        return Landform(shape: shape, fill: model.fill, averageLabel: model.averageLabel,
                        startLabel: model.startLabel, endLabel: model.endLabel,
                        leadingEdge: pane.leftPage.lowerBound, trailingEdge: pane.leftPage.upperBound,
                        scrub: interactive || scrubUnit != nil ? .init(readings: model.readings, frozenUnit: scrubUnit) : nil)
    }

    private var landformLayer: some View {
        GeometryReader { proxy in landform(size: proxy.size) }
            .ignoresSafeArea(.container, edges: [.bottom, .horizontal])
            .allowsHitTesting(false)
    }

    // MARK: Poses

    private var landscape: some View {
        ZStack(alignment: .topLeading) {
            landformLayer
            ScrollView {
                HStack(alignment: .top, spacing: 0) {
                    VStack(alignment: .leading, spacing: 0) {
                        titleBlock
                        heroBlock.padding(.top, pane.heroTop - (pane.titleTop + pane.lensBlockHeight))
                    }
                    .frame(width: pane.leftWidth, alignment: .topLeading)
                    .padding(.top, pane.titleTop)
                    .padding(.leading, pane.leftPage.lowerBound)
                    Spacer(minLength: 0)
                    VStack(alignment: .leading, spacing: 0) {
                        rows(model.rows)
                        vitalRows.padding(.top, 24)
                    }
                    .padding(.top, pane.rowsTop)
                    .padding(.bottom, 32)
                    .frame(width: pane.rightWidth, alignment: .topLeading)
                    .padding(.trailing, pane.size.width - (pane.rightPage?.upperBound ?? pane.size.width))
                }
                .frame(minHeight: pane.size.height, alignment: .topLeading)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private var portrait: some View {
        let columns = pane.columns
        let widthOne = columns.map { $0.leading.upperBound - $0.leading.lowerBound } ?? pane.leftWidth / 2
        let heroSize = pane.activityHeroSize(for: model.hero.figure)
        let top = pane.contentTop(drawsTitle: drawsPageTitle)
        let heroTop = pane.portraitHeroTop(drawsTitle: drawsPageTitle)
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                titleBlock.frame(minHeight: heroTop - top, alignment: .topLeading)
                HStack(alignment: .lastTextBaseline, spacing: PaneGeometry.columnGap) {
                    // A wide figure takes the room it needs; the caption keeps the rest.
                    heroFigure.frame(width: pane.portraitHeroColumn(figure: model.hero.figure, unit: model.hero.unit,
                                                                    size: heroSize, minimum: widthOne),
                                     alignment: .leading)
                    heroCaption.frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(width: pane.leftWidth, alignment: .leading)
                HStack(alignment: .top, spacing: PaneGeometry.columnGap) {
                    VStack(alignment: .leading, spacing: 0) { rows(model.rows) }
                        .frame(width: widthOne, alignment: .topLeading)
                    VStack(alignment: .leading, spacing: 0) { vitalRows }
                        .frame(width: widthOne, alignment: .topLeading)
                }
                .padding(.top, max(24, (pane.lowerPageTop ?? 507) - (heroTop + heroSize)))
            }
            .padding(.leading, pane.leftPage.lowerBound)
            .padding(.top, top)
            .padding(.bottom, PaneGeometry.portraitGroundReserve)
            .frame(width: pane.size.width, alignment: .topLeading)
            .frame(minHeight: pane.size.height, alignment: .topLeading)
            .background(alignment: .bottom) {
                GeometryReader { proxy in landform(size: proxy.size) }
                    .allowsHitTesting(false)
            }
        }
        .ignoresSafeArea(.container, edges: [.bottom, .horizontal])
        .scrollBounceBehavior(.basedOnSize)
    }

    /// Keep the full height available for dated rows. The plot follows the
    /// last reading and leaves enough room for its average label.
    @ViewBuilder
    private var folded: some View {
        let compact = pane.size.height < 700
        let column = VStack(alignment: .leading, spacing: 0) {
            titleBlock
            heroBlock
                .padding(.top, compact ? 8 : 20)
            rows(model.rows).padding(.top, compact ? 16 : 24)
            if !model.vitals.isEmpty {
                rows(model.vitals).padding(.top, Theme.Spacing.xl)
            }
        }
        .padding(.leading, pane.leftPage.lowerBound)
        .padding(.trailing, pane.size.width - pane.leftPage.upperBound)
        .padding(.top, pane.foldedContentTop(drawsTitle: drawsPageTitle))
        .frame(width: pane.size.width, alignment: .topLeading)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        let plot = !dynamicTypeSize.isAccessibilitySize && model.samples.count >= LandformShape.minimumSamples
        let room = pane.size.height - LandformShape.Layout.textFloor(
            pane, averageLabel: model.averageLabel != nil, gap: 12, dynamicTypeSize: dynamicTypeSize)
        ScrollView {
            column
                .padding(.bottom, plot ? room : pane.scrollEndInset)
                .frame(minHeight: pane.size.height, alignment: .topLeading)
                .background(alignment: .bottom) {
                    if plot { landformLayer.frame(height: pane.size.height) }
                }
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    // MARK: Pieces

    private var titleBlock: some View {
        PageTitleView(title: kind.title) {
            // The lens's tap target reaches up into the title's line, whoever
            // draws it: the words sit as close under a system title as under
            // the page's own.
            Lens(options: MetricWindow.allCases, selection: $window, title: \.title)
                .padding(.top, -10)
                .allowsHitTesting(interactive)
        }
    }

    private var heroBlock: some View {
        VStack(alignment: .leading, spacing: pane.heroCaptionGap) {
            heroFigure
            heroCaption.frame(maxWidth: dynamicTypeSize.isAccessibilitySize ? .infinity : 356, alignment: .leading)
        }
    }

    private var heroFigure: some View {
        HeroFigureView(figure: model.hero.figure, unit: model.hero.unit, size: pane.activityHeroSize(for: model.hero.figure))
            .accessibilityIdentifier("metric-value")
    }

    private var heroCaption: some View {
        HeroCaptionView(lead: model.hero.lead + ".", rest: model.hero.rest, quiet: model.hero.comparison)
            .accessibilityIdentifier("metric-reading")
    }

    private func rows(_ rows: [MetricHistoryModel.Row]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(rows) { row in
                let content = MarginRow(figure: .value(row.figure, unit: row.unit), label: row.label, note: row.note)
                Group {
                    if interactive, let day = row.day {
                        Button { selectDay(day) } label: { content }
                            .buttonStyle(MarginRowButtonStyle())
                            .accessibilityHint("Shows history through this day")
                            .accessibilityIdentifier("metric-\(row.id)")
                    } else if interactive, let metric = row.metric {
                        Button { openMetric(metric) } label: { content }
                            .buttonStyle(MarginRowButtonStyle())
                            .accessibilityHint("Opens \(metric.title.lowercased()) history")
                            .accessibilityIdentifier("metric-related-\(metric.rawValue)")
                    } else {
                        content
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var vitalRows: some View {
        if !model.vitals.isEmpty {
            rows(model.vitals)
        }
    }
}

/// Loads a metric's history for 30 or 90 days and draws it.
struct MetricHistoryView: View {
    let kind: MetricKind
    @State private var selected: CalendarDay?
    let activitySteps: Bool
    @Environment(\.scenePhase) private var scenePhase
    @State private var clock: MetricClock?
    private var today: CalendarDay { clock?.today ?? CalendarDay.today(Date()) }
    @State private var showsPicker = false
    @State private var related: MetricDestination?
    @State private var refresh = 0

    init(kind: MetricKind, initialDay: CalendarDay? = nil, window: MetricWindow = .d30, activitySteps: Bool = false) {
        self.kind = kind
        self.activitySteps = activitySteps
        _selected = State(initialValue: initialDay)
        _window = State(initialValue: window)
    }

    private var shown: CalendarDay { selected ?? today }
    private var dateLabel: String { DayTitle.fullDate(shown, today: today) }

    private func select(_ day: CalendarDay) {
        selected = DayStepping.selection(day, today: today)
    }

    private var navigation: DayNavigation {
        DayNavigation(canGoBack: shown.year > 1, canGoForward: shown < today, identifierPrefix: "metric",
                      onPrevious: { select(shown.adding(days: -1)) },
                      onPick: { showsPicker = true },
                      onNext: { select(shown.adding(days: 1)) })
    }

    private struct Request: Equatable {
        let window: MetricWindow
        let day: CalendarDay?
        let refresh: Int
    }
    private var request: Request { Request(window: window, day: selected, refresh: refresh) }

    @Environment(\.api) private var api
    @State private var window: MetricWindow = .d30
    @State private var phase: Phase = .loading
    @State private var generation = 0

    enum Phase {
        case loading
        case loaded(MetricHistoryModel)
        case empty
        case failed(LoadFailure)
    }

    var body: some View {
        PaneReader { pane in
            Group {
                switch phase {
                case .loading:
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                case .loaded(let model):
                    TitledPane(pane: pane) { pane in
                        MetricHistoryScreen(kind: kind, model: model, window: $window, pane: pane,
                                            selectDay: select, openMetric: { related = MetricDestination(kind: $0, day: selected) })
                    }
                case .empty:
                    message("No \(kind.title.lowercased()) readings in the \(window.days) days ending \(dateLabel).", pane: pane)
                case .failed(let failure):
                    LoadFailurePage(title: kind.title, subtitle: dateLabel, failure: failure, subject: kind.historySubject, pane: pane) {
                        await load(retrying: true)
                    } accessory: {
                        Lens(options: MetricWindow.allCases, selection: $window, title: \.title).padding(.top, -10)
                    }
                }
            }
        }
        .background(Theme.Palette.canvas)
        .pageTitle(kind.title)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                DayButtons(navigation: navigation).disabled(clock == nil)
            }
        }
        .sheet(isPresented: $showsPicker) {
            MetricDayPicker(day: shown, today: today, onPick: select)
        }
        .navigationDestination(item: $related) { destination in
            MetricHistoryView(kind: destination.kind, initialDay: destination.day, window: window)
        }
        .task(id: request) { await load() }
        .task(id: clock) {
            guard let clock, let next = clock.nextMidnight(after: Date()) else { return }
            do {
                try await Task.sleep(for: .seconds(max(1, next.timeIntervalSinceNow + 1)))
                refresh += 1
            } catch { /* Leaving the page cancels the midnight refresh. */ }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, let clock, clock.hasRolledOver(at: Date()) { refresh += 1 }
        }
        .onReceive(NotificationCenter.default.publisher(for: .coachDataDidSync)) { _ in refresh += 1 }
    }

    private func message(_ text: String, pane: PaneGeometry) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            PageTitleText(kind.title)
            Lens(options: MetricWindow.allCases, selection: $window, title: \.title).padding(.top, -10)
            Text(text).typeRole(.rowNote).foregroundStyle(Theme.Palette.ink2).padding(.top, 16)
        }
        .padding(.leading, pane.leadingEdge)
        .padding(.trailing, pane.size.width - pane.leftPage.upperBound)
        .padding(.top, pane.titleTop)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @MainActor
    private func load(retrying: Bool = false) async {
        generation += 1
        let mine = generation
        let query = request
        // A retry keeps the failure up, its button busy, until the answer is in.
        if !retrying { phase = .loading }
        do {
            let loaded = try await MetricHistoryLoader.load(kind: kind, window: query.window, end: query.day, api: api, activitySteps: activitySteps)
            guard !Task.isCancelled, mine == generation, request == query else { return }
            let newClock = MetricClock(today: loaded.accountToday.flatMap(CalendarDay.init(key:)) ?? CalendarDay.today(Date()),
                                       zone: loaded.zone.flatMap(TimeZone.init(identifier:)) ?? .current)
            clock = newClock
            if selected == newClock.today { selected = nil; return }
            if let model = MetricHistoryBuilder.build(kind: kind, window: window, series: loaded.series,
                                                      related: loaded.related, today: shown, accountToday: today, locale: .current) {
                phase = .loaded(model)
            } else {
                phase = .empty
            }
        } catch {
            guard mine == generation, request == query, !Task.isCancelled, !APIError.isCancellation(error) else { return }
            // On a failed initial request the calendar still offers a route
            // out. A retry will replace the provisional clock.
            if clock == nil { clock = MetricClock(today: CalendarDay.today(Date()), zone: .current) }
            phase = .failed(LoadFailure(error))
        }
    }
}

/// A calendar for daily metrics. Its range is independent of recovery scores:
/// a person can have steps, strain or sleep before the first scored recovery.
private struct MetricDayPicker: View {
    @State private var draft: Date
    let today: CalendarDay
    let onPick: (CalendarDay) -> Void
    @Environment(\.dismiss) private var dismiss

    init(day: CalendarDay, today: CalendarDay, onPick: @escaping (CalendarDay) -> Void) {
        _draft = State(initialValue: min(day, today).date)
        self.today = today
        self.onPick = onPick
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                DatePicker("Day", selection: $draft, in: ...today.date, displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .environment(\.timeZone, .gmt)
                    .environment(\.calendar, Calendar(identifier: .gregorian))
                    .accessibilityIdentifier("metric-calendar")
                    .frame(maxWidth: 420)
                    .padding(.horizontal)
            }
            .navigationTitle("Go to a day")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Today") { onPick(today); dismiss() }
                        .accessibilityIdentifier("metric-calendar-today")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        onPick(CalendarDay.today(draft, timeZone: .gmt))
                        dismiss()
                    }
                    .accessibilityIdentifier("metric-calendar-done")
                }
            }
        }
        .sheetSurface()
        .presentationDetents([.height(490), .large])
    }
}

/// Fetches the endpoint a metric lives on and picks its series.
enum MetricHistoryLoader {
    struct Loaded {
        var series: MetricSeries
        var related: [MetricHistoryBuilder.Related]
        var accountToday: String?
        var zone: String?
    }

    static func load(kind: MetricKind, window: MetricWindow, end: CalendarDay?, api: APIClient, activitySteps: Bool = false) async throws -> Loaded {
        let through = end?.key ?? "today"
        switch kind {
        case .recovery, .hrv, .rhr, .spo2:
            let p = try await RecoveryService(api: api).load(range: window.range, end: through)
            return recovery(kind: kind, payload: p)
        case .sleep, .sleepPerformance:
            let p = try await SleepService(api: api).load(range: window.range, end: through)
            let hours = MetricSeries(points: p.durationTrend.compactMap { point in
                guard let h = point.rawHours, h > 0, let day = CalendarDay(key: point.date) else { return nil }
                return MetricPoint(day: day, value: h)
            }, unit: "h", decimals: 1, isDuration: true)
            let performance = MetricSeries(trend: p.performanceTrend, unit: "%")
            if kind == .sleepPerformance { return Loaded(series: performance, related: [], accountToday: p.accountToday, zone: p.accountTimezone) }
            return Loaded(series: hours, related: [.init(label: "Sleep performance", series: performance, kind: .sleepPerformance)],
                          accountToday: p.accountToday, zone: p.accountTimezone)
        case .strain, .averageHR:
            let p = try await StrainService(api: api).load(range: window.range, end: through)
            let hr = MetricSeries(trend: p.avgHrTrend, unit: "bpm")
            if kind == .averageHR { return Loaded(series: hr, related: [], accountToday: p.accountToday, zone: p.accountTimezone) }
            return Loaded(series: MetricSeries(trend: p.strainTrend, unit: nil, decimals: 1),
                          related: [.init(label: "Average heart rate", series: hr, kind: .averageHR)], accountToday: p.accountToday, zone: p.accountTimezone)
        case .steps:
            let p = try await StepsService(api: api).load(range: window.range, end: through, fromActivity: activitySteps)
            return Loaded(series: MetricSeries(trend: p.stepsTrend, unit: nil), related: [], accountToday: p.accountToday, zone: p.accountTimezone)
        }
    }

    static func recovery(kind: MetricKind, payload p: RecoveryPayload) -> Loaded {
        let score = MetricSeries(trend: p.recoveryTrend, unit: "%")
        let hrv = MetricSeries(trend: p.hrvTrend.points, unit: "ms")
        let rhr = MetricSeries(trend: p.rhrTrend, unit: "bpm")
        let spo2 = MetricSeries(points: (p.spo2Trend?.points ?? []).compactMap { point in
            guard let v = point.value, let day = CalendarDay(key: point.date) else { return nil }
            return MetricPoint(day: day, value: v)
        }, unit: "%", decimals: 1)
        let all: [(MetricKind, MetricSeries)] = [(.recovery, score), (.hrv, hrv), (.rhr, rhr), (.spo2, spo2)]
        let related: [MetricHistoryBuilder.Related] = all.compactMap { other, series in
            guard other != kind, other != .spo2 || kind == .recovery else { return nil }
            return .init(label: other.title, series: series, kind: other)
        }
        return Loaded(series: all.first { $0.0 == kind }?.1 ?? score, related: related, accountToday: p.accountToday, zone: p.accountTimezone)
    }
}
