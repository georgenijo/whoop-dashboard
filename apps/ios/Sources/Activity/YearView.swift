import SwiftUI

/// The year: sessions as the hero, records with their dates as rows, weekly
/// sessions as ground with a month ruler.
struct YearScreen: View {
    let model: YearModel
    let pane: PaneGeometry

    var body: some View {
        Group {
            switch pane.pose {
            case .landscape: landscape
            case .portrait: portrait
            case .folded: folded
            }
        }
        .environment(\.paneGeometry, pane)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: Ground

    private func ground(size: CGSize) -> some View {
        let frame = CGSize(width: pane.pose == .landscape ? pane.bleedTrailing : size.width, height: size.height)
        // The first week starts at the pane's edge, not 24 pt past it, so the
        // January mark and the first weeks stay on the page.
        var layout = LandformShape.Layout.pane(pane, frame: frame)
        layout.startX = 0
        let shape = LandformShape.make(samples: model.samples, days: max(model.weeks, 2), average: model.average, layout: layout)
        return ZStack(alignment: .topLeading) {
            Landform(shape: shape, fill: .ground, averageLabel: model.averageLabel, startLabel: nil, endLabel: nil,
                     leadingEdge: pane.leftPage.lowerBound, trailingEdge: pane.leftPage.upperBound)
            monthRuler(layout: layout, height: size.height)
        }
    }

    /// Dotted ticks and the first letter of each month, along the foot of the ground.
    private func monthRuler(layout: LandformShape.Layout, height: CGFloat) -> some View {
        let step = (layout.nowX - layout.startX) / CGFloat(max(model.weeks - 1, 1))
        return ZStack(alignment: .topLeading) {
            ForEach(Array(model.months.enumerated()), id: \.offset) { _, mark in
                let x = layout.startX + CGFloat(mark.weekPosition) * step
                if x > 8 {
                    Canvas { context, _ in
                        var tick = Path()
                        tick.move(to: CGPoint(x: x, y: height - 78))
                        tick.addLine(to: CGPoint(x: x, y: height))
                        context.stroke(tick, with: .color(Theme.Palette.ink3),
                                       style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [0.1, 5]))
                    }
                }
                Text(mark.letter)
                    .typeRole(.chartLabel)
                    .foregroundStyle(Theme.Palette.ink2)
                    .offset(x: max(x + 8, pane.leftPage.lowerBound * (mark.weekPosition < 0.5 ? 1 : 0)), y: height - 45)
            }
        }
        .allowsHitTesting(false)
    }

    // MARK: Poses

