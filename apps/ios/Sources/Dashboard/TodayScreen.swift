import SwiftUI

/// Today, drawn from plain values so it can be rendered in any pose with
/// fixtures. The screen's one focal point is the recovery figure; the rest is
/// `MarginRow`s, one `InkCapsule` and the month as a `Landform`.
///
/// Layout follows `PaneGeometry`:
/// - landscape: hero on the left page, rows and the capsule on the right page,
///   the landform along the bottom of the left page, stopping at the fold band;
/// - portrait: hero across the upper page, two columns of rows on the lower
///   page, the landform along the bottom;
/// - folded: one screen with no scrolling: title, figure, a one-paragraph
///   caption, a three-across grid of figures (sleep, HRV, resting heart rate;
///   strain, steps, calories), today's workouts on one wrapping line and the
///   capsule. The landform fills what is left under them and gives up height
///   (to 40 pt of relief) before the page scrolls; only then does the column
///   scroll in a window above the ground. At accessibility text sizes the page
///   is one scroll of `MarginRow`s with no ground.
struct TodayScreen: View {
    let facts: TodayFacts
    let trend: [TrendPoint]
    /// Today's workouts; nil when there is nothing trustworthy to say about them.
    let workouts: [StrainPayload.TodayWorkout]?
    /// Title of the quiet link to the last analysis; nil when there is none.
    let analysisTitle: String?
    /// The link's short form, for a line too tight for the full title; nil has none.
    var analysisShortTitle: String?
    /// Why the last refresh failed, while the page still shows older readings.
    var refreshFailure: LoadFailure?
    /// Waiting for the first load: the page is drawn as it will stand, every
    /// figure a quiet dash and no sentence, so nothing claims a reading is missing.
    var loading = false
    let now: Date
    let pane: PaneGeometry
    var interactive = true
    var context = TodayCopyContext.current
    /// Holds the ground's scrub on this day of the month with no finger (renders).
    var scrubUnit: Int?
    /// Today's Fuel: calories eaten and what's left; nil shows no row.
    var fuel: FuelDay?
    /// The month of sleep and strain that stands behind recovery on the
    /// ground. Nil draws the one recovery landform.
    var range: TodayRangeData?
    /// Leaves the ground out while the range is on its way, so it draws in
    /// once, whole, instead of as one ridge that then re-forms.
    var holdsGround = false
    /// Which day is on screen and how to move between days; nil is Today with no controls.
    var days: TodayDays?

    var onOpen: (MetricKind) -> Void = { _ in }
    var onOpenFuel: () -> Void = {}
    var onReview: () -> Void = {}
    var onOpenAnalysis: () -> Void = {}
    var onRetry: () -> Void = {}

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Set when a phone draws the Settings capsule in the title's row, which the day capsule sits beside.
    @Environment(\.titleRowActions) private var titleRowActions
    /// Where the folded page's content ends, in pane coordinates: the ground gives up height to it.
    @State private var foldedContentBottom: CGFloat = 0
    /// Where landscape's rows end, measured: the capsule follows them in a dense pane.
    @State private var rowsBottom: CGFloat = 0
    /// Where the page's text over the ground ends, down the pane, measured:
    /// a range's reading is written above the hills' names when that leaves it room.
    @State private var groundCeiling: CGFloat = 0
    /// A finger is down on the ground.
    @State private var scrubbing = false
    /// Top of the folded page's capsule, down the pane, measured in the scroll content's space.
    @State private var foldedActionsTop: CGFloat = 0
    private static let paneSpace = "todayPane"
    private static let foldedContentSpace = "todayFoldedContent"

    private var hero: TodayCopy.Hero { TodayCopy.hero(facts, context: context) }

    /// At accessibility text sizes nothing is pinned: the page is one scroll,
    /// the capsule in the flow, and the ground is left out.
    private var pinsActions: Bool { !dynamicTypeSize.isAccessibilitySize }

    var body: some View {
        #if DEBUG
        let _ = FrameRateProbe.shared.noteTodayBody()
        #endif
        ZStack(alignment: .topLeading) {
            switch pane.pose {
            case .landscape: landscape
            case .portrait: portrait
            case .folded: folded
            }
        }
        // A day of 10,000 steps or more is wider than the pane's column:
        // the rows share one that holds the widest figure on the page.
        .marginFigures(rowFigures, rowWidth: pane.pose == .portrait ? pane.leftWidth / 2 : pane.rightWidth ?? pane.leftWidth,
                       base: pane.figureColumn)
        .environment(\.paneGeometry, pane)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .coordinateSpace(name: Self.paneSpace)
        .dayCapsule(days?.navigation, pane: pane)
        .simultaneousGesture(daySwipe)
    }

