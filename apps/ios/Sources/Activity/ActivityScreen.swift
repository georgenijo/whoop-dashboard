import SwiftUI
import UIKit

/// Where a tap in the Activity stack goes.
enum ActivityRoute: Hashable {
    case run(String)
    case metric(MetricKind, day: CalendarDay? = nil)
    case year
}

/// A row of the log, on three rails:
///
/// - a 48 pt leading column: a 36 pt box holding the stacked date (the day
///   number, 20.5 pt rounded semibold, its cap height level with the title's,
///   and the weekday in 11.5 pt `ink2` under it), then a 12 pt gutter. A day's
///   later rows leave the column empty, so every title sits on one rail;
/// - the title and, under it in `ink2`, the duration and anything worth
///   saying about the session ("1h 11m · your longest run yet");
/// - the strain, quiet and right-aligned on the title's baseline, flush with
///   the trailing edge.
///
/// Tapping opens the run page.
struct ActivityRowView: View {
    let row: ActivityLogModel.Row
    var interactive = true
    /// Only rows that can sit above the first screen's resting floor need to
    /// report their bottom edge; deeper history rows skip the GeometryReader.
    var reportsResting = true

    @Environment(\.paneGeometry) private var pane
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// The date box and the gutter after it: the leading column is 48.
    static let dateBox: CGFloat = 36
    static let dateGutter: CGFloat = 12
    static var leadingColumn: CGFloat { dateBox + dateGutter }
    /// Room the trailing strain ("strain 18.3") takes, for measuring how rows wrap.
    static let trailingReserve: CGFloat = 92

    static let dayNumberSize: CGFloat = 20.5
    static let weekdaySize: CGFloat = 11.5
    static let strainSize: CGFloat = 14

    var body: some View {
        if interactive, let id = row.openId {
            NavigationLink(value: ActivityRoute.run(id)) { content }
                .buttonStyle(MarginRowButtonStyle())
        } else if interactive, let kind = row.dailyMetric, let date = row.day, let day = CalendarDay(key: date) {
            NavigationLink(value: ActivityRoute.metric(kind, day: day)) { content }
                .buttonStyle(MarginRowButtonStyle())
                .accessibilityIdentifier("activity-steps-\(date)")
        } else {
            content
        }
    }

    // MARK: Layout

    private var isQuiet: Bool { row.kind == .quiet }