    private var landscape: some View {
        ZStack(alignment: .topLeading) {
            GeometryReader { proxy in ground(size: proxy.size) }
                .ignoresSafeArea(.container, edges: [.bottom, .horizontal])
                .allowsHitTesting(false)
            ScrollView {
                HStack(alignment: .top, spacing: 0) {
                    VStack(alignment: .leading, spacing: 0) {
                        PageTitleView(title: "Year", subtitle: yearText)
                        heroBlock.padding(.top, PaneGeometry.landscapeHeroTop - (pane.titleTop + 64))
                    }
                    .frame(width: pane.leftWidth, alignment: .topLeading)
                    .padding(.top, pane.titleTop)
                    .padding(.leading, pane.leftPage.lowerBound)
                    Spacer(minLength: 0)
                    VStack(alignment: .leading, spacing: 0) {
                        rows(model.records)
                        rows(model.vitals).padding(.top, 24)
                    }
                    .padding(.top, PaneGeometry.landscapeRowsTop)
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
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                PageTitleView(title: "Year", subtitle: yearText)
                HStack(alignment: .lastTextBaseline, spacing: PaneGeometry.columnGap) {
                    HeroFigureView(figure: model.hero.figure, unit: nil, size: pane.heroFigureSize)
                        .frame(width: widthOne, alignment: .leading)
                    caption.frame(width: widthOne, alignment: .leading)
                }
                .padding(.top, PaneGeometry.portraitHeroTop - (pane.titleTop + 64))
                HStack(alignment: .top, spacing: PaneGeometry.columnGap) {
                    VStack(alignment: .leading, spacing: 0) { rows(model.records) }
                        .frame(width: widthOne, alignment: .topLeading)
                    VStack(alignment: .leading, spacing: 0) { rows(model.vitals) }
                        .frame(width: widthOne, alignment: .topLeading)
                }
                .padding(.top, max(24, (pane.lowerPageTop ?? 507) - (PaneGeometry.portraitHeroTop + 168)))
            }
            .padding(.leading, pane.leftPage.lowerBound)
            .padding(.top, pane.titleTop)
            .padding(.bottom, PaneGeometry.portraitGroundReserve)
            .frame(width: pane.size.width, alignment: .topLeading)
            .frame(minHeight: pane.size.height, alignment: .topLeading)
            .background(alignment: .bottom) {
                GeometryReader { proxy in ground(size: proxy.size) }.allowsHitTesting(false)
            }
        }
        .ignoresSafeArea(.container, edges: [.bottom, .horizontal])
        .scrollBounceBehavior(.basedOnSize)
    }

    private var folded: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    PageTitleView(title: "Year", subtitle: yearText)
                    heroBlock.padding(.top, pane.size.height < 700 ? 8 : 20)
                    rows(model.records).padding(.top, 24)
                }
                .padding(.leading, pane.leftPage.lowerBound)
                .padding(.trailing, pane.size.width - pane.leftPage.upperBound)
                .padding(.top, pane.size.height < 700 ? 20 : pane.titleTop)
                rows(model.vitals)
                    .padding(.leading, pane.leftPage.lowerBound)
                    .padding(.trailing, pane.size.width - pane.leftPage.upperBound)
                    .padding(.top, 8)
                Color.clear
                    .frame(width: pane.size.width, height: 250)
                    .background(alignment: .topLeading) {
                        GeometryReader { proxy in ground(size: proxy.size) }
                            .ignoresSafeArea(.container, edges: .horizontal)
                            .allowsHitTesting(false)
                    }
                    .padding(.top, 24)
            }
            .frame(width: pane.size.width, alignment: .topLeading)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    // MARK: Pieces

    private var yearText: String {
        // "Sessions in 2026." -> "2026"
        model.hero.lead.split(separator: " ").last.map { $0.trimmingCharacters(in: .punctuationCharacters) } ?? ""
    }

    private var heroBlock: some View {
        VStack(alignment: .leading, spacing: pane.pose == .folded ? 4 : 10) {
            HeroFigureView(figure: model.hero.figure, unit: nil, size: pane.heroFigureSize)
            caption.frame(maxWidth: 356, alignment: .leading)
        }
    }

    private var caption: some View {
        HeroCaptionView(lead: model.hero.lead, rest: model.hero.rest, quiet: model.hero.quiet)
    }

    private func rows(_ rows: [YearModel.Row]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(rows) { row in
                MarginRow(figure: .value(row.figure, unit: row.unit), label: row.label, note: row.note)
            }
        }
    }
}

/// Loads what the Year page needs: the weeks of the year, the records and the
/// 90-day bests.
struct YearView: View {
    let store: ActivityStore

    @Environment(\.api) private var api
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var model: YearModel?

    var body: some View {
        GeometryReader { viewport in
            let fold = FoldGeometry.measure(viewport)
            let pane = PaneGeometry.resolve(fold: fold, isRegular: sizeClass == .regular)
            Group {
                if let model {
                    YearScreen(model: model, pane: pane)
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .environment(\.foldGeometry, fold)
        }
        .background(Theme.Palette.canvas)
        .ignoresSafeArea(.container, edges: .bottom)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    @MainActor
    private func load() async {
        let api = api
        async let weeks = store.weeksOfYear(api: api)
        async let stats = try? StatsService(api: api).load(range: .d90)
        async let recovery = try? RecoveryService(api: api).load(range: .d90)
        let allWeeks = await weeks
        let statsRecords = await stats?.records ?? []
        let vitals = await recovery.map(Self.vitals)
        let today = CalendarDay(key: store.today) ?? CalendarDay(year: 1970, month: 1, day: 1)
        model = YearBuilder.build(year: store.year, records: store.records, weeks: allWeeks,
                                  statsRecords: statsRecords, vitals: vitals, units: store.units, today: today,
                                  locale: .current)
    }

    static func vitals(_ p: RecoveryPayload) -> YearBuilder.Vitals {
        func points(_ trend: [TrendPoint]) -> [MetricPoint] { MetricSeries(trend: trend, unit: nil).points }
        return .init(bestRecovery: points(p.recoveryTrend).max { $0.value < $1.value },
                     highestHrv: points(p.hrvTrend.points).max { $0.value < $1.value },
                     lowestRhr: points(p.rhrTrend).min { $0.value < $1.value })
    }
}
