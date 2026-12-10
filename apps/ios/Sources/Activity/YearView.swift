import SwiftUI

/// The year: sessions as the hero, records with their dates as rows, weekly
/// sessions as ground with a month ruler.
struct YearScreen: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.drawsPageTitle) private var drawsPageTitle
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
        // One figure column for the whole page, as wide as its widest figure
        // ("10.85 mi"), so no figure runs into its label.
        .marginFigures(allRows.map { .value($0.figure, unit: $0.unit) },
                       rowWidth: pane.rightWidth ?? pane.columns.map { $0.leading.upperBound - $0.leading.lowerBound }
                           ?? pane.leftWidth,
                       base: pane.figureColumn)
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
                                       layout: layout, sigma: LandformShape.Sigma.weekly, partialLast: model.partialLast,
                                       scaleFloor: 0)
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
        // A month that starts at the ground's last week ("D" on December 10)
        // has no room after its tick: its letter rests on the trailing text
        // edge, with no tick, instead of running off the page.
        let lastLetterX = pane.leftPage.upperBound - LandformShape.chartLabelSize("M", dynamicTypeSize).width
        return ZStack(alignment: .topLeading) {
            ForEach(Array(model.months.enumerated()), id: \.offset) { index, mark in
                let x = layout.startX + CGFloat(mark.weekPosition) * step
                let atEdge = x + 8 > lastLetterX
                if index > 0, !atEdge {
                    Canvas { context, _ in
                        var tick = Path()
                        tick.move(to: CGPoint(x: x, y: height - 78 - layout.labelLift))
                        tick.addLine(to: CGPoint(x: x, y: height))
                        context.stroke(tick, with: .color(Theme.Palette.ink3),
                                       style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [0.1, 5]))
                    }
                }
                Text(mark.letter)
                    .typeRole(.chartLabel)
                    .foregroundStyle(Theme.Palette.ink2)
                    .offset(x: index == 0 ? layout.startX : min(x + 8, lastLetterX), y: height - 45 - layout.labelLift)
            }
        }
        .groundFootLabel(lifted: layout.labelLift > 0)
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
                        heroBlock.padding(.top, pane.heroTop - (pane.titleTop + pane.titleBlockHeight))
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
                    .frame(minHeight: heroTop - top, alignment: .topLeading)
                HStack(alignment: .lastTextBaseline, spacing: PaneGeometry.columnGap) {
                    HeroFigureView(figure: model.hero.figure, unit: nil, size: heroSize)
                        .frame(width: pane.portraitHeroColumn(figure: model.hero.figure, unit: nil, size: heroSize,
                                                              minimum: widthOne),
                               alignment: .leading)
                    caption.frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(width: pane.leftWidth, alignment: .leading)
                HStack(alignment: .top, spacing: PaneGeometry.columnGap) {
                    rows(columnRows.0).frame(width: widthOne, alignment: .topLeading)
                    rows(columnRows.1).frame(width: widthOne, alignment: .topLeading)
                }
                .padding(.top, max(24, (pane.lowerPageTop ?? 507) - (heroTop + heroSize)))
            }
            .padding(.leading, pane.leftPage.lowerBound)
            .padding(.top, top)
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

    /// One column: the title, the hero and every record, in a window over the
    /// ground, which is fixed to the foot of the pane. At rest the window ends
    /// on a whole row above the ridge; scrolling sinks the ground away, so the
    /// rest of the records are read on the whole page and no band of ground
    /// sits between two groups of them. At accessibility text sizes nothing
    /// is pinned and the ground is left out.
    @ViewBuilder
    private var folded: some View {
        let compact = pane.size.height < 700
        let column = VStack(alignment: .leading, spacing: 0) {
            PageTitleView(title: "Year", subtitle: yearText)
            heroBlock
                .padding(.top, compact ? 8 : 20)
                .reportsRestingBottom(true)
            rows(allRows, resting: true).padding(.top, compact ? 16 : 24)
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
                ground(size: size)
            } content: {
                column.padding(.bottom, PaneGeometry.capsuleBottomInset)
            }
            // The ground runs under the rail to the display's edge.
            .ignoresSafeArea(.container, edges: .horizontal)
        }
    }

    // MARK: Pieces

    /// Every record in reading order: training, then consistency.
    private var allRows: [YearModel.Row] { model.records + model.consistency }

    private var yearText: String {
        // "Sessions in 2026." -> "2026"
        model.hero.lead.split(separator: " ").last.map { $0.trimmingCharacters(in: .punctuationCharacters) } ?? ""
    }

    private var heroBlock: some View {
        VStack(alignment: .leading, spacing: pane.heroCaptionGap) {
            HeroFigureView(figure: model.hero.figure, unit: nil, size: pane.activityHeroSize(for: model.hero.figure))
            caption.frame(maxWidth: dynamicTypeSize.isAccessibilitySize ? .infinity : 356, alignment: .leading)
        }
    }

    private var caption: some View {
        HeroCaptionView(lead: model.hero.lead, rest: model.hero.rest, quiet: model.hero.quiet)
    }

    /// `resting` marks each row's foot as a place the folded window may rest.
    private func rows(_ rows: [YearModel.Row], resting: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(rows) { row in
                MarginRow(figure: .value(row.figure, unit: row.unit), label: row.label, note: row.note)
                    .reportsRestingBottom(resting)
            }
        }
    }
}

/// Loads what the Year page needs: the weeks of the year, the records and the
/// 90-day bests.
struct YearView: View {
    let store: ActivityStore

    @Environment(\.api) private var api
    @State private var model: YearModel?

    var body: some View {
        PaneReader { pane in
            Group {
                if let model {
                    TitledPane(pane: pane) { YearScreen(model: model, pane: $0) }
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .background(Theme.Palette.canvas)
        .pageTitle("Year")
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
        let (year, records, units) = (store.year, store.records, store.units)
        // A year of weeks is walked several times to build the page: off the
        // main actor, so opening Year does not hold up the push.
        model = await Task.detached(priority: .userInitiated) {
            YearBuilder.build(year: year, records: records, weeks: allWeeks, statsRecords: statsRecords,
                              units: units, today: today, locale: .current)
        }.value
    }
}
