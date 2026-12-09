import SwiftUI

/// The year: sessions as the hero, records with their dates as rows, weekly
/// sessions as ground with a month ruler.
struct YearScreen: View {
    let model: YearModel
    let pane: PaneGeometry

    /// Where the first folded screen's rows begin, measured.
    @State private var foldedRowsTop: CGFloat = 330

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

    /// The ground's layout: the first week sits on the text edge, with the
    /// ridge bleeding flat to the left of it.
    private func groundLayout(size: CGSize) -> LandformShape.Layout {
        let frame = CGSize(width: pane.pose == .landscape ? pane.bleedTrailing : size.width, height: size.height)
        var layout = LandformShape.Layout.pane(pane, frame: frame)
        layout.startX = pane.leftPage.lowerBound
        return layout
    }

    private func ground(size: CGSize) -> some View {
        let layout = groundLayout(size: size)
        let shape = LandformShape.make(samples: model.samples, days: max(model.weeks, 2), average: model.average,
                                       layout: layout, sigma: LandformShape.Sigma.weekly, partialLast: model.partialLast)
        return ZStack(alignment: .topLeading) {
            Landform(shape: shape, fill: .ground, averageLabel: model.averageLabel, startLabel: nil, endLabel: nil,
                     leadingEdge: pane.leftPage.lowerBound, trailingEdge: pane.leftPage.upperBound)
            monthRuler(layout: layout, height: size.height)
        }
    }

    /// Dotted ticks and the first letter of each month, along the foot of the
    /// ground. January's letter sits on the text edge; the others follow their tick.
    private func monthRuler(layout: LandformShape.Layout, height: CGFloat) -> some View {
        let step = (layout.nowX - layout.startX) / CGFloat(max(model.weeks - 1, 1))
        return ZStack(alignment: .topLeading) {
            ForEach(Array(model.months.enumerated()), id: \.offset) { index, mark in
                let x = layout.startX + CGFloat(mark.weekPosition) * step
                if index > 0 {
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
                    .offset(x: index == 0 ? layout.startX : x + 8, y: height - 45)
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
                    // Training records, a 24 pt break, then the year's consistency.
                    VStack(alignment: .leading, spacing: 0) {
                        rows(model.records)
                        if !model.consistency.isEmpty {
                            rows(model.consistency).padding(.top, model.records.isEmpty ? 0 : 24)
                        }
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
        let heroSize = pane.activityHeroSize(for: model.hero.figure)
        // Training records on the left, consistency on the right; with only
        // one group, it is split across the two columns.
        let columnRows: ([YearModel.Row], [YearModel.Row]) = {
            if !model.records.isEmpty, !model.consistency.isEmpty { return (model.records, model.consistency) }
            let all = model.records + model.consistency
            let half = (all.count + 1) / 2
            return (Array(all.prefix(half)), Array(all.dropFirst(half)))
        }()
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                PageTitleView(title: "Year", subtitle: yearText)
                HStack(alignment: .lastTextBaseline, spacing: PaneGeometry.columnGap) {
                    HeroFigureView(figure: model.hero.figure, unit: nil, size: heroSize)
                        .frame(width: pane.portraitHeroColumn(figure: model.hero.figure, unit: nil, size: heroSize,
                                                              minimum: widthOne),
                               alignment: .leading)
                    caption.frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(width: pane.leftWidth, alignment: .leading)
                .padding(.top, PaneGeometry.portraitHeroTop - (pane.titleTop + 64))
                HStack(alignment: .top, spacing: PaneGeometry.columnGap) {
                    rows(columnRows.0).frame(width: widthOne, alignment: .topLeading)
                    rows(columnRows.1).frame(width: widthOne, alignment: .topLeading)
                }
                .padding(.top, max(24, (pane.lowerPageTop ?? 507) - (PaneGeometry.portraitHeroTop + heroSize)))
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

    /// The first screen is one pane tall: title, hero and the records that
    /// fit, the ground along its foot; the rest follow.
    private var folded: some View {
        let compact = pane.size.height < 700
        let count = foldedRowCount
        let all = allRows
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    PageTitleView(title: "Year", subtitle: yearText)
                    heroBlock.padding(.top, compact ? 8 : 20)
                    rows(Array(all.prefix(count)))
                        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(Self.foldedBlock)).minY } action: {
                            foldedRowsTop = $0
                        }
                        .padding(.top, compact ? 16 : 24)
                }
                .padding(.leading, pane.leftPage.lowerBound)
                .padding(.trailing, pane.size.width - pane.leftPage.upperBound)
                .padding(.top, compact ? 20 : pane.titleTop)
                .frame(width: pane.size.width, height: max(pane.size.height, 1), alignment: .topLeading)
                .coordinateSpace(name: Self.foldedBlock)
                .background(alignment: .topLeading) {
                    // The ground runs under the rail to the display's edge.
                    GeometryReader { proxy in ground(size: proxy.size) }
                        .ignoresSafeArea(.container, edges: .horizontal)
                        .allowsHitTesting(false)
                }
                if count < all.count {
                    rows(Array(all.dropFirst(count)))
                        .padding(.leading, pane.leftPage.lowerBound)
                        .padding(.trailing, pane.size.width - pane.leftPage.upperBound)
                        .padding(.top, 24)
                        .padding(.bottom, PaneGeometry.capsuleBottomInset)
                }
            }
            .frame(width: pane.size.width, alignment: .topLeading)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private static let foldedBlock = "yearFoldedBlock"

    private var foldedRowCount: Int {
        let bottom = LandformShape.Layout.textFloor(pane, averageLabel: model.averageLabel != nil, gap: 8)
        return FoldedFit.count(rows: allRows.map { FoldedFit.Row(label: $0.label, suffix: nil, note: $0.note) },
                               top: foldedRowsTop, bottom: bottom, pane: pane)
    }

    // MARK: Pieces

    /// Every record in reading order: training, then consistency.
    private var allRows: [YearModel.Row] { model.records + model.consistency }

    private var yearText: String {
        // "Sessions in 2026." -> "2026"
        model.hero.lead.split(separator: " ").last.map { $0.trimmingCharacters(in: .punctuationCharacters) } ?? ""
    }

    private var heroBlock: some View {
        VStack(alignment: .leading, spacing: pane.pose == .folded ? 4 : 10) {
            HeroFigureView(figure: model.hero.figure, unit: nil, size: pane.activityHeroSize(for: model.hero.figure))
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
        .trackScreen("activity.year", tab: "activity")
        .task { await load() }
    }

    @MainActor
    private func load() async {
        let api = api
        async let weeks = store.weeksOfYear(api: api)
        async let stats = try? StatsService(api: api).load(range: .d90)
        let allWeeks = await weeks
        let statsRecords = await stats?.records ?? []
        let today = CalendarDay(key: store.today) ?? CalendarDay(year: 1970, month: 1, day: 1)
        model = YearBuilder.build(year: store.year, records: store.records, weeks: allWeeks,
                                  statsRecords: statsRecords, units: store.units, today: today,
                                  locale: .current)
    }
}
