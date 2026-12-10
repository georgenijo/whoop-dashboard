import SwiftUI

/// One template for recovery, sleep, strain, steps, HRV and resting heart
/// rate: the average as the figure, the days as the landform, the best and
/// lowest days and related vitals as rows.
struct MetricHistoryScreen: View {
    let kind: MetricKind
    let model: MetricHistoryModel
    @Binding var window: MetricWindow
    let pane: PaneGeometry
    var interactive = true
    /// Holds the ground's scrub on this day of the window with no finger (renders).
    var scrubUnit: Int?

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

    /// One column: the title, the lens, the average and every row, in a
    /// window over the ground, which is fixed to the foot of the pane. At rest
    /// the window ends on a whole row above the ridge; scrolling sinks the
    /// ground away, so the rows below are read on the whole page. The ground
    /// used to scroll with the first three rows and left a band of chart
    /// between them and the rest. At accessibility text sizes nothing is
    /// pinned and the ground is left out.
    @ViewBuilder
    private var folded: some View {
        let compact = pane.size.height < 700
        let column = VStack(alignment: .leading, spacing: 0) {
            titleBlock
            heroBlock
                .padding(.top, compact ? 8 : 20)
                .reportsRestingBottom(true)
            rows(model.rows, resting: true).padding(.top, compact ? 16 : 24)
            if !model.vitals.isEmpty {
                rows(model.vitals, resting: true).padding(.top, Theme.Spacing.xl)
            }
        }
        .padding(.leading, pane.leftPage.lowerBound)
        .padding(.trailing, pane.size.width - pane.leftPage.upperBound)
        .padding(.top, pane.foldedContentTop(drawsTitle: drawsPageTitle))
        .frame(width: pane.size.width, alignment: .topLeading)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        if dynamicTypeSize.isAccessibilitySize {
            ScrollView {
                column.padding(.bottom, pane.scrollEndInset)
            }
            .scrollBounceBehavior(.basedOnSize)
        } else {
            GroundedScroll(pane: pane, floor: LandformShape.Layout.textFloor(
                pane, averageLabel: model.averageLabel != nil, gap: 8, dynamicTypeSize: dynamicTypeSize)) { size in
                landform(size: size)
            } content: {
                column.padding(.bottom, PaneGeometry.capsuleBottomInset)
            }
            // The ground runs under the rail to the display's edge.
            .ignoresSafeArea(.container, edges: .horizontal)
        }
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
    }

    private var heroCaption: some View {
        HeroCaptionView(lead: model.hero.lead, rest: model.hero.rest)
    }

    /// `resting` marks each row's foot as a place the folded window may rest.
    private func rows(_ rows: [MetricHistoryModel.Row], resting: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(rows) { row in
                MarginRow(figure: .value(row.figure, unit: row.unit), label: row.label, note: row.note)
                    .reportsRestingBottom(resting)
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
                    TitledPane(pane: pane) { MetricHistoryScreen(kind: kind, model: model, window: $window, pane: $0) }
                case .empty:
                    message("No \(kind.title.lowercased()) readings in this window yet.", pane: pane)
                case .failed(let failure):
                    LoadFailurePage(title: kind.title, failure: failure, subject: kind.historySubject, pane: pane) {
                        await load(retrying: true)
                    } accessory: {
                        Lens(options: MetricWindow.allCases, selection: $window, title: \.title).padding(.top, -10)
                    }
                }
            }
        }
        .background(Theme.Palette.canvas)
        .pageTitle(kind.title)
        .task(id: window) { await load() }
    }

    private func message(_ text: String, pane: PaneGeometry) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            PageTitleText(kind.title)
            Lens(options: MetricWindow.allCases, selection: $window, title: \.title).padding(.top, -10)
            Text(text).typeRole(.rowNote).foregroundStyle(Theme.Palette.ink2).padding(.top, 16)
        }
        .padding(.leading, pane.leadingEdge)
        .padding(.top, pane.titleTop)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @MainActor
    private func load(retrying: Bool = false) async {
        generation += 1
        let mine = generation
        // A retry keeps the failure up, its button busy, until the answer is in.
        if !retrying { phase = .loading }
        do {
            let loaded = try await MetricHistoryLoader.load(kind: kind, window: window, api: api)
            guard mine == generation else { return }
            let today = CalendarDay(key: ChartDate.key(Date())) ?? CalendarDay(year: 1970, month: 1, day: 1)
            if let model = MetricHistoryBuilder.build(kind: kind, window: window, series: loaded.series,
                                                      related: loaded.related, today: today, locale: .current) {
                phase = .loaded(model)
            } else {
                phase = .empty
            }
        } catch {
            guard mine == generation, !Task.isCancelled, !APIError.isCancellation(error) else { return }
            phase = .failed(LoadFailure(error))
        }
    }
}

/// Fetches the endpoint a metric lives on and picks its series.
enum MetricHistoryLoader {
    struct Loaded {
        var series: MetricSeries
        var related: [MetricHistoryBuilder.Related]
    }

    static func load(kind: MetricKind, window: MetricWindow, api: APIClient) async throws -> Loaded {
        switch kind {
        case .recovery, .hrv, .rhr:
            let p = try await RecoveryService(api: api).load(range: window.range)
            return recovery(kind: kind, payload: p)
        case .sleep:
            let p = try await SleepService(api: api).load(range: window.range)
            let hours = MetricSeries(points: p.durationTrend.compactMap { point in
                guard let h = point.rawHours, h > 0, let day = CalendarDay(key: point.date) else { return nil }
                return MetricPoint(day: day, value: h)
            }, unit: "h", decimals: 1, isDuration: true)
            let performance = MetricSeries(trend: p.performanceTrend, unit: "%")
            return Loaded(series: hours, related: [.init(label: "Sleep performance", series: performance)])
        case .strain:
            let p = try await StrainService(api: api).load(range: window.range)
            return Loaded(series: MetricSeries(trend: p.strainTrend, unit: nil, decimals: 1),
                          related: [.init(label: "Average heart rate", series: MetricSeries(trend: p.avgHrTrend, unit: "bpm"))])
        case .steps:
            let p = try await StepsService(api: api).load(range: window.range)
            return Loaded(series: MetricSeries(trend: p.stepsTrend, unit: nil), related: [])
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
        switch kind {
        case .recovery:
            return Loaded(series: score, related: [
                .init(label: "Heart rate variability", series: hrv), .init(label: "Resting heart rate", series: rhr),
                .init(label: "Blood oxygen", series: spo2)])
        case .hrv:
            return Loaded(series: hrv, related: [.init(label: "Recovery", series: score), .init(label: "Resting heart rate", series: rhr)])
        default:
            return Loaded(series: rhr, related: [.init(label: "Recovery", series: score), .init(label: "Heart rate variability", series: hrv)])
        }
    }
}
