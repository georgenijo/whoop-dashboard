import SwiftUI

/// Where a tap in the Activity stack goes.
enum ActivityRoute: Hashable {
    case run(String)
    case metric(MetricKind)
    case year
}

/// A row of the log: the session's own number in the margin (its distance, or
/// its time), then its sport, and its day at the start of the note. Tapping opens the run page.
struct ActivityRowView: View {
    let row: ActivityLogModel.Row
    var interactive = true

    @Environment(\.paneGeometry) private var pane

    /// The figure column: 96 in portrait, 100 in landscape, wide enough for
    /// a distance and its unit ("12.31 km").
    static func figureColumn(_ pane: PaneGeometry?) -> CGFloat? {
        switch pane?.pose {
        case .portrait: return 96
        case .landscape: return 100
        default: return nil
        }
    }

    var body: some View {
        let isQuietRow = row.kind == .quiet
        let figure: MarginRow.Figure = row.figure.map { .value($0, unit: row.figureUnit) } ?? .blank
        let accent = row.kind == .run && row.accentsLabel
        let view = MarginRow(
            figure: figure, label: row.label, note: row.note, emphasized: row.hard, quiet: !row.hard,
            figureColor: isQuietRow ? Theme.Palette.ink2 : Theme.Palette.ink,
            labelColor: isQuietRow ? Theme.Palette.ink2 : (accent ? Theme.Palette.runText : Theme.Palette.ink),
            labelSuffix: row.labelSuffix, figureColumn: Self.figureColumn(pane))
        if interactive, let id = row.openId {
            NavigationLink(value: ActivityRoute.run(id)) { view }
                .buttonStyle(MarginRowButtonStyle())
        } else {
            view
        }
    }
}

/// One past week: its heading, then its sessions.
struct ActivityWeekView: View {
    let week: ActivityLogModel.Week
    var interactive = true
    /// Splits the rows into two columns (portrait spreads put a week in each column).
    var onAppear: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ActivityHeadingView(heading: week.heading, interactive: interactive)
                .padding(.bottom, 14)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(week.rows) { ActivityRowView(row: $0, interactive: interactive) }
            }
        }
        .onAppear(perform: onAppear)
    }
}

struct ActivityHeadingView: View {
    let heading: ActivityLogModel.Heading
    var interactive = true