    /// Notes where this text over the ground ends (`groundCeiling`), using static
    /// content height when inside a ScrollView so scrolling never invalidates the page.
    private func overGround<Content: View>(_ content: Content, topOffset: CGFloat? = nil) -> some View {
        if let topOffset {
            return AnyView(content.onGeometryChange(for: CGFloat.self) { topOffset + $0.size.height } action: {
                if abs(groundCeiling - $0) > 0.5 { groundCeiling = $0 }
            })
        }
        return AnyView(content.onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(Self.paneSpace)).maxY } action: {
            if abs(groundCeiling - $0) > 0.5 { groundCeiling = $0 }
        })
    }

    // MARK: Days

    private var isPast: Bool { days?.isPast == true }

    /// A drag across the page steps a day. It never starts on the ground,
    /// where a sideways drag is the ground's scrub (a hold, or a drag that
    /// begins there), so reading the ground never changes the day.
    private var daySwipe: some Gesture {
        DragGesture(minimumDistance: 24)
            .onEnded { value in
                guard let days, let step = DaySwipe.step(translation: value.translation),
                      !startsOnGround(value.startLocation) else { return }
                days.onSwipe(step)
            }
    }

    /// Whether a touch down at `point` (the page's own coordinates) is on the
    /// ground or just above its ridge, where a scrub may begin.
    private func startsOnGround(_ point: CGPoint) -> Bool {
        guard pinsActions, let shape = groundShape(size: pane.size, band: foldedGroundBand, ground: self.ground) else { return false }
        let width = pane.pose == .landscape ? pane.bleedTrailing : pane.size.width
        return point.x <= width && point.y >= shape.ridgeY(at: point.x) - 16
    }

    /// The folded one-screen page's ridge height, which depends on how tall its content is.
    private var foldedGroundBand: CGFloat? {
        guard pane.pose == .folded, pinsActions else { return nil }
        return Self.foldedGround(contentBottom: foldedContentBottom, pane: pane,
                                 averageLabel: landformAverageLabel != nil, dynamicTypeSize: dynamicTypeSize).band
    }

    /// The ground's average: the day's own when Today is showing another one.
    private var landformAverage: Double? { days?.groundAverage ?? facts.recoveryAverage }
    private var landformAverageLabel: String? { TodayCopy.averageLabel(landformAverage, context: context) }

    /// Where the ground's window ends: today, or the day an older page is on.
    private var groundEnd: Date { days?.groundEnd ?? now }

    // MARK: Landform

    /// "Today", or the weekday of the latest reading, or the date an older window ends on.
    private var landformEndLabel: String {
        if let end = days?.groundEnd { return context.monthDay(end) }
        return TodayCopy.landformEnd(facts, context: context)
    }

    /// The layout of the ground in a frame of `size`, its ridge-top at `band` when given.
    private func groundLayout(size: CGSize, band: CGFloat? = nil) -> LandformShape.Layout {
        let frame = CGSize(width: pane.pose == .landscape ? pane.bleedTrailing : size.width, height: size.height)
        var whole = LandformShape.Layout.pane(pane, frame: frame)
        if let band { whole.band = band }
        return whole
    }

    /// The ridge in front: the one recovery landform, or the range's front hill.
    private func groundShape(size: CGSize, band: CGFloat? = nil, ground: TodayLandform.Ground? = nil) -> LandformShape? {
        let base = groundLayout(size: size, band: band)
        // With no range the series in front is recovery, on the whole band: the one landform as ever.
        let front = ground?.front ?? recoverySeries
        // A range has no average line: one line across three hills, each on its own scale, is true of
        // one of them at most, and nothing on the ground said whose it was.
        return LandformShape.make(samples: front.samples, days: TodayLandform.days,
                                  average: ground == nil ? front.average : nil,
                                  layout: ground == nil ? base : base.ridge(depth: 0),
                                  sigma: LandformShape.Sigma.month)
    }

    /// The month as ground: bleeds off the leading and bottom edges (and the
    /// trailing edge outside landscape) and stops at the fold band.
    private func landform(size: CGSize, band: CGFloat? = nil, ceiling: CGFloat? = nil,
                          resolvedGround: TodayLandform.Ground? = nil) -> some View {
        let base = groundLayout(size: size, band: band)
        let ground = resolvedGround
        let front = ground?.front ?? recoverySeries
        let shape = groundShape(size: size, band: band, ground: ground)
        // The day on screen colours the ground: the page's own score.
        let score = days?.fillScore ?? facts.score
        // Each ridge behind with its readings, so a finger reads every hill it is drawn with.
        let behind = (ground?.behind ?? []).enumerated().compactMap { index, series in
            LandformShape.make(samples: series.samples, days: TodayLandform.days, average: nil,
                               layout: base.ridge(depth: index + 1), sigma: LandformShape.Sigma.month)
                .map { (ridge: Landform.Ridge(name: series.name, shape: $0, fill: TodayLandform.Ground.fill(behind: index),
                                              tint: series.id.tint),
                        readings: series.readings) }
        }
        let range = ground.flatMap { ground in
            behind.isEmpty ? nil : Landform.Scrub.Range(frontName: front.name, frontTint: ground.frontTint(score: score),
                                                        behind: behind.map(\.readings))
        }
        return Landform(
            shape: shape, fill: ground?.frontFill(score: score) ?? TodayLandform.fill(score: score),
            ridges: behind.map(\.ridge),
            averageLabel: ground == nil ? front.averageLabel : nil,
            startLabel: TodayCopy.landformStart(now: groundEnd, context: context),
            endLabel: front.endLabel,
            leadingEdge: pane.leftPage.lowerBound, trailingEdge: pane.leftPage.upperBound,
            // The selected day's dot stands on its day of the window; the scrub readout is not shown for it.
            mark: days?.markUnit.map { Landform.Mark(unit: $0, days: TodayLandform.days) },
            scrub: interactive || scrubUnit != nil
                ? .init(readings: front.readings, frozenUnit: scrubUnit, range: range) : nil,
            // Portrait's trailing column runs down to the ground (the capsule and its link).
            readoutTrailing: pane.pose == .portrait ? pane.columns?.leading.upperBound : nil,
            readoutCeiling: ceiling ?? (groundCeiling > 0 ? groundCeiling : nil),
            onScrubbing: { scrubbing = $0 })
    }

    /// Recovery in front, on the window the page is on: today's, or the one an older day ends.
    private var recoverySeries: TodayLandform.Series {
        var series = TodayLandform.recovery(trend: trend, facts: facts, now: groundEnd, context: context)
        series.average = landformAverage
        series.averageLabel = landformAverageLabel
        series.endLabel = landformEndLabel
        return series
    }

    /// The range, when the page has one: recovery in front, sleep and strain behind it. An older day's
    /// window has no sleep or strain loaded, so it draws recovery alone.
    private var ground: TodayLandform.Ground? {
        guard days?.groundEnd == nil else { return nil }
        return range.flatMap {
            TodayLandform.ground(recovery: recoverySeries, others: TodayLandform.others($0, now: now, context: context))
        }
    }

    /// The row whose series leads the ground when recovery cannot be drawn:
    /// it carries the ground's dot, so the page names the hill it shows.
    private var leadingRow: TodayLandform.Series.ID? {
        ground.flatMap { $0.front.id == .recovery ? nil : $0.front.id }
    }

    /// The ground, fixed to the pane bottom: it never scrolls with the rows.
    private var landformLayer: some View { groundLayer(band: nil, resolvedGround: self.ground) }

    /// The ground with its ridge-top height overridden, and the lowest the
    /// page's text reaches over it given (the folded page's).
    @ViewBuilder
    private func groundLayer(band: CGFloat?, ceiling: CGFloat? = nil, resolvedGround: TodayLandform.Ground?) -> some View {
        if !holdsGround {
            GeometryReader { proxy in
                landform(size: proxy.size, band: band, ceiling: ceiling, resolvedGround: resolvedGround)
            }
            .ignoresSafeArea(.container, edges: [.bottom, .horizontal])
            .allowsHitTesting(false)
        }
    }

    // MARK: Landscape

    /// Left page: title and hero. Right page: the rows scroll in a window that
    /// ends above the capsule, which is pinned (capsule at y 556…606 of 670,
    /// 32 pt of bottom inset under its link). The ground is fixed behind both.
    @ViewBuilder
    private var landscape: some View {
        let right = pane.rightPage ?? pane.leftPage
        if pinsActions {
            let capsuleTop = pane.capsuleTop(underRowsEndingAt: rowsBottom)
            // Rows that reach the slot scroll in a window ending 12 pt above
            // it; shorter rows are all there, with the capsule 32 pt under them.
            let rowsWindow = capsuleTop < pane.capsuleTop ? capsuleTop - Theme.Spacing.xs : capsuleTop - 12
            ZStack(alignment: .topLeading) {
                landformLayer
                ScrollView {
                    overGround(VStack(alignment: .leading, spacing: 0) {
                        titleBlock
                        heroBlock.padding(.top, pane.heroTop - (pane.titleTop + pane.titleBlockHeight))
                    }, topOffset: pane.titleTop)
                    .frame(width: pane.leftWidth, alignment: .topLeading)
                    .padding(.top, pane.titleTop)
                    .padding(.leading, pane.leftPage.lowerBound)
                    .frame(width: pane.leftPage.upperBound + PaneGeometry.pageGap, alignment: .topLeading)
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(width: pane.leftPage.upperBound + PaneGeometry.pageGap, height: pane.size.height, alignment: .topLeading)
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        overnightRows.padding(.top, pane.rowsTop)
                        dayRows.padding(.top, Theme.Spacing.xl)
                    }
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { rowsBottom = $0 }
                    .padding(.bottom, 24)
                    .frame(width: pane.rightWidth, alignment: .topLeading)
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(width: pane.rightWidth, height: rowsWindow, alignment: .topLeading)
                .fadesBottomEdge()
                .padding(.leading, right.lowerBound)
                actions
                    .frame(width: pane.rightWidth, height: PaneGeometry.actionsHeight, alignment: .topLeading)
                    .padding(.leading, right.lowerBound)
                    .padding(.top, capsuleTop)
            }
        } else {
            flowing
        }
    }

    // MARK: Portrait

    /// Upper page: title and hero. Lower page: two columns, the overnight rows
    /// on the left and the day rows on the right, scrolling in a window above
    /// the pinned capsule. The ground is fixed to the pane bottom.
    @ViewBuilder
    private var portrait: some View {
        let columns = pane.columns
        let widthOne = columns.map { $0.leading.upperBound - $0.leading.lowerBound } ?? pane.leftWidth / 2
        let lowerTop = pane.lowerPageTop ?? 507
        // Two and a half rows: the next row peeks, so rows below are visibly there.
        let capsuleTop = lowerTop + 2.5 * pane.rowMinHeight + 22
        if pinsActions {
            ZStack(alignment: .topLeading) {
                landformLayer
                VStack(alignment: .leading, spacing: 0) {
                    titleBlock
                    HStack(alignment: .lastTextBaseline, spacing: PaneGeometry.columnGap) {
                        heroFigure.frame(width: widthOne, alignment: .leading)
                        heroCaption.frame(width: widthOne, alignment: .leading)
                    }
                    .daySlide(days)
                    .padding(.top, PaneGeometry.portraitHeroTop - (pane.titleTop + pane.titleBlockHeight))
                }
                .padding(.leading, pane.leftPage.lowerBound)
                .padding(.top, pane.titleTop)
                overGround(overnightRows)
                    .frame(width: widthOne, alignment: .topLeading)
                    .padding(.leading, columns?.leading.lowerBound ?? pane.leftPage.lowerBound)
                    .padding(.top, lowerTop)
                ScrollView {
                    dayRows.frame(width: widthOne, alignment: .topLeading)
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
        } else {
            flowing
        }
    }

    /// The accessibility-size fallback for the inner poses: nothing pinned.
    /// Landscape keeps the hero on the left page and the rows on the right.
    private var flowing: some View {
        FlowingPane(pane: pane) {
            VStack(alignment: .leading, spacing: Theme.Spacing.xl) {
                titleBlock
                heroBlock
            }
        } trailing: {
            VStack(alignment: .leading, spacing: Theme.Spacing.xl) {
                overnightRows
                dayRows
                actions
            }
        }
    }

    // MARK: Folded

    /// The least ground left under the figures before the page scrolls: the
    /// ridge stands this far above its own foot.
    static let foldedMinimumRelief: CGFloat = 40
    /// Clear space between the content (or the average label) and the ridge.
    static let foldedGroundGap: CGFloat = 12

    /// How the folded page shares its height between the content and the ground.
    struct FoldedGround: Equatable {
        /// The ridge-top's height above the pane's bottom.
        var band: CGFloat
        /// Where the content's window ends: it scrolls only if the content is taller.
        var windowBottom: CGFloat
        var overflows: Bool
    }

    /// The ground keeps its full height while the content ends above it, gives
    /// up height down to `foldedMinimumRelief` over its foot as the content
    /// grows, and only then does the content scroll in a window above it.
    static func foldedGround(contentBottom: CGFloat, pane: PaneGeometry, averageLabel: Bool,
                             dynamicTypeSize: DynamicTypeSize) -> FoldedGround {
        let base = LandformShape.Layout.pane(pane, frame: pane.size)
        let rise = averageLabel ? LandformShape.Layout.averageLabelRise(dynamicTypeSize) : 0
        let needed = pane.size.height - contentBottom - rise - foldedGroundGap
        let band = min(base.band, max(base.floor + foldedMinimumRelief, needed))
        let windowBottom = pane.size.height - band - rise - foldedGroundGap
        return FoldedGround(band: band, windowBottom: windowBottom, overflows: contentBottom > windowBottom + 0.5)
    }

    /// Whether the folded page's capsule and its link step away while a finger
    /// is on a range. The reading (the day over every hill's figure) needs
    /// `clearance` between the column and the ridge; the page keeps only an
    /// average label's rise there, so on most days it leaves less.
    static func foldedActionsCede(range: Bool, fit: FoldedGround, contentBottom: CGFloat, pane: PaneGeometry,
                                  clearance: CGFloat) -> Bool {
        guard range else { return false }
        return pane.size.height - fit.band - min(contentBottom, fit.windowBottom) < clearance
    }

    /// The gap between the day rows and the capsule at accessibility sizes.
    private static let foldedActionsGap: CGFloat = 24
    /// Scroll room under the capsule and its link at accessibility sizes: the
    /// inset every page keeps plus 36, so that scrolled to the end the link
    /// sits clear of the display's edge.
    private static let foldedBottomPadding: CGFloat = PaneGeometry.capsuleBottomInset + 36

    @ViewBuilder
    private var folded: some View {
        if pinsActions { foldedOneScreen } else { foldedScrolling }
    }

    /// Accessibility sizes: one column of rows, scrolling, with no ground.
    private var foldedScrolling: some View {
        let compact = pane.size.height < 700
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                titleBlock
                heroBlock.padding(.top, compact ? Theme.Spacing.md : Theme.Spacing.xxl)
                overnightRows.padding(.top, compact ? Theme.Spacing.md : Theme.Spacing.xl)
                dayRows.padding(.top, Theme.Spacing.xl)
                actions.padding(.top, Self.foldedActionsGap)
            }
            .padding(.leading, pane.leftPage.lowerBound)
            .padding(.trailing, pane.size.width - pane.leftPage.upperBound)
            .padding(.top, pane.titleTop(compact: compact))
            .padding(.bottom, Self.foldedBottomPadding + pane.bottomBar)
            .frame(width: pane.size.width, alignment: .topLeading)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    /// One screen: the column on the text edges over the fixed ground. The
    /// column is measured; the ground gives up height before it scrolls.
    private var foldedOneScreen: some View {
        let compact = pane.size.height < 700
        let resolvedGround = self.ground
        // A range's farthest ridge is named as high above the ridge as an average label stands.
        let ground = Self.foldedGround(
            contentBottom: foldedContentBottom, pane: pane,
            averageLabel: resolvedGround != nil || landformAverageLabel != nil,
            dynamicTypeSize: dynamicTypeSize)
        let cells = foldedCells
        // Under a finger on a range the capsule and its link step away, as the hills' names do, where
        // the page leaves the reading less height than it needs: it stands in their room until the
        // finger lifts.
        let cedes = Self.foldedActionsCede(range: resolvedGround != nil, fit: ground, contentBottom: foldedContentBottom,
                                           pane: pane, clearance: Landform.rangeReadingClearance(dynamicTypeSize))
        let away = cedes && (scrubbing || scrubUnit != nil)
        // The lowest the column is drawn over the ground: its end, or the capsule's top when that steps away.
        let text = cedes && foldedActionsTop > 0 ? foldedActionsTop - Theme.Spacing.lg : foldedContentBottom
        let ceiling = min(text, ground.windowBottom)
        return ZStack(alignment: .topLeading) {
            groundLayer(band: ground.band, ceiling: ceiling > 0 ? ceiling : nil, resolvedGround: resolvedGround)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 0) {
                        titleBlock
                        VStack(alignment: .leading, spacing: 0) {
                            foldedHero.padding(.top, compact ? Theme.Spacing.sm : Theme.Spacing.xxl)
                            figureGrid(cells).padding(.top, compact ? Theme.Spacing.lg : Theme.Spacing.xl)
                            foldedWorkouts.padding(.top, Theme.Spacing.sm)
                            foldedActions
                                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(Self.foldedContentSpace)).minY } action: {
                                    if abs(foldedActionsTop - $0) > 0.5 { foldedActionsTop = $0 }
                                }
                                .opacity(away ? 0 : 1)
                                .animation(reduceMotion ? nil : .easeOut(duration: away ? 0.15 : 0.25), value: away)
                                .padding(.top, Theme.Spacing.lg)
                        }
                        .daySlide(days)
                    }
                    .padding(.leading, pane.leftPage.lowerBound)
                    .padding(.trailing, pane.size.width - pane.leftPage.upperBound)
                    .padding(.top, pane.titleTop(compact: compact))
                    .frame(width: pane.size.width, alignment: .topLeading)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
                        if abs(foldedContentBottom - $0) > 0.5 { foldedContentBottom = $0 }
                    }
                    // Room to scroll the last line clear of the window's edge; none while it all fits.
                    if ground.overflows { Color.clear.frame(height: Theme.Spacing.sm) }
                }
                .coordinateSpace(name: Self.foldedContentSpace)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(width: pane.size.width, height: max(0, ground.windowBottom), alignment: .topLeading)
            .fadesBottomEdge(when: ground.overflows)
        }
    }

    /// The figure and its one-paragraph caption.
    private var foldedHero: some View {
        VStack(alignment: .leading, spacing: pane.heroCaptionGap) {
            heroFigure
            foldedCaption.frame(maxWidth: 356, alignment: .leading)
        }
    }

    /// The lead, what is left to say and the quiet comparison in one `Text`;
    /// the score's source on its own line under it.
    @ViewBuilder
    private var foldedCaption: some View {
        if loading {
            Color.clear.frame(height: 1)
        } else {
            let hero = TodayCopy.hero(facts, context: context, drivers: false)
            VStack(alignment: .leading, spacing: 2) {
                Self.captionText(hero).typeRole(.heroCaption)
                if let note = hero.note {
                    Text(note)
                        .typeRole(.heroCaption)
                        .foregroundStyle(Theme.Palette.ink2)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
        }
    }

    private static func captionText(_ hero: TodayCopy.Hero) -> Text {
        var text = Text(hero.lead).fontWeight(.semibold).foregroundColor(Theme.Palette.ink)
        if let rest = hero.rest {
            text = text + Text(" " + HeroCaptionView.bound(rest)).foregroundColor(Theme.Palette.ink)
        }
        if let quiet = hero.quiet {
            text = text + Text(" " + HeroCaptionView.bound(quiet)).foregroundColor(Theme.Palette.ink2)
        }
        return text
    }

    // MARK: Figure grid

    /// One cell of the folded page's grid, and where it goes.
    private struct GridCell: Identifiable {
        var cell: TodayCopy.Cell
        var identifier: String
        var action: () -> Void
        var id: String { cell.id }
    }

    /// Last night, then the day: Sleep, HRV, Resting HR; Strain, Steps and Calories (with Fuel).
    private var foldedCells: [GridCell] {
        var cells = [
            GridCell(cell: TodayCopy.sleepCell(facts, context: context), identifier: "today-cell-sleep") { onOpen(.sleep) },
            GridCell(cell: TodayCopy.hrvCell(facts, context: context), identifier: "today-cell-hrv") { onOpen(.hrv) },
            GridCell(cell: TodayCopy.rhrCell(facts, context: context), identifier: "today-cell-rhr") { onOpen(.rhr) },
            GridCell(cell: TodayCopy.strainCell(facts, now: now, context: context), identifier: "today-cell-strain") { onOpen(.strain) },
            GridCell(cell: TodayCopy.stepsCell(facts, context: context), identifier: "today-cell-steps") { onOpen(.steps) },
        ]
        if let fuel {
            cells.append(GridCell(cell: FuelCopy.caloriesCell(fuel, isToday: !isPast, context: context),
                                  identifier: "today-fuel", action: onOpenFuel))
        } else if loading, days != nil {
            // A day on its way keeps the cell's place, so the grid does not grow when its Fuel arrives.
            cells.append(GridCell(cell: .init(id: "fuel", figure: .value("—"), label: "Calories", note: nil),
                                  identifier: "today-fuel", action: onOpenFuel))
        }
        return cells
    }

    /// Three equal columns, figures on the canvas: no surfaces, rules or icons.
    private func figureGrid(_ cells: [GridCell]) -> some View {
        let column = GridItem(.flexible(), spacing: 12, alignment: .topLeading)
        return LazyVGrid(columns: [column, column, column], alignment: .leading, spacing: Theme.Spacing.xs) {
            ForEach(cells) { item in
                let view = gridCell(item.cell)
                if interactive {
                    Button(action: item.action) { view }
                        .buttonStyle(MarginRowButtonStyle())
                        .accessibilityIdentifier(item.identifier)
                } else {
                    view
                }
            }
        }
    }

    private func gridCell(_ cell: TodayCopy.Cell) -> some View {
        let shown = loading ? TodayCopy.Cell(id: cell.id, figure: cell.figure, label: cell.label, note: nil) : cell
        return VStack(alignment: .leading, spacing: 0) {
            cellFigure(shown.figure)
            Text(shown.label)
                .typeRole(.cellLabel)
                .foregroundStyle(Theme.Palette.ink)
            if let note = shown.note {
                Text(note)
                    .typeRole(.cellNote)
                    .foregroundStyle(Theme.Palette.ink2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(shown.accessibilityLabel)
    }

    /// A row's figure as `MarginRow` draws it: value in ink, unit in `ink2`, a dash quiet.
    private func cellFigure(_ figure: MarginRow.Figure, scales: Bool = true) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: MarginRow.unitGap) {
            Text(figure.text)
                .typeRole(.rowFigure)
                .foregroundStyle(figure.text == "—" ? Theme.Palette.ink3 : Theme.Palette.ink)
                .lineLimit(1)
                // A figure in a wrapping line keeps its natural width: a flow measures it unconstrained.
                .minimumScaleFactor(scales ? 0.7 : 1)
                .fixedSize(horizontal: !scales, vertical: false)
            if let unit = figure.unit {
                Text(unit)
                    .typeRole(.rowUnit)
                    .foregroundStyle(Theme.Palette.ink2)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
    }

    /// Today's workouts on one wrapping line: figure and sport, no time or note.
    /// Nothing at all when there are none.
    @ViewBuilder
    private var foldedWorkouts: some View {
        if let workouts, !workouts.isEmpty {
            StarterFlow(spacing: 20, lineSpacing: Theme.Spacing.xxs) {
                ForEach(workouts) { workout in
                    let built = TodayCopy.workoutRow(workout, context: context)
                    let item = HStack(alignment: .firstTextBaseline, spacing: 6) {
                        cellFigure(built.row.figure, scales: false)
                        Text(built.row.label)
                            .fontWeight(built.hard ? .bold : .semibold)
                            .typeRole(.cellLabel)
                            .foregroundStyle(Theme.Palette.ink)
                            .lineLimit(1)
                    }
                    .accessibilityElement(children: .combine)
                    if interactive {
                        NavigationLink { RunDetailView(id: workout.id) } label: { item }
                            .buttonStyle(MarginRowButtonStyle())
                    } else {
                        item
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("today-workouts")
        }
    }

    /// The capsule, and the quiet link beside it when it fits (in full, else
    /// short), under it when not.
    private var foldedActions: some View {
        let capsule = InkCapsule(title: "Review with Coach", action: onReview)
            .accessibilityIdentifier("today-review-with-coach")
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 20) {
                capsule
                foldedLink(analysisTitle)
            }
            if analysisShortTitle != nil {
                HStack(spacing: 20) {
                    capsule
                    foldedLink(analysisShortTitle, spokenTitle: analysisTitle)
                }
            }
            VStack(alignment: .leading, spacing: 14) {
                capsule
                foldedLink(analysisTitle)
            }
        }
        .allowsHitTesting(interactive)
    }

    /// The quiet link; a short title is still spoken in full. On a past day it
    /// is the way back to today.
    @ViewBuilder
    private func foldedLink(_ title: String?, spokenTitle: String? = nil) -> some View {
        if let days, days.isPast {
            backToToday(days)
        } else if analysisTitle != nil, let title {
            InkLink(title: title, action: onOpenAnalysis)
                .accessibilityLabel(spokenTitle ?? title)
                .accessibilityIdentifier("today-last-analysis")
        }
    }

    // MARK: Pieces

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 1) {
            if let days {
                // Shares its row with the day capsule (and a phone's Settings
                // capsule), so it scales down to fit and never wraps.
                DayTitleText(lines: days.lines,
                             available: pane.leftWidth - DayTitleLayout.reserve(settingsInRow: titleRowActions != nil))
                    .dayFade(days.lines.title)
                Text(days.lines.dateLine)
                    .typeRole(.date)
                    .foregroundStyle(Theme.Palette.ink2)
                    .accessibilityIdentifier("today-date-line")
                    .dayFade(days.lines.title)
            } else {
                Text("Today")
                    .typeRole(.pageTitle)
                    .foregroundStyle(Theme.Palette.ink)
                    .accessibilityAddTraits(.isHeader)
                Text(dateText)
                    .typeRole(.date)
                    .foregroundStyle(Theme.Palette.ink2)
            }
            if let refreshFailure {
                InkLink(title: refreshFailure.refreshLine, chevron: false, action: onRetry)
                    .accessibilityHint("Refreshes today’s readings")
            }
        }
    }

    private var dateText: String {
        Self.dateText(now, locale: context.locale, calendar: context.calendar)
    }

    /// "Thursday, December 10": the line under the title, also on the page
    /// Today shows when it could not load.
    static func dateText(_ now: Date, locale: Locale = .current, calendar: Calendar = .current) -> String {
        LocalizedDateFormatterCache.string(from: now, template: "EEEEMMMMd", calendar: calendar, locale: locale)
    }

    /// Figure above, caption below (landscape and folded).
    private var heroBlock: some View {
        VStack(alignment: .leading, spacing: pane.heroCaptionGap) {
            heroFigure
            // A large text size takes the page's whole measure.
            heroCaption.frame(maxWidth: dynamicTypeSize.isAccessibilitySize ? .infinity : 356, alignment: .leading)
        }
        .daySlide(days)
    }

    /// The recovery figure at the spec's full size: the glyphs are never
    /// scaled to fit. The frame is one em tall for layout only (the caption
    /// sits close underneath); the digits are taller than it and overflow
    /// into the room the page leaves around them. With no reading it is the
    /// figure's own dash, quiet, not a second heavy mark.
    private var heroFigure: some View {
        let size = pane.heroFigureSize
        let content = HStack(alignment: .firstTextBaseline, spacing: 0) {
            Group {
                if hero.hasReading {
                    Text(hero.figure)
                        .typeRole(.heroFigure(size: size))
                        .foregroundStyle(Theme.Palette.ink)
                } else {
                    // No letter-spacing on the dash: a negative tracking
                    // trims its advance and clips the end of the glyph.
                    Text("–")
                        .font(Theme.TypeRole.heroFigure(size: size).font(dynamicTypeSize))
                        .foregroundStyle(Theme.Palette.ink3)
                }
            }
            .lineLimit(1)
            .fixedSize()
            if hero.hasReading {
                Text(hero.unit)
                    .typeRole(.heroFigure(size: size * 0.42))
                    .foregroundStyle(Theme.Palette.ink2)
                    .fixedSize()
                    .padding(.leading, size * 0.04)
            }
        }
        .padding(.leading, hero.hasReading ? -size * 0.05 : 0)
        .frame(height: size, alignment: .leading)
        return Group {
            if interactive, hero.hasReading {
                Button { onOpen(hero.isVitals ? .hrv : .recovery) } label: { content }
                    .buttonStyle(MarginRowButtonStyle())
            } else {
                content
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(hero.accessibilityLabel
            ?? (hero.hasReading ? "Recovery, \(hero.figure) percent" : "Recovery, no reading yet"))
        .accessibilityHint(interactive && hero.hasReading ? (hero.isVitals ? "Opens history" : "Opens recovery history") : "")
    }

    @ViewBuilder
    private var heroCaption: some View {
        if loading {
            Color.clear.frame(height: 1)
        } else {
            let lead = Text(hero.lead).fontWeight(.semibold)
            VStack(alignment: .leading, spacing: 2) {
                Group {
                    if let rest = hero.rest { Text("\(lead) \(HeroCaptionView.bound(rest))") } else { lead }
                }
                .typeRole(.heroCaption)
                .foregroundStyle(Theme.Palette.ink)
                if let quiet = hero.quiet {
                    Text(HeroCaptionView.bound(quiet))
                        .typeRole(.heroCaption)
                        .foregroundStyle(Theme.Palette.ink2)
                }
                if let note = hero.note {
                    Text(note)
                        .typeRole(.heroCaption)
                        .foregroundStyle(Theme.Palette.ink2)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
        }
    }

    /// Every figure the page's rows show.
    private var rowFigures: [MarginRow.Figure] {
        [TodayCopy.sleepRow(facts, context: context), TodayCopy.hrvRow(facts, context: context),
         TodayCopy.rhrRow(facts, context: context), TodayCopy.strainRow(facts, now: now, context: context),
         TodayCopy.stepsRow(facts, context: context)].map(\.figure)
            + (workouts ?? []).map { TodayCopy.workoutRow($0, context: context).row.figure }
            + (fuel.map { [FuelCopy.todayRow($0, isToday: !isPast, context: context).figure] } ?? [])
    }

    private var overnightRows: some View {
        VStack(alignment: .leading, spacing: 0) {
            row(TodayCopy.sleepRow(facts, context: context), kind: .sleep, marked: leadingRow == .sleep)
            row(TodayCopy.hrvRow(facts, context: context), kind: .hrv)
            row(TodayCopy.rhrRow(facts, context: context), kind: .rhr)
        }
        .daySlide(days)
    }

    private var dayRows: some View {
        VStack(alignment: .leading, spacing: 0) {
            row(TodayCopy.strainRow(facts, now: now, context: context), kind: .strain, marked: leadingRow == .strain)
            row(TodayCopy.stepsRow(facts, context: context), kind: .steps)
            fuelRow
            workoutRows
        }
        .daySlide(days)
    }

    /// What has been eaten against the day's target; it opens Fuel.
    @ViewBuilder
    private var fuelRow: some View {
        if let fuel {
            let built = FuelCopy.todayRow(fuel, isToday: !isPast, context: context)
            let view = MarginRow(figure: built.figure, label: built.label, note: loading ? nil : built.note)
            if interactive {
                Button(action: onOpenFuel) { view }
                    .buttonStyle(MarginRowButtonStyle())
                    .accessibilityIdentifier("today-fuel")
            } else {
                view
            }
        }
    }

    @ViewBuilder
    private var workoutRows: some View {
        if let workouts {
            if workouts.isEmpty {
                // Said once, on the text edge, after a gap: not a note in the
                // label column, where it would read as a Steps note.
                Text(isPast ? "No workouts" : "No workouts yet today")
                    .typeRole(.rowNote)
                    .foregroundStyle(Theme.Palette.ink2)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .padding(.top, Theme.Spacing.xl)
                    .accessibilityIdentifier("today-no-workouts")
            } else {
                ForEach(workouts) { workout in
                    let built = TodayCopy.workoutRow(workout, context: context)
                    let view = MarginRow(figure: built.row.figure, label: built.row.label, note: built.row.note,
                                         emphasized: built.hard)
                    if interactive {
                        NavigationLink { RunDetailView(id: workout.id) } label: { view }
                            .buttonStyle(MarginRowButtonStyle())
                    } else {
                        view
                    }
                }
                .accessibilityIdentifier("today-workouts")
            }
        }
    }

    @ViewBuilder
    private func row(_ row: TodayCopy.Row, kind: MetricKind, marked: Bool = false) -> some View {
        let view = MarginRow(figure: row.figure, label: row.label, note: loading ? nil : row.note, marked: marked)
        if interactive {
            Button { onOpen(kind) } label: { view }
                .buttonStyle(MarginRowButtonStyle())
        } else {
            view
        }
    }

    /// The one primary action, and at most one quiet link under it, in `ink2`:
    /// the last analysis, or on a past day the way back to today.
    private var actions: some View {
        VStack(alignment: .leading, spacing: 14) {
            InkCapsule(title: "Review with Coach", action: onReview)
                .accessibilityIdentifier("today-review-with-coach")
            if let days, days.isPast {
                backToToday(days)
            } else if let analysisTitle {
                InkLink(title: analysisTitle, action: onOpenAnalysis)
                    .accessibilityIdentifier("today-last-analysis")
            }
        }
        .allowsHitTesting(interactive)
        .daySlide(days)
    }

    /// A link that goes back carries no chevron.
    private func backToToday(_ days: TodayDays) -> some View {
        InkLink(title: "Back to today", chevron: false, action: days.onToday)
            .accessibilityIdentifier("today-back-to-today")
    }
}

extension View {
    /// Keeps `offset` at how far this scroll view is scrolled: the scroll
    /// geometry on iOS 18, a geometry reader in the content before that
    /// (which reports `FoldedScrollKey`, Today's and Plans' folded pages).
    @ViewBuilder
    func trackingScrollOffset(_ offset: Binding<CGFloat>) -> some View {
        if #available(iOS 18, *) {
            onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, new in
                offset.wrappedValue = new
            }
        } else {
            onPreferenceChange(FoldedScrollKey.self) { offset.wrappedValue = $0 }
        }
    }
}

struct FoldedScrollKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

extension View {
    /// A row cut by the bottom of its scroll window fades out over the last
    /// 20 pt instead of being sliced mid-letter: an alpha mask, not a painted
    /// gradient, so the ground behind shows through.
    func fadesBottomEdge(_ height: CGFloat = 20) -> some View {
        fadesBottomEdge(height, when: true)
    }

    /// The same, only while `active`: a window whose content fits shows it whole
    /// (the mask stays, so the scroll view is not rebuilt when it starts to overflow).
    func fadesBottomEdge(_ height: CGFloat = 20, when active: Bool) -> some View {
        mask {
            VStack(spacing: 0) {
                Rectangle()
                LinearGradient(colors: [.black, active ? .clear : .black], startPoint: .top, endPoint: .bottom)
                    .frame(height: height)
            }
        }
    }
}
