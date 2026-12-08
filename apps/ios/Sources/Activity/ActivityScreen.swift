import SwiftUI

/// Where a tap in the Activity stack goes.
enum ActivityRoute: Hashable {
    case run(String)
    case metric(MetricKind)
    case year
}

/// A row of the log: the date (or nothing, on a day's later rows) in the
/// margin, then the session. Tapping opens the run page.
struct ActivityRowView: View {
    let row: ActivityLogModel.Row
    var interactive = true

    @Environment(\.paneGeometry) private var pane

    /// The date column: 84 in portrait, 88 in landscape, so a run's label
    /// ("Longest run yet, 6.80 mi") stays on one line.
    static func figureColumn(_ pane: PaneGeometry?) -> CGFloat? {
        switch pane?.pose {
        case .portrait: return 84
        case .landscape: return 88
        default: return nil
        }
    }

    var body: some View {
        let isQuietRow = row.kind == .quiet
        let figure: MarginRow.Figure = row.dayNumber.map { .value($0, unit: row.weekday) } ?? .blank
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
    var onLastWeekAppear: () -> Void = {}
    var hasMore = false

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

    // MARK: Landform

    private func landform(size: CGSize) -> some View {
        let frame = CGSize(width: pane.pose == .landscape ? pane.bleedTrailing : size.width, height: size.height)
        let data = model.landform
        let shape = data.flatMap {
            LandformShape.make(samples: $0.samples, days: $0.days, average: $0.average, layout: .pane(pane, frame: frame),
                               sigma: LandformShape.Sigma.weekly, partialLast: $0.partialLast)
        }
        return Landform(shape: shape, fill: .run, averageLabel: data?.averageLabel,
                        startLabel: data?.startLabel, endLabel: data?.endLabel,
                        leadingEdge: pane.leftPage.lowerBound, trailingEdge: pane.leftPage.upperBound)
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

    /// The first screen is one pane tall: title, hero and the rows that fit,
    /// with the ground along its foot. The rest of the week's rows follow it,
    /// then the earlier weeks.
    private var folded: some View {
        let compact = pane.size.height < 700
        let hasGround = model.landform != nil
        let count = hasGround ? foldedRowCount : model.heroRows.count
        let first = Array(model.heroRows.prefix(count))
        let rest = Array(model.heroRows.dropFirst(count))
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    titleBlock
                    heroBlock.padding(.top, compact ? 8 : 20)
                    VStack(alignment: .leading, spacing: 0) { rows(first) }
                        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(Self.foldedBlock)).minY } action: {
                            foldedRowsTop = $0
                        }
                        .padding(.top, compact ? 16 : 24)
                }
                .padding(.leading, pane.leftPage.lowerBound)
                .padding(.trailing, pane.size.width - pane.leftPage.upperBound)
                .padding(.top, compact ? 20 : pane.titleTop)
                .frame(width: pane.size.width, height: hasGround ? max(pane.size.height, 1) : nil, alignment: .topLeading)
                .coordinateSpace(name: Self.foldedBlock)
                .background(alignment: .topLeading) {
                    if hasGround {
                        // The ground runs under the rail to the display's edge.
                        GeometryReader { proxy in landform(size: proxy.size) }
                            .ignoresSafeArea(.container, edges: .horizontal)
                            .allowsHitTesting(false)
                    }
                }
                if !rest.isEmpty {
                    VStack(alignment: .leading, spacing: 0) { rows(rest) }
                        .padding(.leading, pane.leftPage.lowerBound)
                        .padding(.trailing, pane.size.width - pane.leftPage.upperBound)
                        .padding(.top, 24)
                }
                ForEach(Array(model.history.enumerated()), id: \.element.id) { i, week in
                    weekPage(week, index: i)
                        .padding(.leading, pane.leftPage.lowerBound)
                        .padding(.trailing, pane.size.width - pane.leftPage.upperBound)
                        .padding(.top, 36)
                }
                loadMoreFooter
            }
            .frame(width: pane.size.width, alignment: .topLeading)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private static let foldedBlock = "activityFoldedBlock"

    /// How many of the week's rows fit above the ground on the first screen.
    private var foldedRowCount: Int {
        let ridgeTop = pane.size.height - LandformShape.Layout.pane(pane, frame: pane.size).band
        return FoldedFit.count(rows: model.heroRows.map { FoldedFit.Row(label: $0.label, suffix: $0.labelSuffix, note: $0.note) },
                               top: foldedRowsTop, bottom: ridgeTop - 8, pane: pane,
                               figureColumn: ActivityRowView.figureColumn(pane))
    }

    // MARK: Pieces

    private var titleBlock: some View {
        PageTitleView(title: "Activity") {
            Lens(options: ActivityLens.allCases, selection: $lens, title: \.title)
                .padding(.top, -10)
                .allowsHitTesting(interactive)
        }
    }

    private var heroBlock: some View {
        VStack(alignment: .leading, spacing: pane.pose == .folded ? 4 : 10) {
            heroFigure
            heroCaption.frame(maxWidth: 356, alignment: .leading)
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

    private func weekPage(_ week: ActivityLogModel.Week, index: Int) -> some View {
        ActivityWeekView(week: week, interactive: interactive) {
            if index == model.history.count - 1 { onLastWeekAppear() }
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
        // A day starts where a row carries its date.
        let starts = rows.indices.filter { rows[$0].dayNumber != nil || $0 == 0 }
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