    var body: some View {
        if interactive, heading.opensRecovery {
            NavigationLink(value: ActivityRoute.metric(.recovery)) { content }
                .buttonStyle(.plain)
                .accessibilityHint("Opens recovery history")
        } else {
            content
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(heading.title)
                .typeRole(.weekHeading)
                .foregroundStyle(Theme.Palette.ink)
                .accessibilityAddTraits(.isHeader)
            if heading.lead != nil || heading.rest != nil || heading.quiet != nil {
                VStack(alignment: .leading, spacing: 2) {
                    if let lead = heading.lead {
                        let leadText = Text(lead).fontWeight(.semibold)
                        if let rest = heading.rest { Text("\(leadText)\(rest)") } else { leadText }
                    }
                    if let quiet = heading.quiet {
                        Text(quiet).foregroundStyle(Theme.Palette.ink2)
                    }
                }
                .typeRole(.heroCaption)
                .foregroundStyle(Theme.Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// The Activity log, drawn from plain values so it can be rendered in any pose
/// with fixtures. One focal point, the week's figure; the rest is `MarginRow`s
/// and one `Landform`.
///
/// - landscape: the hero on the left page with the landform along its bottom,
///   the week's sessions on the right page; past weeks follow in spreads, one
///   week to a page;
/// - portrait: the hero across the upper page, the sessions in two columns,
///   the landform along the bottom; past weeks follow in two columns;
/// - folded: one column, hero, sessions, the landform, then past weeks.
struct ActivityScreen: View {
    let model: ActivityLogModel
    @Binding var lens: ActivityLens
    let pane: PaneGeometry
    var interactive = true
    /// Holds the ground's scrub on this week of the series with no finger (renders).
    var scrubUnit: Int?
    var onLastWeekAppear: () -> Void = {}
    var hasMore = false
    /// The log of any lens, for the folded pose's pages beside the one in
    /// `model`. Nil shows `model` on every page (previews).
    var modelFor: ((ActivityLens) -> ActivityLogModel)?

    /// The folded pose's page, kept in step with `lens`.
    @State private var pagedLens: ActivityLens?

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

    // MARK: Landform

    private func landform(size: CGSize, of source: ActivityLogModel? = nil) -> some View {
        let frame = CGSize(width: pane.pose == .landscape ? pane.bleedTrailing : size.width, height: size.height)
        let data = (source ?? model).landform
        let shape = data.flatMap {
            LandformShape.make(samples: $0.samples, days: $0.days, average: $0.average, layout: .pane(pane, frame: frame),
                               sigma: LandformShape.Sigma.weekly, partialLast: $0.partialLast)
        }
        return Landform(shape: shape, fill: .run, averageLabel: data?.averageLabel,
                        startLabel: data?.startLabel, endLabel: data?.endLabel,
                        leadingEdge: pane.leftPage.lowerBound, trailingEdge: pane.leftPage.upperBound,
                        scrub: data.flatMap { interactive || scrubUnit != nil ? .init(readings: $0.readings, frozenUnit: scrubUnit) : nil })
    }

    // MARK: Landscape

    private var landscape: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 0) {
                    VStack(alignment: .leading, spacing: 0) {
                        titleBlock
                        heroBlock.padding(.top, PaneGeometry.landscapeHeroTop - (pane.titleTop + PageTitleView<EmptyView>.lensBlockHeight))
                    }
                    .frame(width: pane.leftWidth, alignment: .topLeading)
                    .padding(.top, pane.titleTop)
                    .padding(.leading, pane.leftPage.lowerBound)
                    Spacer(minLength: 0)
                    VStack(alignment: .leading, spacing: 0) { rows(model.heroRows) }
                        .padding(.top, PaneGeometry.landscapeRowsTop)
                        .padding(.bottom, 32)
                        .frame(width: pane.rightWidth, alignment: .topLeading)
                        .padding(.trailing, pane.size.width - (pane.rightPage?.upperBound ?? pane.size.width))
                }
                .frame(width: pane.size.width, alignment: .topLeading)
                .frame(minHeight: pane.size.height, alignment: .topLeading)
                .background(alignment: .bottomLeading) {
                    if model.landform != nil {
                        GeometryReader { proxy in landform(size: proxy.size) }
                            .allowsHitTesting(false)
                    }
                }
                ForEach(Array(stride(from: 0, to: model.history.count, by: 2)), id: \.self) { i in
                    spread(Array(model.history[i..<min(i + 2, model.history.count)]), startingAt: i)
                }
                loadMoreFooter
            }
        }
        .ignoresSafeArea(.container, edges: [.bottom, .horizontal])
        .scrollBounceBehavior(.basedOnSize)
    }

    /// Two weeks side by side: one on each page.
    private func spread(_ weeks: [ActivityLogModel.Week], startingAt index: Int) -> some View {
        HStack(alignment: .top, spacing: 0) {
            weekPage(weeks[0], index: index)
                .frame(width: pane.leftWidth, alignment: .topLeading)
                .padding(.leading, pane.leftPage.lowerBound)
            Spacer(minLength: 0)
            Group {
                if weeks.count > 1 { weekPage(weeks[1], index: index + 1) } else { Color.clear }
            }
            .frame(width: pane.rightWidth, alignment: .topLeading)
            .padding(.trailing, pane.size.width - (pane.rightPage?.upperBound ?? pane.size.width))
        }
        .frame(width: pane.size.width, alignment: .topLeading)
        .padding(.top, 36)
        .padding(.bottom, 24)
    }

    // MARK: Portrait

    private var portrait: some View {
        let columns = pane.columns
        let widthOne = columns.map { $0.leading.upperBound - $0.leading.lowerBound } ?? pane.leftWidth / 2
        let split = Self.splitRows(model.heroRows)
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    titleBlock
                    HStack(alignment: .lastTextBaseline, spacing: PaneGeometry.columnGap) {
                        heroFigure.frame(width: widthOne, alignment: .leading)
                        heroCaption.frame(width: widthOne, alignment: .leading)
                    }
                    .padding(.top, PaneGeometry.portraitHeroTop - (pane.titleTop + PageTitleView<EmptyView>.lensBlockHeight))
                    HStack(alignment: .top, spacing: PaneGeometry.columnGap) {
                        VStack(alignment: .leading, spacing: 0) { rows(split.0) }
                            .frame(width: widthOne, alignment: .topLeading)
                        VStack(alignment: .leading, spacing: 0) { rows(split.1) }
                            .frame(width: widthOne, alignment: .topLeading)
                    }
                    .padding(.top, max(24, (pane.lowerPageTop ?? 507) - (PaneGeometry.portraitHeroTop + 112)))
                }
                .padding(.leading, pane.leftPage.lowerBound)
                .padding(.top, pane.titleTop)
                .padding(.bottom, PaneGeometry.portraitGroundReserve)
                .frame(width: pane.size.width, alignment: .topLeading)
                .frame(minHeight: pane.size.height, alignment: .topLeading)
                .background(alignment: .bottom) {
                    if model.landform != nil {
                        GeometryReader { proxy in landform(size: proxy.size) }
                            .allowsHitTesting(false)
                    }
                }
                ForEach(Array(stride(from: 0, to: model.history.count, by: 2)), id: \.self) { i in
                    let pair = Array(model.history[i..<min(i + 2, model.history.count)])
                    HStack(alignment: .top, spacing: PaneGeometry.columnGap) {
                        weekPage(pair[0], index: i).frame(width: widthOne, alignment: .topLeading)
                        Group {
                            if pair.count > 1 { weekPage(pair[1], index: i + 1) } else { Color.clear }
                        }
                        .frame(width: widthOne, alignment: .topLeading)
                    }
                    .padding(.leading, pane.leftPage.lowerBound)
                    .padding(.top, 36)
                }
                loadMoreFooter
            }
        }
        .ignoresSafeArea(.container, edges: [.bottom, .horizontal])
        .scrollBounceBehavior(.basedOnSize)
    }

    // MARK: Folded

    /// One page per lens, swiped sideways and kept in step with the lens words
    /// at the top (which stay put). A page is one screen: the hero, then a
    /// window of rows that scrolls and ends above the ridge, and the ground
    /// fixed to the pane bottom. The ground never scrolls into the middle of
    /// the list; earlier weeks continue inside the window, under their headings.
    private var folded: some View {
        let compact = pane.size.height < 700
        return GeometryReader { viewport in
            ZStack(alignment: .topLeading) {
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 0) {
                        ForEach(ActivityLens.allCases, id: \.self) { page in
                            foldedPage(page)
                                .frame(width: viewport.size.width, height: pane.size.height, alignment: .topLeading)
                                .id(page)
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.paging)
                // Before the first swipe the page is the lens, so a log opened on Runs starts there.
                .scrollPosition(id: Binding(get: { pagedLens ?? lens }, set: { pagedLens = $0 }))
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize)
                titleBlock
                    .padding(.leading, pane.leftPage.lowerBound)
                    .padding(.top, compact ? 20 : pane.titleTop)
            }
        }
        // The ground runs under the rail to the display's edge.
        .ignoresSafeArea(.container, edges: .horizontal)
        .onChange(of: pagedLens) { _, page in
            if let page, page != lens { lens = page }
        }
        .onChange(of: lens) { _, new in
            if pagedLens != new { withAnimation(.snappy) { pagedLens = new } }
        }
    }

    private func foldedPage(_ page: ActivityLens) -> some View {
        let compact = pane.size.height < 700
        let pageModel = page == lens ? model : (modelFor?(page) ?? model)
        let hasGround = pageModel.landform != nil
        let ridgeTop = pane.size.height - LandformShape.Layout.pane(pane, frame: pane.size).band
        // The window ends above the ridge (or near the foot when there is no ground).
        let bottom = hasGround ? ridgeTop - 8 : pane.size.height - 16
        let heroTop = (compact ? 20 : pane.titleTop) + PageTitleView<EmptyView>.lensBlockHeight + (compact ? 8 : 20)
        return VStack(alignment: .leading, spacing: 0) {
            heroBlock(for: pageModel).padding(.top, heroTop)
            foldedRows(pageModel)
                .padding(.top, compact ? 8 : 12)
                .frame(maxHeight: .infinity)
        }
        .frame(width: pane.leftWidth, height: bottom, alignment: .topLeading)
        .padding(.leading, pane.leftPage.lowerBound)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(alignment: .topLeading) {
            if hasGround {
                GeometryReader { proxy in landform(size: proxy.size, of: pageModel) }
                    .allowsHitTesting(false)
            }
        }
    }

    /// The rows window: this week's sessions, then earlier weeks, cut by a
    /// 20 pt fade at its foot rather than mid-letter.
    private func foldedRows(_ page: ActivityLogModel) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                rows(page.heroRows)
                ForEach(Array(page.history.enumerated()), id: \.element.id) { i, week in
                    weekPage(week, index: i, of: page.history.count).padding(.top, 36)
                }
                loadMoreFooter
            }
            .padding(.bottom, 24)
        }
        .scrollBounceBehavior(.basedOnSize)
        // Rows slide under the hero, not through it: a short fade at the top too.
        .mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 10)
                Rectangle()
            }
        }
        .fadesBottomEdge()
    }

    // MARK: Pieces

    private var titleBlock: some View {
        PageTitleView(title: "Activity") {
            Lens(options: ActivityLens.allCases, selection: $lens, title: \.title)
                .padding(.top, -10)
                .allowsHitTesting(interactive)
        }
    }

    private var heroBlock: some View { heroBlock(for: model) }

    private func heroBlock(for source: ActivityLogModel) -> some View {
        VStack(alignment: .leading, spacing: pane.pose == .folded ? 4 : 10) {
            HeroFigureView(figure: source.hero.figure, unit: source.hero.unit, size: pane.activityHeroSize)
            HeroCaptionView(lead: source.hero.lead, rest: source.hero.rest, quiet: source.hero.quiet)
                .frame(maxWidth: 356, alignment: .leading)
        }
    }

    private var heroFigure: some View {
        HeroFigureView(figure: model.hero.figure, unit: model.hero.unit, size: pane.activityHeroSize)
    }

    private var heroCaption: some View {
        HeroCaptionView(lead: model.hero.lead, rest: model.hero.rest, quiet: model.hero.quiet)
    }

    @ViewBuilder
    private func rows(_ rows: [ActivityLogModel.Row]) -> some View {
        ForEach(rows) { ActivityRowView(row: $0, interactive: interactive) }
    }

    private func weekPage(_ week: ActivityLogModel.Week, index: Int, of count: Int? = nil) -> some View {
        ActivityWeekView(week: week, interactive: interactive) {
            if index == (count ?? model.history.count) - 1 { onLastWeekAppear() }
        }
    }

    @ViewBuilder
    private var loadMoreFooter: some View {
        if hasMore {
            ProgressView()
                .frame(maxWidth: .infinity, minHeight: 60)
                .accessibilityLabel("Loading earlier weeks")
        } else {
            Color.clear.frame(height: 32)
        }
    }

    /// Two columns for portrait, balanced by rows and never splitting a day.
    static func splitRows(_ rows: [ActivityLogModel.Row]) -> ([ActivityLogModel.Row], [ActivityLogModel.Row]) {
        // A day starts where the day changes.
        let starts = rows.indices.filter { $0 == 0 || rows[$0].day != rows[$0 - 1].day }
        var best = rows.count
        var bestGap = Int.max
        for cut in starts + [rows.count] {
            let gap = abs(cut - (rows.count - cut))
            if gap < bestGap { bestGap = gap; best = cut }
        }
        return (Array(rows[..<best]), Array(rows[best...]))
    }
}

extension PaneGeometry {
    /// Portrait: space kept clear under the rows for the ridge and its labels.
    static let portraitGroundReserve: CGFloat = 190

    /// The Activity pages' hero: the pane's, except in portrait, where the
    /// figure shares the upper page with its caption and is 112.
    var activityHeroSize: CGFloat { pose == .portrait ? 112 : heroFigureSize }
}