    private var content: some View {
        let metrics = Metrics.cached(dynamicTypeSize: dynamicTypeSize)
        return Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 2) {
                    if row.dayNumber != nil { dateBlock(metrics) }
                    titleBlock
                    if let strain = row.strain { strainText(strain, metrics) }
                }
            } else {
                HStack(alignment: .top, spacing: 0) {
                    dateBlock(metrics)
                        .frame(width: Self.dateBox)
                        // The day number's cap height sits level with the title's.
                        .offset(y: metrics.dateTop)
                        .padding(.trailing, Self.dateGutter)
                    titleBlock
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let strain = row.strain {
                        strainText(strain, metrics)
                            // On the title's baseline.
                            .padding(.top, max(0, metrics.strainTop))
                            .padding(.leading, 8)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: pane?.rowMinHeight ?? 58, alignment: .topLeading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .reportsRestingBottom(reportsResting && (pane.map { $0.pose != .landscape } ?? false))
    }

    @ViewBuilder
    private func dateBlock(_ metrics: Metrics) -> some View {
        if let day = row.dayNumber, dynamicTypeSize.isAccessibilitySize {
            // One line, as wide as it needs: "7 Mon" is never cut to "M…".
            HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.xs) {
                Text(day)
                    .font(.system(size: metrics.daySize, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(isQuiet ? Theme.Palette.ink2 : Theme.Palette.ink)
                if let weekday = row.weekday {
                    Text(weekday)
                        .font(.system(size: metrics.weekdaySize, weight: .medium))
                        .foregroundStyle(Theme.Palette.ink2)
                }
            }
            .lineLimit(1)
            .fixedSize()
        } else if let day = row.dayNumber {
            VStack(spacing: 1) {
                Text(day)
                    .font(.system(size: metrics.daySize, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(isQuiet ? Theme.Palette.ink2 : Theme.Palette.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if let weekday = row.weekday {
                    Text(weekday)
                        .font(.system(size: metrics.weekdaySize, weight: .medium))
                        .foregroundStyle(Theme.Palette.ink2)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
            .frame(width: Self.dateBox)
        } else {
            // A day's later rows: the column stays, empty.
            Color.clear.frame(width: Self.dateBox, height: 0)
        }
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 1) {
            labelText
            if let note = row.note {
                Text(note)
                    .typeRole(.rowNote)
                    .foregroundStyle(Theme.Palette.ink2)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
            }
        }
    }

    private var labelText: some View {
        let accent = row.kind == .run && row.accentsLabel
        return Text(row.label)
            .fontWeight(row.hard ? .bold : .regular)
            .typeRole(.rowLabel)
            .foregroundStyle(isQuiet ? Theme.Palette.ink2 : (accent ? Theme.Palette.runText : Theme.Palette.ink))
            .fixedSize(horizontal: false, vertical: true)
    }

    private func strainText(_ strain: String, _ metrics: Metrics) -> some View {
        Text(strain)
            .font(.system(size: metrics.strainSize, weight: .medium, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(Theme.Palette.ink2)
            .lineLimit(1)
            .fixedSize()
    }

    /// Sizes at the current text size, and the offsets that put the day
    /// number's cap height and the strain's baseline on the title's line.
    private struct Metrics {
        var daySize: CGFloat
        var weekdaySize: CGFloat
        var strainSize: CGFloat
        /// Offset of the date block from the row top.
        var dateTop: CGFloat
        /// Offset of the strain from the row top.
        var strainTop: CGFloat

        private struct CacheKey: Hashable {
            let dynamicType: DynamicTypeSize
            let density: Theme.Density
        }
        private static let cacheLock = NSLock()
        private static var cache: [CacheKey: Metrics] = [:]

        static func cached(dynamicTypeSize: DynamicTypeSize) -> Metrics {
            let key = CacheKey(dynamicType: dynamicTypeSize, density: Theme.TypeScale.shared.density)
            cacheLock.lock()
            if let hit = cache[key] { cacheLock.unlock(); return hit }
            cacheLock.unlock()
            let built = Metrics(dynamicTypeSize: dynamicTypeSize)
            cacheLock.lock()
            if cache.count > 64 { cache.removeAll(keepingCapacity: true) }
            cache[key] = built
            cacheLock.unlock()
            return built
        }

        init(dynamicTypeSize: DynamicTypeSize) {
            let density = Theme.TypeScale.shared.density
            daySize = FontMetricsCache.scaledValue(ActivityRowView.dayNumberSize, textStyle: .title3,
                                                   dynamicTypeSize: dynamicTypeSize, density: density)
            weekdaySize = FontMetricsCache.scaledValue(ActivityRowView.weekdaySize, textStyle: .caption1,
                                                       dynamicTypeSize: dynamicTypeSize, density: density)
            strainSize = FontMetricsCache.scaledValue(ActivityRowView.strainSize, textStyle: .subheadline,
                                                      dynamicTypeSize: dynamicTypeSize, density: density)

            let role = Theme.TypeRole.rowLabel
            let label = role.uiFont(pointSize: role.scaledSize(dynamicTypeSize))
            // The role pads half its extra leading above the first line.
            let labelBaseline = role.extraLeading(dynamicTypeSize) / 2 + label.ascender
            let labelCapTop = labelBaseline - label.capHeight
            let day = FontMetricsCache.uiFont(pointSize: daySize, weight: .semibold, rounded: true)
            dateTop = labelCapTop - (day.ascender - day.capHeight)
            strainTop = labelBaseline - FontMetricsCache.uiFont(pointSize: strainSize, weight: .medium, rounded: true).ascender
        }
    }
}

/// The hero's short lines: "Last week" (and, after it, what that week has to
/// add: "No runs yet."), a quiet "5 sessions · 6h 35m", on the year's biggest
/// running week a quiet line saying so, and last "Nothing yet this week."
/// when the figure is last week's.
struct ActivityHeroCaption: View {
    let hero: ActivityLogModel.Hero

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            firstLine.foregroundStyle(Theme.Palette.ink)
            if let quiet = hero.quiet {
                Text(HeroCaptionView.bound(quiet)).foregroundStyle(Theme.Palette.ink2)
            }
            if let note = hero.note {
                Text(note).foregroundStyle(Theme.Palette.ink2)
            }
            if let after = hero.after {
                Text(after).foregroundStyle(Theme.Palette.ink2)
            }
        }
        .typeRole(.heroCaption)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    private var firstLine: Text {
        guard let rest = hero.rest else { return Text(hero.lead).fontWeight(.semibold) }
        return Text("\(Text(hero.lead + ".").fontWeight(.semibold)) \(rest)")
    }
}

/// One past week: its heading, then its sessions.
struct ActivityWeekView: View {
    let week: ActivityLogModel.Week
    var interactive = true
    var reportsResting = true
    var onAppear: () -> Void = {}

    @Environment(\.paneGeometry) private var pane

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ActivityHeadingView(heading: week.heading, interactive: interactive)
                .reportsRestingBottom(reportsResting && (pane.map { $0.pose != .landscape } ?? false), heading: true)
                .padding(.bottom, Theme.Spacing.sm)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(week.rows) { ActivityRowView(row: $0, interactive: interactive, reportsResting: reportsResting) }
            }
        }
        .onAppear(perform: onAppear)
    }
}

/// A week's heading: "November 23 to 29", and one quiet line,
/// "4 sessions · 8.7 mi · recovery 58%".
struct ActivityHeadingView: View {
    let heading: ActivityLogModel.Heading
    var interactive = true

    var body: some View {
        if interactive, let metric = heading.opens {
            NavigationLink(value: ActivityRoute.metric(metric)) { content }
                .buttonStyle(.plain)
                .accessibilityHint("Opens \(metric.title.lowercased()) history")
        } else {
            content
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(heading.title)
                .typeRole(.weekHeading)
                .foregroundStyle(Theme.Palette.ink)
                .accessibilityAddTraits(.isHeader)
            if let summary = heading.summary {
                Text(summary)
                    .typeRole(.rowNote)
                    .foregroundStyle(Theme.Palette.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// The Activity log, drawn from plain values so it can be rendered in any pose
/// with fixtures. One focal point, the week's figure; the rest is rows and one
/// `Landform`.
///
/// - landscape: the left page is pinned (title, lens, hero and the 12-week
///   landform along its foot); the right page scrolls on its own through one
///   continuous log, the hero week's rows first, then each earlier week under
///   a compact heading;
/// - portrait: the upper page is pinned (title, lens, hero); the lower page
///   scrolls the sessions and the past weeks in two columns, in a window over
///   the landform along the bottom;
/// - folded: one column, hero, sessions, the landform, then past weeks.
struct ActivityScreen: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// The folded page's title and lens, measured: the lens wraps onto a
    /// second line at larger text, and the log starts under whatever it takes.
    @State private var foldedTitleHeight: CGFloat = 0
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

    /// Keeps the landscape log's scroll view off the rail's safe area.
    private static let railClearance: CGFloat = 1
    /// Space between one week's last row and the next week's heading.
    private static let weekBreak: CGFloat = 32

    var body: some View {
        #if DEBUG
        let _ = FrameRateProbe.shared.noteActivityBody()
        #endif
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

    /// Where the right page's scroll view starts: the fold band's far edge,
    /// so the whole right page scrolls.
    private var logScrollLeading: CGFloat {
        if let band = pane.band { return band.upperBound }
        return (pane.rightPage?.lowerBound ?? pane.size.width / 2) - PaneGeometry.pageGap
    }

    private var landscape: some View {
        let scrollLeading = logScrollLeading
        // One point short of the container's edge: a scroll view touching the
        // safe area is extended under the rail by SwiftUI, indicator and all.
        let scrollWidth = max(0, pane.size.width - scrollLeading - Self.railClearance)
        let contentLeading = max(0, (pane.rightPage?.lowerBound ?? scrollLeading) - scrollLeading)
        return ZStack(alignment: .topLeading) {
            // The left page never scrolls: the landform stays on its foot.
            if model.landform != nil {
                GeometryReader { proxy in landform(size: proxy.size) }
                    .allowsHitTesting(false)
            }
            VStack(alignment: .leading, spacing: 0) {
                titleBlock
                heroBlock.padding(.top, pane.heroTop - (pane.titleTop + pane.lensBlockHeight))
            }
            .frame(width: pane.leftWidth, alignment: .topLeading)
            .padding(.top, pane.titleTop)
            .padding(.leading, pane.leftPage.lowerBound)

            // The right page: one continuous log, newest first.
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    rows(model.heroRows)
                    ForEach(Array(model.history.enumerated()), id: \.element.id) { i, week in
                        weekPage(week, index: i).padding(.top, Self.weekBreak)
                    }
                    loadMoreFooter
                }
                .padding(.top, pane.rowsTop)
                .padding(.leading, contentLeading)
                .padding(.trailing, PaneGeometry.landscapeTrailing)
                .padding(.bottom, 24)
                .frame(width: scrollWidth, alignment: .topLeading)
            }
            .scrollBounceBehavior(.basedOnSize)
            .ignoresSafeArea(.container, edges: .bottom)
            .frame(width: scrollWidth)
            .frame(maxHeight: .infinity, alignment: .top)
            .padding(.leading, scrollLeading)
        }
        .frame(width: pane.size.width, height: pane.size.height, alignment: .topLeading)
    }

    // MARK: Portrait

    /// The upper page is pinned, as landscape's left page is: the title, the
    /// lens and the week's figure. The lower page is a window over the ground
    /// that scrolls the log in two columns, this week's sessions and then
    /// each earlier week, so a week with nothing in it yet starts on the last
    /// one that has, instead of leaving the lower page empty above the ridge.
    /// At rest the window ends on a whole row above the ridge; scrolling sinks
    /// the ground away and the log takes the page down to the tab bar.
    ///
    /// At accessibility text sizes nothing is pinned (`portraitFlowing`).
    @ViewBuilder
    private var portrait: some View {
        if dynamicTypeSize.isAccessibilitySize {
            portraitFlowing
        } else {
            let widthOne = portraitColumnWidth
            let heroSize = pane.activityHeroSize(for: model.hero.figure)
            let floor: CGFloat? = model.landform == nil ? nil : LandformShape.Layout.textFloor(
                pane, averageLabel: model.landform?.averageLabel != nil,
                gap: WholeRows.groundGap(dynamicTypeSize), dynamicTypeSize: dynamicTypeSize)
            ZStack(alignment: .topLeading) {
                GroundedScroll(pane: pane, top: pane.lowerPageTop ?? 507, floor: floor) { size in
                    landform(size: size)
                } content: {
                    portraitLog(widthOne: widthOne)
                        .frame(width: pane.leftWidth, alignment: .topLeading)
                        .padding(.leading, pane.leftPage.lowerBound)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                // The ground runs to the display's edges, under the tab bar.
                .ignoresSafeArea(.container, edges: [.horizontal, .bottom])
                VStack(alignment: .leading, spacing: 0) {
                    titleBlock
                    HStack(alignment: .lastTextBaseline, spacing: PaneGeometry.columnGap) {
                        // A wide figure ("16.4 mi") takes the room it needs; the caption keeps the rest.
                        heroFigure.frame(width: pane.portraitHeroColumn(figure: model.hero.figure, unit: model.hero.unit,
                                                                        size: heroSize, minimum: widthOne),
                                         alignment: .leading)
                        heroCaption.frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.top, PaneGeometry.portraitHeroTop - (pane.titleTop + pane.lensBlockHeight))
                }
                .frame(width: pane.leftWidth, alignment: .topLeading)
                .padding(.leading, pane.leftPage.lowerBound)
                .padding(.top, pane.titleTop)
            }
            .frame(width: pane.size.width, height: pane.size.height, alignment: .topLeading)
        }
    }

    private var portraitColumnWidth: CGFloat {
        pane.columns.map { $0.leading.upperBound - $0.leading.lowerBound } ?? pane.leftWidth / 2
    }

    /// What portrait's lower page scrolls: this week's sessions in two
    /// columns, then the earlier weeks two abreast.
    private func portraitLog(widthOne: CGFloat) -> some View {
        let split = Self.splitRows(model.heroRows)
        return LazyVStack(alignment: .leading, spacing: 0) {
            if !model.heroRows.isEmpty {
                HStack(alignment: .top, spacing: PaneGeometry.columnGap) {
                    VStack(alignment: .leading, spacing: 0) { rows(split.0) }
                        .frame(width: widthOne, alignment: .topLeading)
                    VStack(alignment: .leading, spacing: 0) { rows(split.1) }
                        .frame(width: widthOne, alignment: .topLeading)
                }
            }
            ForEach(Array(stride(from: 0, to: model.history.count, by: 2)), id: \.self) { i in
                weekPair(from: i, widthOne: widthOne)
                    .padding(.top, i == 0 && model.heroRows.isEmpty ? 0 : Theme.Spacing.xxl)
            }
            loadMoreFooter
        }
    }

    /// Two earlier weeks side by side, the newer on the left.
    private func weekPair(from i: Int, widthOne: CGFloat) -> some View {
        let pair = Array(model.history[i..<min(i + 2, model.history.count)])
        return HStack(alignment: .top, spacing: PaneGeometry.columnGap) {
            weekPage(pair[0], index: i).frame(width: widthOne, alignment: .topLeading)
            Group {
                if pair.count > 1 { weekPage(pair[1], index: i + 1) } else { Color.clear }
            }
            .frame(width: widthOne, alignment: .topLeading)
        }
    }

    /// The accessibility-size page: one scroll, with the ground at the foot
    /// of its first screen.
    private var portraitFlowing: some View {
        let widthOne = portraitColumnWidth
        let split = Self.splitRows(model.heroRows)
        let heroSize = pane.activityHeroSize(for: model.hero.figure)
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    titleBlock
                    HStack(alignment: .lastTextBaseline, spacing: PaneGeometry.columnGap) {
                        // A wide figure ("16.4 mi") takes the room it needs; the caption keeps the rest.
                        heroFigure.frame(width: pane.portraitHeroColumn(figure: model.hero.figure, unit: model.hero.unit,
                                                                        size: heroSize, minimum: widthOne),
                                         alignment: .leading)
                        heroCaption.frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(width: pane.leftWidth, alignment: .leading)
                    .padding(.top, PaneGeometry.portraitHeroTop - (pane.titleTop + pane.lensBlockHeight))
                    HStack(alignment: .top, spacing: PaneGeometry.columnGap) {
                        VStack(alignment: .leading, spacing: 0) { rows(split.0) }
                            .frame(width: widthOne, alignment: .topLeading)
                        VStack(alignment: .leading, spacing: 0) { rows(split.1) }
                            .frame(width: widthOne, alignment: .topLeading)
                    }
                    .padding(.top, max(24, (pane.lowerPageTop ?? 507) - (PaneGeometry.portraitHeroTop + heroSize)))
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
                    weekPair(from: i, widthOne: widthOne)
                        .padding(.leading, pane.leftPage.lowerBound)
                        .padding(.top, Theme.Spacing.xxl)
                }
                loadMoreFooter
            }
        }
        .ignoresSafeArea(.container, edges: [.bottom, .horizontal])
        .scrollBounceBehavior(.basedOnSize)
    }

    // MARK: Folded

    /// One page per lens, swiped sideways and kept in step with the lens words
    /// at the top (which stay put). A page is one screen: a window that
    /// scrolls the hero and then the rows, and the ground fixed to the pane
    /// bottom. At rest the window ends above the ridge; as the log scrolls the
    /// ground sinks away, as Today's does, and the window takes the whole
    /// page, so history is read on a full screen rather than through a slot
    /// above the chart. The window's scroll view spans the page from the
    /// start, so a drag that begins on the ground scrolls the log (a hold
    /// still scrubs it).
    ///
    /// The pages move sideways only (`HorizontalPager`): a finger's vertical
    /// travel never reaches them. A paging `ScrollView` let a slow held drag
    /// carry the whole page, ground and all, up, down and diagonally.
    ///
    /// At accessibility text sizes nothing is pinned and the ground is left
    /// out: the title, the lens, the hero and the log are one scroll.
    @ViewBuilder
    private var folded: some View {
        if dynamicTypeSize.isAccessibilitySize {
            foldedFlowing
        } else {
            ZStack(alignment: .topLeading) {
                GeometryReader { proxy in
                    HorizontalPager(pages: ActivityLens.allCases, selection: $lens, size: proxy.size,
                                    isEnabled: interactive) { page in
                        foldedPage(page)
                    }
                }
                // The ground runs under the rail to the display's edges.
                .ignoresSafeArea(.container, edges: [.horizontal, .bottom])
                titleBlock
                    .frame(width: pane.leftWidth, alignment: .leading)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { foldedTitleHeight = $0 }
                    .padding(.leading, pane.leftPage.lowerBound)
                    .padding(.top, pane.foldedContentTop())
            }
            .frame(width: pane.size.width, height: pane.size.height, alignment: .topLeading)
        }
    }

    /// Where the folded window starts: just under the lens words.
    private var foldedWindowTop: CGFloat {
        pane.foldedContentTop() + max(pane.lensBlockHeight, foldedTitleHeight) + 2
    }

    private func foldedPage(_ page: ActivityLens) -> some View {
        let compact = pane.size.height < 700
        let pageModel = page == lens ? model : (modelFor?(page) ?? model)
        return ActivityFoldedPageView(
            pageModel: pageModel, pane: pane, windowTop: foldedWindowTop,
            compact: compact, interactive: interactive, hasMore: hasMore,
            scrubUnit: scrubUnit, onLastWeekAppear: onLastWeekAppear
        )
        .equatable()
    }

    /// What the window scrolls: the hero, this week's rows, then earlier weeks.
    private func foldedLog(_ page: ActivityLogModel, heroInset: CGFloat, compact: Bool) -> some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            heroBlock(for: page)
                .padding(.top, heroInset)
                .padding(.bottom, compact ? 8 : 12)
                .reportsRestingBottom(true)
            rows(page.heroRows)
            ForEach(Array(page.history.enumerated()), id: \.element.id) { i, week in
                // A week with rows above it starts after a break; the first
                // thing under the hero starts close under it.
                weekPage(week, index: i, of: page.history.count)
                    .padding(.top, i == 0 && page.heroRows.isEmpty ? Theme.Spacing.md : Theme.Spacing.xxl)
            }
            loadMoreFooter
        }
        .padding(.bottom, 24)
    }

    /// The accessibility-size page: one scroll, nothing pinned, no ground.
    private var foldedFlowing: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                titleBlock
                heroBlock
                    .padding(.top, Theme.Spacing.md)
                    .padding(.bottom, Theme.Spacing.lg)
                rows(model.heroRows)
                ForEach(Array(model.history.enumerated()), id: \.element.id) { i, week in
                    weekPage(week, index: i).padding(.top, Theme.Spacing.xxl)
                }
                loadMoreFooter
            }
            .padding(.leading, pane.leftPage.lowerBound)
            .padding(.trailing, pane.size.width - pane.leftPage.upperBound)
            .padding(.top, pane.foldedContentTop())
            .padding(.bottom, pane.scrollEndInset)
            .frame(width: pane.size.width, alignment: .topLeading)
        }
        .scrollBounceBehavior(.basedOnSize)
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
        VStack(alignment: .leading, spacing: pane.heroCaptionGap) {
            HeroFigureView(figure: source.hero.figure, unit: source.hero.unit,
                           size: pane.activityHeroSize(for: source.hero.figure))
            ActivityHeroCaption(hero: source.hero)
                .frame(maxWidth: dynamicTypeSize.isAccessibilitySize ? .infinity : 356, alignment: .leading)
        }
    }

    private var heroFigure: some View {
        HeroFigureView(figure: model.hero.figure, unit: model.hero.unit,
                       size: pane.activityHeroSize(for: model.hero.figure))
    }

    private var heroCaption: some View {
        ActivityHeroCaption(hero: model.hero)
    }

    @ViewBuilder
    private func rows(_ rows: [ActivityLogModel.Row]) -> some View {
        ForEach(rows) { ActivityRowView(row: $0, interactive: interactive) }
    }

    private func weekPage(_ week: ActivityLogModel.Week, index: Int, of count: Int? = nil) -> some View {
        // Only the first two history weeks can ever sit above the first screen's resting floor.
        ActivityWeekView(week: week, interactive: interactive, reportsResting: index < 2) {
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
    /// When two cuts balance as well, the leading column takes the extra: a
    /// week of one session starts on the left, not beside an empty column.
    static func splitRows(_ rows: [ActivityLogModel.Row]) -> ([ActivityLogModel.Row], [ActivityLogModel.Row]) {
        // A day starts where the day changes.
        let starts = rows.indices.filter { $0 == 0 || rows[$0].day != rows[$0 - 1].day }
        var best = rows.count
        var bestGap = Int.max
        for cut in starts + [rows.count] {
            let gap = abs(cut - (rows.count - cut))
            if gap <= bestGap { bestGap = gap; best = cut }
        }
        return (Array(rows[..<best]), Array(rows[best...]))
    }
}

/// One lens page of Activity's folded `HorizontalPager`, conforming to `Equatable`
/// so switching lenses slides the pager without diffing any page's `ScrollView`,
/// `LazyVStack`, or `Landform`.
private struct ActivityFoldedPageView: View, Equatable {
    let pageModel: ActivityLogModel
    let pane: PaneGeometry
    let windowTop: CGFloat
    let compact: Bool
    let interactive: Bool
    let hasMore: Bool
    let scrubUnit: Int?
    let onLastWeekAppear: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    static func == (lhs: ActivityFoldedPageView, rhs: ActivityFoldedPageView) -> Bool {
        lhs.pageModel == rhs.pageModel
            && lhs.pane == rhs.pane
            && lhs.windowTop == rhs.windowTop
            && lhs.compact == rhs.compact
            && lhs.interactive == rhs.interactive
            && lhs.hasMore == rhs.hasMore
            && lhs.scrubUnit == rhs.scrubUnit
    }

    var body: some View {
        let floor: CGFloat? = pageModel.landform == nil ? nil : LandformShape.Layout.textFloor(
            pane, averageLabel: pageModel.landform?.averageLabel != nil,
            gap: WholeRows.groundGap(dynamicTypeSize), dynamicTypeSize: dynamicTypeSize)
        GroundedScroll(pane: pane, top: windowTop, floor: floor) { size in
            landform(size: size)
        } content: {
            LazyVStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: pane.heroCaptionGap) {
                    HeroFigureView(figure: pageModel.hero.figure, unit: pageModel.hero.unit,
                                   size: pane.activityHeroSize(for: pageModel.hero.figure))
                    ActivityHeroCaption(hero: pageModel.hero)
                        .frame(maxWidth: dynamicTypeSize.isAccessibilitySize ? .infinity : 356, alignment: .leading)
                }
                .padding(.top, compact ? 6 : 18)
                .padding(.bottom, compact ? 8 : 12)
                .reportsRestingBottom(true)
                ForEach(pageModel.heroRows) { ActivityRowView(row: $0, interactive: interactive) }
                ForEach(Array(pageModel.history.enumerated()), id: \.element.id) { i, week in
                    ActivityWeekView(week: week, interactive: interactive, reportsResting: i < 2) {
                        if i == pageModel.history.count - 1 { onLastWeekAppear() }
                    }
                    .padding(.top, i == 0 && pageModel.heroRows.isEmpty ? Theme.Spacing.md : Theme.Spacing.xxl)
                }
                if hasMore {
                    ProgressView()
                        .frame(maxWidth: .infinity, minHeight: 60)
                        .accessibilityLabel("Loading earlier weeks")
                } else {
                    Color.clear.frame(height: 32)
                }
            }
            .padding(.bottom, 24)
            .frame(width: pane.leftWidth, alignment: .topLeading)
            .padding(.leading, pane.leftPage.lowerBound)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .clipped()
    }

    private func landform(size: CGSize) -> some View {
        let frame = CGSize(width: pane.pose == .landscape ? pane.bleedTrailing : size.width, height: size.height)
        let data = pageModel.landform
        let shape = data.flatMap {
            LandformShape.make(samples: $0.samples, days: $0.days, average: $0.average, layout: .pane(pane, frame: frame),
                               sigma: LandformShape.Sigma.weekly, partialLast: $0.partialLast)
        }
        return Landform(shape: shape, fill: .run, averageLabel: data?.averageLabel,
                        startLabel: data?.startLabel, endLabel: data?.endLabel,
                        leadingEdge: pane.leftPage.lowerBound, trailingEdge: pane.leftPage.upperBound,
                        scrub: data.flatMap { interactive || scrubUnit != nil ? .init(readings: $0.readings, frozenUnit: scrubUnit) : nil })
    }
}

extension PaneGeometry {
    /// Portrait: space kept clear under the rows for the ridge and its labels.
    static let portraitGroundReserve: CGFloat = 190

    /// The Activity pages' hero size for `figure`. Landscape uses the pane's;
    /// folded too, at 80% for six characters or more. Portrait shares Today's anchor: 168 for up to three
    /// characters ("140", "55"), 140 for four or five ("16.4", "8,000"), and
    /// 112 past that, so the figure never crowds its caption off the page.
    func activityHeroSize(for figure: String) -> CGFloat {
        // Folded: a six-character figure ("11,486") steps down so it stays on the page.
        if pose == .folded { return figure.count >= 6 ? (heroFigureSize * 0.8).rounded() : heroFigureSize }
        guard pose == .portrait else { return heroFigureSize }
        switch figure.count {
        case ...3: return heroFigureSize
        case 4...5: return 140
        default: return 112
        }
    }

    /// Portrait's hero column: the first text column, or as wide as the
    /// figure and its unit are drawn when that is wider ("16.4 mi" at 140),
    /// so the caption beside it never runs under the digits. Measured with
    /// the hero's own font, tracking and unit spacing (`HeroFigureView`).
    func portraitHeroColumn(figure: String, unit: String?, size: CGFloat, minimum: CGFloat) -> CGFloat {
        // A little air before the caption's column.
        max(minimum, ceil(Self.heroWidth(figure: figure, unit: unit, size: size)) + 8)
    }

    /// How wide a hero figure and its unit are drawn at `size`, measured with
    /// the hero's own font, tracking and unit spacing (`HeroFigureView`).
    static func heroWidth(figure: String, unit: String?, size: CGFloat) -> CGFloat {
        func width(_ text: String, _ pointSize: CGFloat) -> CGFloat {
            let role = Theme.TypeRole.heroFigure(size: pointSize)
            let base = UIFont.monospacedDigitSystemFont(ofSize: pointSize, weight: .regular)
            let font = base.fontDescriptor.withDesign(.rounded).map { UIFont(descriptor: $0, size: pointSize) } ?? base
            let glyphs = (text as NSString).size(withAttributes: [.font: font]).width
            return glyphs + role.tracking * CGFloat(text.count)
        }
        var total = width(figure, size) - size * 0.05
        if let unit { total += size * 0.04 + width(unit, size * 0.42) }
        return total
    }

    /// The hero size for a figure that must stay inside `width` with its unit:
    /// `size` when it fits, else the largest whole size that does ("16.15 mi"
    /// ran off a phone's trailing edge at 136). Never under 60% of `size`.
    static func fittedHeroSize(figure: String, unit: String?, size: CGFloat, width: CGFloat) -> CGFloat {
        let natural = heroWidth(figure: figure, unit: unit, size: size)
        guard natural > width, natural > 0 else { return size }
        // Every part of the width is proportional to the size.
        return max((size * 0.6).rounded(), (size * width / natural).rounded(.down))
    }
}

/// Pages side by side that a finger moves left and right and nothing else.
///
/// The pages sit in one row offset by the selection; a drag that starts
/// sideways moves the row by its horizontal travel only, then settles on the
/// nearest page (or the next one, for a flick). A drag that starts vertically
/// is left to the page's own scroll view and never moves the row. At the first
/// and last page the row gives a little and springs back, and it can never be
/// left between pages. The drag is read by `HorizontalPanSurface`, a UIKit pan
/// that only begins sideways and then cancels the touch for the rows under it,
/// so a swipe that ends on a row never opens it.
struct HorizontalPager<Page: Hashable, Content: View>: View {
    let pages: [Page]
    @Binding var selection: Page
    let size: CGSize
    var isEnabled = true
    @ViewBuilder let content: (Page) -> Content

    /// The finger's horizontal travel while a sideways drag is on.
    @State private var dragX: CGFloat = 0

    private var index: Int { pages.firstIndex(of: selection) ?? 0 }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(pages, id: \.self) { page in
                content(page)
                    .frame(width: size.width, height: size.height, alignment: .topLeading)
                    .accessibilityHidden(page != selection)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .offset(x: -CGFloat(index) * size.width + dragX)
        .animation(.snappy, value: index)
        .clipped()
        .background {
            if isEnabled {
                HorizontalPanSurface(
                    onChange: { dx in
                        dragX = Self.resisted(dx, index: index, count: pages.count, width: size.width)
                    },
                    onEnd: { dx, velocity in
                        let target = Self.settle(index: index, count: pages.count, width: size.width,
                                                 translation: dx, predicted: dx + velocity * 0.25)
                        withAnimation(.snappy) {
                            dragX = 0
                            if target != index { selection = pages[target] }
                        }
                    })
            }
        }
    }

    /// Past the first or last page the row moves a third as far as the finger.
    static func resisted(_ x: CGFloat, index: Int, count: Int, width: CGFloat) -> CGFloat {
        let pastEdge = (index == 0 && x > 0) || (index == count - 1 && x < 0)
        return pastEdge ? x / 3 : x
    }

    /// The page a drag ends on: the next one past half a page of travel or a
    /// flick that would carry it there, else the one it started on.
    static func settle(index: Int, count: Int, width: CGFloat, translation: CGFloat, predicted: CGFloat) -> Int {
        let reach = abs(predicted) > abs(translation) ? predicted : translation
        guard abs(reach) > width / 2 else { return index }
        return min(max(index + (reach < 0 ? 1 : -1), 0), count - 1)
    }
}

/// Hangs one sideways-only pan on the window for the pager it sits behind
/// (the same arrangement as `LandformScrubSurface`: the pages' own views take
/// the touches, so a gesture on the pager itself would never see them).
struct HorizontalPanSurface: UIViewRepresentable {
    /// Horizontal travel so far.
    var onChange: (CGFloat) -> Void
    /// Horizontal travel and velocity (points per second) when the finger lifts.
    var onEnd: (CGFloat, CGFloat) -> Void

    func makeUIView(context: Context) -> HorizontalPanAnchor {
        let view = HorizontalPanAnchor()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        view.onChange = onChange
        view.onEnd = onEnd
        return view
    }

    func updateUIView(_ view: HorizontalPanAnchor, context: Context) {
        view.onChange = onChange
        view.onEnd = onEnd
    }

    static func dismantleUIView(_ view: HorizontalPanAnchor, coordinator: ()) { view.detach() }
}

final class HorizontalPanAnchor: UIView {
    var onChange: (CGFloat) -> Void = { _ in }
    var onEnd: (CGFloat, CGFloat) -> Void = { _, _ in }

    private var recognizer: UIPanGestureRecognizer?
    private lazy var rules = HorizontalPanRules(anchor: self)

    override func didMoveToWindow() {
        super.didMoveToWindow()
        detach()
        guard let window else { return }
        let recognizer = UIPanGestureRecognizer(target: self, action: #selector(pan(_:)))
        recognizer.delegate = rules
        recognizer.maximumNumberOfTouches = 1
        // Once a sideways drag begins, the row under the finger loses the touch.
        recognizer.cancelsTouchesInView = true
        recognizer.delaysTouchesBegan = false
        recognizer.delaysTouchesEnded = false
        window.addGestureRecognizer(recognizer)
        self.recognizer = recognizer
    }

    func detach() {
        if let recognizer {
            recognizer.view?.removeGestureRecognizer(recognizer)
            self.recognizer = nil
        }
    }

    deinit { detach() }

    @objc private func pan(_ recognizer: UIPanGestureRecognizer) {
        let dx = recognizer.translation(in: self).x
        switch recognizer.state {
        case .began, .changed: onChange(dx)
        case .ended: onEnd(dx, recognizer.velocity(in: self).x)
        case .cancelled, .failed: onEnd(0, 0)
        default: break
        }
    }

    var isShowing: Bool {
        guard window != nil else { return false }
        var view: UIView? = self
        while let current = view {
            if current.isHidden || current.alpha < 0.01 { return false }
            view = current.superview
        }
        return true
    }

    /// The outermost view under the window that holds this one.
    var pageRoot: UIView? {
        var view: UIView? = self
        while let parent = view?.superview, !(parent is UIWindow) { view = parent }
        return view
    }
}

/// The pager pan's rules, kept off the anchor view (whose own
/// `gestureRecognizerShouldBegin` is a different, UIView method).
final class HorizontalPanRules: NSObject, UIGestureRecognizerDelegate {
    private weak var anchor: HorizontalPanAnchor?

    init(anchor: HorizontalPanAnchor) { self.anchor = anchor }

    /// Only a drag that starts inside this pager, on screen, mostly sideways,
    /// and not while the ground is being scrubbed.
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let anchor, let pan = gestureRecognizer as? UIPanGestureRecognizer, anchor.isShowing else { return false }
        let start = pan.location(in: anchor)
        guard anchor.bounds.contains(start) else { return false }
        let v = pan.velocity(in: anchor)
        let t = pan.translation(in: anchor)
        let sideways = abs(v.x) > abs(v.y) * 1.2 || abs(t.x) > abs(t.y) * 1.2
        guard sideways else { return false }
        let scrubbing = anchor.window?.gestureRecognizers?.contains {
            $0 is LandformScrubRecognizer && ($0.state == .began || $0.state == .changed)
        } ?? false
        return !scrubbing
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldReceive touch: UITouch) -> Bool {
        guard let hit = touch.view, let root = anchor?.pageRoot else { return false }
        return hit.isDescendant(of: root)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        // A vertical list keeps its own pan. Anything else, a row's tap included,
        // is cancelled once the page turns, so a swipe never opens what it ends on;
        // a scrub never runs with a page turn.
        other is UIPanGestureRecognizer && !(other is LandformScrubRecognizer)
    }
}

// MARK: - The folded window

/// A place the folded window may rest: the bottom of a row or of a week's
/// heading, in the scrolled content's coordinates.
struct RestingPlace: Equatable {
    /// The top of what ends at `bottom`: a window may not rest on one
    /// column's row partway down another column's.
    var top: CGFloat
    var bottom: CGFloat
    /// A week's heading: a place to rest only with a row of its week under it.
    var isHeading = false
}

private struct RowBottomsKey: PreferenceKey {
    static let defaultValue: [RestingPlace] = []
    static func reduce(value: inout [RestingPlace], nextValue: () -> [RestingPlace]) {
        value.append(contentsOf: nextValue())
    }
}

extension View {
    /// Marks this view's bottom edge as a place the folded log's window may
    /// rest (`WholeRowWindow`).
    @ViewBuilder
    func reportsRestingBottom(_ active: Bool, heading: Bool = false) -> some View {
        if active {
            background {
                GeometryReader { proxy in
                    Color.clear.preference(
                        key: RowBottomsKey.self,
                        value: [RestingPlace(top: proxy.frame(in: .named(WholeRows.contentSpace)).minY,
                                             bottom: proxy.frame(in: .named(WholeRows.contentSpace)).maxY,
                                             isHeading: heading)])
                }
            }
        } else {
            self
        }
    }
}

/// The rule the folded log's window rests by.
enum WholeRows {
    static let contentSpace = "activityFoldedLog"
    /// The longest fade at either end of the window: 20 pt, or a row label's
    /// line at larger text, so a row leaving the window is never left as
    /// half a line of letters.
    static func fade(_ dynamicTypeSize: DynamicTypeSize) -> CGFloat {
        let role = Theme.TypeRole.rowLabel
        return max(20, role.uiFont(pointSize: role.scaledSize(dynamicTypeSize)).lineHeight.rounded())
    }

    /// Between the window's foot and the ground's label. At accessibility
    /// sizes a line's own leading is as large as the default gap, so the
    /// label would read as one more line of the week above it.
    static func groundGap(_ dynamicTypeSize: DynamicTypeSize) -> CGFloat {
        dynamicTypeSize.isAccessibilitySize ? Theme.Spacing.xl : Theme.Spacing.xs
    }

    /// The window's height at rest: down to the lowest row bottom that fits
    /// in `available`. With none that fits (or none measured), all of it.
    /// Resting there may give up at most one `rowPitch`: when the last whole
    /// row is further up than that (a tall row, a week's gap), the window
    /// keeps all of `available` and ends in its fade instead, rather than
    /// leave an empty band above the ground.
    ///
    /// A week's heading (`headings`) is no place to rest: the window then
    /// ended on "November 23 to 29, 4 runs" with nothing of that week, read
    /// as a caption for the ground below. It rests on the row before the
    /// heading when that is within the same one `rowPitch`. Further up than
    /// that it keeps its height, and the heading and the top of its first row
    /// pass under the fade: the log visibly goes on, where resting on the row
    /// before left a first screen that looked finished over an empty band.
    ///
    /// Where rows stand side by side (the inner display held portrait sets the
    /// log in two columns), a row's foot in one column is no place to rest
    /// while a row in the other (`spans`) runs through it: the window ended
    /// under "Walk, 2.07 mi" and cut the run beside it off above its note.
    static func restHeight(rowBottoms: [CGFloat], headings: [CGFloat] = [], spans: [ClosedRange<CGFloat>] = [],
                           available: CGFloat, rowPitch: CGFloat) -> CGFloat {
        func isHeading(_ bottom: CGFloat) -> Bool { headings.contains { abs($0 - bottom) < 0.5 } }
        func cuts(_ bottom: CGFloat) -> Bool {
            spans.contains { $0.lowerBound < bottom - 0.5 && $0.upperBound > bottom + 0.5 }
        }
        let rows = rowBottoms.filter { $0 > 0 && $0 <= available && !isHeading($0) && !cuts($0) }
        guard let rest = rows.max() else { return available }
        return available - rest <= rowPitch ? rest : available
    }

    /// Where what the window scrolls ends: its last resting place, or the
    /// content's own height when that runs well past it (a lazy log has not
    /// measured its later rows yet). Padding after the last row is not content.
    static func contentEnd(rowBottoms: [CGFloat], contentHeight: CGFloat) -> CGFloat {
        guard let last = rowBottoms.max() else { return contentHeight }
        return contentHeight - last > 64 ? contentHeight : last
    }

    /// The furthest the ground sinks for a page with `overflow` points unseen
    /// at rest, over a ground that holds `room` under the window: all of it,
    /// or not at all. The page scrolls one part and the ground gives up
    /// `sinkRate` parts, so a log long enough to need the whole room sinks
    /// the ground off the page and is read on the full display. A page only a
    /// little longer than its first screen (Year: a few records) keeps its
    /// ground standing and scrolls its last rows in the window above it. A
    /// ground sunk part of the way was a sliver along the display's foot, and
    /// under a tab bar it left its axis labels parked behind the glass.
    static func sinkLimit(overflow: CGFloat, room: CGFloat) -> CGFloat {
        let room = max(0, room)
        return max(0, overflow) * sinkRate / (sinkRate + 1) >= room ? room : 0
    }

    /// The scroll content's bottom margin in a window `full` tall that rests
    /// `rest` tall. Over a ground that stands (`sinkLimit` short of `room`)
    /// the content's last row comes to rest just above the window's `fade`,
    /// counting the `padding` the content already ends with. Once the ground
    /// is gone, or with none, the content ends `endInset` above the display's
    /// foot (a tab bar's height).
    ///
    /// The scroll view already keeps `systemInset` clear at its foot (the
    /// home indicator, a tab bar): over a standing ground that is part of the
    /// room, not more of it. Counted twice, it left the last row a home
    /// indicator's height further above the ground than the first screen's.
    static func endMargin(full: CGFloat, rest: CGFloat, sinkLimit: CGFloat, padding: CGFloat, fade: CGFloat,
                          endInset: CGFloat, systemInset: CGFloat = 0) -> CGFloat {
        let room = max(0, full - rest)
        guard room > 0, sinkLimit < room else { return endInset }
        return max(0, room - sinkLimit + fade - max(0, padding) - max(0, systemInset))
    }

    /// How visible a ground's foot labels are once it has sunk `sunk`, on a
    /// pane with a bar over its foot (`lifted`): they are gone within the
    /// 8 pt that stood between them and the bar, so they never show through
    /// its glass. With no bar they sink with the ground.
    static func footLabelOpacity(sunk: CGFloat, lifted: Bool) -> CGFloat {
        guard lifted else { return 1 }
        return min(1, max(0, 1 - sunk / Theme.Spacing.xs))
    }

    /// How visible a mark standing on a sinking ground is (its average and
    /// the dot on its last reading): whole until its foot, `bottom` down the
    /// ground's frame, comes within 8 pt of the bar's top, and gone as it
    /// gets there. The foot labels go first; without this the average, its
    /// rule and the dot rode the ground down and were parked half behind the
    /// glass wherever the scroll stopped. With no bar (`barTop` nil) they
    /// sink with the ground.
    static func markOpacity(bottom: CGFloat, sunk: CGFloat, barTop: CGFloat?) -> CGFloat {
        guard let barTop, sunk > 0 else { return 1 }
        return min(1, max(0, (barTop - (bottom + sunk)) / Theme.Spacing.xs))
    }

    /// Whether a window resting at `height` cuts through what it scrolls: it
    /// took all of `available` and that is not a resting place.
    static func cutsContent(rowBottoms: [CGFloat], height: CGFloat, available: CGFloat) -> Bool {
        height >= available && !rowBottoms.contains { abs($0 - available) < 0.5 }
            && rowBottoms.contains { $0 > available }
    }

    /// The ground sinks this many points for each point the page scrolls, as
    /// Today's does: it is out of the way within a row or two of history.
    static let sinkRate: CGFloat = 3

    /// How far the ground has sunk once the page has scrolled `scrolled`:
    /// from nothing at rest to all of the room it holds under the window
    /// (`full - rest`), when it is off the page.
    static func sunk(scrolled: CGFloat, rest: CGFloat, full: CGFloat, limit: CGFloat = .infinity) -> CGFloat {
        min(max(scrolled, 0) * sinkRate, max(0, full - rest), max(0, limit))
    }

    /// The trailing padding a page's content ends with: what lies between
    /// its last resting place and its end, when that is only padding.
    static func endPadding(rowBottoms: [CGFloat], contentHeight: CGFloat) -> CGFloat {
        max(0, contentHeight - contentEnd(rowBottoms: rowBottoms, contentHeight: contentHeight))
    }

    /// The window's height once the ground has sunk by `sunk`: it grows by
    /// what the ground gave up, to all of `full`. Over a ground that stands
    /// it still grows as the page scrolls, from the whole row it rested on
    /// down to `floor`, the lowest the text may reach: resting on a whole row
    /// is for the first screen, and a scrolled page that kept that height
    /// ended its last row a row's pitch higher than it needed to.
    static func visibleHeight(rest: CGFloat, sunk: CGFloat, full: CGFloat, scrolled: CGFloat = 0,
                              floor: CGFloat? = nil) -> CGFloat {
        let grown = min(max(rest, floor ?? rest), rest + max(0, scrolled))
        return min(full, max(grown, rest + sunk))
    }
}

/// A folded page's scroll window over a ground fixed to the foot of the pane.
///
/// At rest the window ends at `floor`, above the ridge and its label, on a
/// whole row (`WholeRowWindow`). Its scroll view spans the page all the same,
/// so a drag that starts on the ground scrolls the page instead of doing
/// nothing. As the page scrolls the ground sinks away, three times as fast as
/// the page moves, and the window follows it down to the foot of the display:
/// what is below the first screen is read on the whole page, and no band of
/// ground ever sits between two groups of rows. A page only a little longer
/// than its first screen keeps its ground standing and scrolls its last rows
/// in the window (`WholeRows.sinkLimit`), and one that fits does not scroll
/// at all. Under a tab bar the ground's foot labels fade as it starts to
/// sink (`groundSink`), so they are never read through the bar's glass.
/// Holds `GroundedScroll`'s live scroll offset outside its body so scrolling
/// moves the ground and updates the window mask without rebuilding the ground's
/// `LandformShape` on every frame.
@MainActor
@Observable
final class GroundedScrollState {
    var scrolled: CGFloat = 0
}

private struct GroundedSinkModifier: ViewModifier {
    let state: GroundedScrollState
    let rest: CGFloat
    let full: CGFloat
    let limit: CGFloat

    func body(content: Content) -> some View {
        let sunk = WholeRows.sunk(scrolled: state.scrolled, rest: rest, full: full, limit: limit)
        content
            .environment(\.groundSink, sunk)
            .offset(y: sunk)
    }
}

struct GroundedScroll<Ground: View, Content: View>: View {
    let pane: PaneGeometry
    /// Where the window starts, under whatever the page keeps fixed above it.
    var top: CGFloat = 0
    /// The lowest the text may reach at rest; nil when the page has no ground.
    let floor: CGFloat?
    /// The ground, drawn across the page's own size.
    @ViewBuilder var ground: (CGSize) -> Ground
    @ViewBuilder var content: Content

    @State private var scrollState = GroundedScrollState()
    /// How much of the page the resting window leaves unseen.
    @State private var overflow: CGFloat = .infinity
    /// The window's height at rest, on a whole row; nil until it is measured.
    @State private var resting: CGFloat?

    var body: some View {
        let full = max(0, pane.size.height - top)
        let rest = floor.map { min(full, max(0, $0 - top)) } ?? full
        // The room the ground holds is counted from the row the window rests
        // on, so the window reaches the display's foot just as the ground goes.
        let held = min(resting ?? rest, rest)
        let limit = WholeRows.sinkLimit(overflow: overflow, room: full - held)
        WholeRowWindow(height: rest, fullHeight: full, sunk: 0, sinkLimit: limit, rowPitch: pane.rowMinHeight,
                       endInset: pane.bottomBar, scrolled: .constant(0), overflow: $overflow, resting: $resting,
                       scrollState: scrollState, sinkRest: held) { content }
            .padding(.top, top)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(alignment: .topLeading) {
                if floor != nil {
                    GeometryReader { proxy in ground(proxy.size) }
                        .modifier(GroundedSinkModifier(state: scrollState, rest: held, full: full, limit: limit))
                        .allowsHitTesting(false)
                }
            }
    }
}

/// The folded log's scroll window above the ground. Unscrolled, it shows rows
/// down to the last one that fits whole, so the first screen never shows a row
/// sliced through its letters just above the ground's label. When no row ends
/// near enough, or once the page moves, rows pass under a short fade rather
/// than a hard cut.
///
/// Only the mask rests on that row. The scroll view itself is `fullHeight`
/// tall, down to the foot of the pane, so a drag that starts below the window
/// (on the ground) still scrolls; what it holds below the mask cannot be seen,
/// and a shield over that part takes its taps so an unseen row never opens.
/// Isolates `WholeRowWindow`'s tap shield from `WholeRowWindow.body` so reading
/// `scrollState.scrolled` during scrolling never re-evaluates `ScrollView { content }`.
private struct WholeRowShieldModifier: ViewModifier {
    let scrollState: GroundedScrollState?
    let fallbackScrolled: CGFloat
    let height: CGFloat
    let fullHeight: CGFloat
    let rest: CGFloat
    let sunk: CGFloat
    let sinkLimit: CGFloat
    let sinkRest: CGFloat?

    func body(content: Content) -> some View {
        let liveScrolled = scrollState?.scrolled ?? fallbackScrolled
        let effectiveSunk = scrollState.map {
            WholeRows.sunk(scrolled: $0.scrolled, rest: sinkRest ?? height, full: fullHeight, limit: sinkLimit)
        } ?? sunk
        let visible = WholeRows.visibleHeight(rest: rest, sunk: effectiveSunk, full: fullHeight, scrolled: liveScrolled, floor: height)
        let atFoot = visible >= fullHeight
        content.overlay(alignment: .top) {
            // What lies under the ground cannot be seen, so it cannot be tapped.
            if !atFoot {
                Color.clear
                    .frame(height: fullHeight)
                    .contentShape(Rectangle())
                    .onTapGesture {}
                    .offset(y: max(0, liveScrolled) + visible)
                    .accessibilityHidden(true)
            }
        }
    }
}

/// Isolates `WholeRowWindow`'s edge-fade mask from `WholeRowWindow.body` so
/// scrolling updates only the mask layer instead of re-diffing the scroll content.
private struct WholeRowMaskModifier: ViewModifier {
    let scrollState: GroundedScrollState?
    let fallbackScrolled: CGFloat
    let height: CGFloat
    let fullHeight: CGFloat
    let rest: CGFloat
    let sunk: CGFloat
    let sinkLimit: CGFloat
    let sinkRest: CGFloat?
    let longest: CGFloat
    let cut: Bool
    let fadesFoot: Bool
    let drawsPageTitle: Bool
    let opensUnderTitle: Bool

    func body(content: Content) -> some View {
        let liveScrolled = scrollState?.scrolled ?? fallbackScrolled
        let effectiveSunk = scrollState.map {
            WholeRows.sunk(scrolled: $0.scrolled, rest: sinkRest ?? height, full: fullHeight, limit: sinkLimit)
        } ?? sunk
        let fade = min(longest, max(0, liveScrolled))
        let visible = WholeRows.visibleHeight(rest: rest, sunk: effectiveSunk, full: fullHeight, scrolled: liveScrolled, floor: height)
        let atFoot = visible >= fullHeight
        content.mask {
            VStack(spacing: 0) {
                if drawsPageTitle || !opensUnderTitle {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: fade / 2)
                } else {
                    // Under a title the system bar draws, the window is open
                    // upward: the large title lives in the scroll view, above
                    // its frame, and rows pass under the bar's own edge effect.
                    Rectangle().frame(height: fade / 2)
                        .overlay(alignment: .bottom) { Rectangle().frame(height: fade / 2 + WholeRowWindow<EmptyView>.titleBleed) }
                }
                Rectangle()
                if !atFoot || fadesFoot {
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                        .frame(height: cut ? longest : fade)
                }
            }
            .frame(height: visible)
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }
}

struct WholeRowWindow<Content: View>: View {
    /// The most the window shows at rest: down to the ground's text floor.
    let height: CGFloat
    /// The scroll view's own height: down to the foot of the pane.
    let fullHeight: CGFloat
    /// How far the ground under the window has sunk; the window grows by it.
    var sunk: CGFloat = 0
    /// The furthest the ground will sink (`WholeRows.sinkLimit`).
    var sinkLimit: CGFloat = .infinity
    /// The most the window gives up to rest on a whole row.
    let rowPitch: CGFloat
    /// Room the end of the content keeps clear of the foot of the pane (a tab bar).
    var endInset: CGFloat = 0
    /// True for a window that ends above something fixed under it (a capsule,
    /// a ground that never sinks) and not at the foot of the display: a row
    /// it cannot rest on leaves under a fade, never through a hard edge.
    var fadesFoot = false
    /// False for a window that starts under something other than the page's
    /// title (the lower page of the inner display held portrait): its rows
    /// leave under a fade at its top, even where the system bar draws the title.
    var opensUnderTitle = true
    /// How far the window is scrolled, for whoever moves the ground.
    @Binding var scrolled: CGFloat
    /// How much of the content the resting window leaves unseen, for whoever
    /// moves the ground.
    var overflow: Binding<CGFloat> = .constant(.infinity)
    /// The height the window rests at, for whoever moves the ground.
    var resting: Binding<CGFloat?> = .constant(nil)
    /// Optional shared scroll state when hosted inside `GroundedScroll`, avoiding
    /// re-evaluating `GroundedScroll.body` and `WholeRowWindow.body` on every scroll tick.
    var scrollState: GroundedScrollState? = nil
    /// Resting height used to compute `sunk` from `scrollState`.
    var sinkRest: CGFloat? = nil
    @ViewBuilder var content: Content

    @State private var rowBottoms: [CGFloat] = []
    @State private var headingBottoms: [CGFloat] = []
    @State private var rowSpans: [ClosedRange<CGFloat>] = []
    /// What the system keeps clear at the scroll view's foot.
    @State private var systemInset: CGFloat = 0
    @State private var contentHeight: CGFloat = 0
    @State private var restHeight: CGFloat?
    /// What the resting window leaves unseen; unknown until it is measured.
    @State private var unseen: CGFloat = .infinity
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.drawsPageTitle) private var drawsPageTitle

    /// How far above its frame the window stays open under a system title:
    /// more than a large title and its bar are tall.
    static var titleBleed: CGFloat { 240 }

    var body: some View {
        let longest = WholeRows.fade(dynamicTypeSize)
        let rest = min(restHeight ?? height, height)
        let cut = WholeRows.cutsContent(rowBottoms: rowBottoms, height: rest, available: height)
        // Once scrolled past `maxUsefulScroll`, `fade`, `sunk`, `visible`, and `atFoot` are all saturated.
        let maxUsefulScroll = max(longest, max(height - rest, min(max(0, fullHeight - rest), max(0, sinkLimit)) / WholeRows.sinkRate)) + 4
        let fallbackScrolled = scrollState == nil ? scrolled : 0
        ScrollView {
            content
                .coordinateSpace(name: WholeRows.contentSpace)
                .onPreferenceChange(RowBottomsKey.self) { places in
                    // Mid-scroll lazy row additions/removals must not invalidate the scroll container
                    // once resting height has been settled at y == 0.
                    guard (scrollState?.scrolled ?? scrolled) <= 0 || restHeight == nil else { return }
                    let bottoms = places.map(\.bottom)
                    guard bottoms != rowBottoms else { return }
                    rowBottoms = bottoms
                    headingBottoms = places.filter(\.isHeading).map(\.bottom)
                    rowSpans = places.map { min($0.top, $0.bottom) ... $0.bottom }
                    settle()
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { measured in
                    guard abs(contentHeight - measured) > 0.5 else { return }
                    let currentRest = min(restHeight ?? height, height)
                    let room = max(0, fullHeight - currentRest)
                    // Once overflow already saturates sinkLimit, deeper LazyVStack growth mid-scroll
                    // cannot change sinkLimit, endMargin, or scrollDisabled — skip pointless relayouts.
                    if restHeight != nil,
                       unseen.isFinite,
                       unseen > 0,
                       measured > contentHeight,
                       WholeRows.sinkLimit(overflow: unseen, room: room) >= room {
                        return
                    }
                    contentHeight = measured
                    measureOverflow()
                }
                .modifier(WholeRowShieldModifier(
                    scrollState: scrollState, fallbackScrolled: fallbackScrolled,
                    height: height, fullHeight: fullHeight, rest: rest,
                    sunk: sunk, sinkLimit: sinkLimit, sinkRest: sinkRest
                ))
        }
        // The page's end scrolls up to the foot of the window, wherever the
        // ground leaves it, and no further: nothing is left to scroll into an
        // empty display.
        .contentMargins(.bottom, WholeRows.endMargin(
            full: fullHeight, rest: height, sinkLimit: sinkLimit,
            padding: WholeRows.endPadding(rowBottoms: rowBottoms, contentHeight: contentHeight), fade: longest,
            endInset: endInset, systemInset: systemInset),
                        for: .scrollContent)
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom } action: {
            if abs(systemInset - $0) > 0.5 { systemInset = $0 }
        }
        // A page that is whole on its first screen has nowhere to go.
        .scrollDisabled(unseen <= 0)
        .tracksScroll(maxCeiling: maxUsefulScroll) { next in
            if let scrollState {
                let wasAtRest = scrollState.scrolled <= 0
                let nowAtRest = next <= 0
                if abs(scrollState.scrolled - next) > 0.25 || next == 0 || next >= maxUsefulScroll {
                    scrollState.scrolled = next
                }
                if wasAtRest != nowAtRest { settle() }
            } else {
                let wasAtRest = scrolled <= 0
                let nowAtRest = next <= 0
                if abs(scrolled - next) > 0.25 || next == 0 || next >= maxUsefulScroll {
                    scrolled = next
                }
                if wasAtRest != nowAtRest { settle() }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.hidden)
        .modifier(WholeRowMaskModifier(
            scrollState: scrollState, fallbackScrolled: fallbackScrolled,
            height: height, fullHeight: fullHeight, rest: rest,
            sunk: sunk, sinkLimit: sinkLimit, sinkRest: sinkRest,
            longest: longest, cut: cut, fadesFoot: fadesFoot,
            drawsPageTitle: drawsPageTitle, opensUnderTitle: opensUnderTitle
        ))
        .frame(height: fullHeight, alignment: .top)
        .onChange(of: height) { _, _ in settle() }
    }

    /// The rows are measured where they lie unscrolled; once the page has
    /// moved, the rows on screen are other rows, and the window keeps its height.
    private func settle() {
        defer { measureOverflow() }
        guard (scrollState?.scrolled ?? scrolled) <= 0 else { return }
        let rest = WholeRows.restHeight(rowBottoms: rowBottoms, headings: headingBottoms, spans: rowSpans, available: height,
                                        rowPitch: rowPitch)
        if restHeight != rest { restHeight = rest }
        if resting.wrappedValue != rest { resting.wrappedValue = rest }
    }

    /// What the resting window leaves unseen below it.
    private func measureOverflow() {
        guard contentHeight > 0 else { return }
        let rest = min(restHeight ?? height, height)
        let below = max(0, WholeRows.contentEnd(rowBottoms: rowBottoms, contentHeight: contentHeight) - rest)
        if unseen != below { unseen = below }
        if overflow.wrappedValue != below { overflow.wrappedValue = below }
    }
}

private extension View {
    /// Keeps `onUpdate` at how far this scroll view is scrolled, clamped to
    /// `0 ... maxCeiling` so deep history scrolling and top bounce never
    /// invalidate views once the ground has finished sinking.
    @ViewBuilder
    func tracksScroll(maxCeiling: CGFloat, onUpdate: @escaping (CGFloat) -> Void) -> some View {
        if #available(iOS 18, *) {
            onScrollGeometryChange(for: CGFloat.self) {
                min(max(0, $0.contentOffset.y + $0.contentInsets.top), maxCeiling)
            } action: { _, new in
                onUpdate(new)
            }
        } else {
            self
        }
    }
}

extension EnvironmentValues {
    /// How far the ground this view belongs to has sunk under its page
    /// (`GroundedScroll`); 0 for a ground that stands.
    @Entry var groundSink: CGFloat = 0
}
