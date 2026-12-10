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
/// - folded: title, figure, caption and the three overnight rows on the first
///   screen over the landform; everything else is one scroll down.
struct TodayScreen: View {
    let facts: TodayFacts
    let trend: [TrendPoint]
    /// Today's workouts; nil when there is nothing trustworthy to say about them.
    let workouts: [StrainPayload.TodayWorkout]?
    /// Title of the quiet link to the last analysis; nil when there is none.
    let analysisTitle: String?
    /// Why the last refresh failed, while the page still shows older readings.
    var refreshFailure: LoadFailure?
    /// The Whoop connection has lapsed: one quiet line under the date says so
    /// and opens the Whoop page, as the web's Today does. A refresh failure,
    /// which is about this page's own readings, takes the line first.
    var whoopReconnect = false
    /// Waiting for the first load: the page is drawn as it will stand, every
    /// figure a quiet dash and no sentence, so nothing claims a reading is missing.
    var loading = false
    let now: Date
    let pane: PaneGeometry
    var interactive = true
    var context = TodayCopyContext.current
    /// Holds the ground's scrub on this day of the month with no finger (renders).
    var scrubUnit: Int?
    /// Today's Fuel (Coach Lab): calories eaten and what's left; nil shows no row.
    var fuel: FuelDay?

    var onOpen: (MetricKind) -> Void = { _ in }
    var onOpenFuel: () -> Void = {}
    var onReview: () -> Void = {}
    var onOpenAnalysis: () -> Void = {}
    var onRetry: () -> Void = {}
    var onReconnectWhoop: () -> Void = {}

    /// The line under the date while the Whoop connection needs renewing.
    static let whoopReconnectLine = "Your Whoop connection expired. Reconnect"

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// How far the folded page is scrolled; the ground sinks away with it.
    @State private var foldedScroll: CGFloat = 0
    /// Where landscape's rows end, measured: the capsule follows them in a dense pane.
    @State private var rowsBottom: CGFloat = 0

    private var hero: TodayCopy.Hero { TodayCopy.hero(facts, context: context) }

    /// At accessibility text sizes nothing is pinned: the page is one scroll,
    /// the capsule in the flow, and the ground is left out.
    private var pinsActions: Bool { !dynamicTypeSize.isAccessibilitySize }

    var body: some View {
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
    }

    // MARK: Landform

    /// The month as ground: bleeds off the leading and bottom edges (and the
    /// trailing edge outside landscape) and stops at the fold band.
    private func landform(size: CGSize) -> some View {
        let samples = TodayLandform.samples(trend: trend, now: now, calendar: context.calendar)
        let readings = TodayLandform.readings(trend: trend, now: now, calendar: context.calendar, locale: context.locale)
        let frame = CGSize(width: pane.pose == .landscape ? pane.bleedTrailing : size.width, height: size.height)
        let shape = LandformShape.make(samples: samples, days: TodayLandform.days, average: facts.recoveryAverage,
                                       layout: .pane(pane, frame: frame), sigma: LandformShape.Sigma.month)
        return Landform(
            shape: shape, fill: TodayLandform.fill(score: facts.score),
            averageLabel: TodayCopy.averageLabel(facts.recoveryAverage, context: context),
            startLabel: TodayCopy.landformStart(now: now, context: context),
            endLabel: TodayCopy.landformEnd(facts, context: context),
            leadingEdge: pane.leftPage.lowerBound, trailingEdge: pane.leftPage.upperBound,
            scrub: interactive || scrubUnit != nil ? .init(readings: readings, frozenUnit: scrubUnit) : nil)
    }

    /// The ground, fixed to the pane bottom: it never scrolls with the rows.
    private var landformLayer: some View {
        GeometryReader { proxy in
            landform(size: proxy.size)
        }
        .ignoresSafeArea(.container, edges: [.bottom, .horizontal])
        .allowsHitTesting(false)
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
                    VStack(alignment: .leading, spacing: 0) {
                        titleBlock
                        heroBlock.padding(.top, pane.heroTop - (pane.titleTop + pane.titleBlockHeight))
                    }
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
                    .padding(.top, PaneGeometry.portraitHeroTop - (pane.titleTop + pane.titleBlockHeight))
                }
                .padding(.leading, pane.leftPage.lowerBound)
                .padding(.top, pane.titleTop)
                overnightRows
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

    /// One column, contiguous: title, figure, caption, the overnight rows, a
    /// 24 pt gap, the day rows, the capsule. The ground is fixed to the pane
    /// bottom with its ridge between y 512 and 598 of 667; when the page
    /// scrolls it sinks away and the rows scroll above it, so there is never a
    /// band of ground between two groups of rows.
    /// The gap between the day rows and the capsule (it was 34).
    private static let foldedActionsGap: CGFloat = 24
    /// Scroll room under the capsule and its link: the inset every page keeps
    /// plus 36, so that scrolled to the end the link sits clear of the display's
    /// edge and of the clip above the ground, never cut in half.
    private static let foldedBottomPadding: CGFloat = PaneGeometry.capsuleBottomInset + 36

    private var folded: some View {
        let compact = pane.size.height < 700
        // Rows are clipped 12 pt above the ridge and its average label.
        let clipTop = LandformShape.Layout.textFloor(
            pane, averageLabel: TodayCopy.averageLabel(facts.recoveryAverage, context: context) != nil, gap: 12,
            dynamicTypeSize: dynamicTypeSize)
        let scrolled = max(foldedScroll, 0)
        // The ground sinks three times as fast as the page scrolls, and the
        // rows are clipped just above it: they appear from under the ridge's
        // line, never over the ground.
        let sunk = min(scrolled * 3, pane.size.height)
        return ZStack(alignment: .topLeading) {
            if pinsActions {
                landformLayer.offset(y: sunk)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    titleBlock
                    heroBlock.padding(.top, compact ? Theme.Spacing.md : Theme.Spacing.xxl)
                    overnightRows.padding(.top, compact ? Theme.Spacing.md : Theme.Spacing.xl)
                    // The rows under the first screen: clipped above the ground,
                    // in the page's own coordinates (the page has scrolled by
                    // `scrolled`, the ground has sunk by `sunk`).
                    VStack(alignment: .leading, spacing: 0) {
                        dayRows.padding(.top, Theme.Spacing.xl)
                        actions.padding(.top, Self.foldedActionsGap)
                    }
                    .mask {
                        GeometryReader { proxy in
                            let top = proxy.frame(in: .named("todayFoldedContent")).minY
                            Rectangle()
                                .frame(width: proxy.size.width,
                                       height: pinsActions ? max(0, clipTop + sunk + scrolled - top) : proxy.size.height)
                        }
                    }
                    // Not a sliver of a row over the ground on the first screen:
                    // the rows come in over the first few points of scroll.
                    .opacity(pinsActions ? min(1, scrolled / 24) : 1)
                    .allowsHitTesting(!pinsActions || scrolled > 8)
                }
                .padding(.leading, pane.leftPage.lowerBound)
                .padding(.trailing, pane.size.width - pane.leftPage.upperBound)
                .padding(.top, pane.titleTop(compact: compact))
                .padding(.bottom, Self.foldedBottomPadding + pane.bottomBar)
                .frame(width: pane.size.width, alignment: .topLeading)
                .coordinateSpace(name: "todayFoldedContent")
                .background(alignment: .top) {
                    GeometryReader { proxy in
                        Color.clear.preference(key: FoldedScrollKey.self, value: -proxy.frame(in: .named("todayFolded")).minY)
                    }
                }
            }
            .coordinateSpace(name: "todayFolded")
            .trackingScrollOffset($foldedScroll)
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    // MARK: Pieces

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text("Today")
                .typeRole(.pageTitle)
                .foregroundStyle(Theme.Palette.ink)
                .accessibilityAddTraits(.isHeader)
            Text(dateText)
                .typeRole(.date)
                .foregroundStyle(Theme.Palette.ink2)
            if let refreshFailure {
                InkLink(title: refreshFailure.refreshLine, chevron: false, action: onRetry)
                    .accessibilityHint("Refreshes today’s readings")
            } else if whoopReconnect {
                // It goes somewhere (the Whoop page), so it keeps its chevron.
                InkLink(title: Self.whoopReconnectLine, action: onReconnectWhoop)
                    .accessibilityHint("Opens your Whoop connection in Settings")
                    .accessibilityIdentifier("today-whoop-reconnect")
                    .allowsHitTesting(interactive)
            }
        }
    }

    private var dateText: String {
        Self.dateText(now, locale: context.locale, calendar: context.calendar)
    }

    /// "Thursday, December 10": the line under the title, also on the page
    /// Today shows when it could not load.
    static func dateText(_ now: Date, locale: Locale = .current, calendar: Calendar = .current) -> String {
        let f = DateFormatter()
        f.locale = locale
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.setLocalizedDateFormatFromTemplate("EEEEMMMMd")
        return f.string(from: now)
    }

    /// Figure above, caption below (landscape and folded).
    private var heroBlock: some View {
        VStack(alignment: .leading, spacing: pane.heroCaptionGap) {
            heroFigure
            // A large text size takes the page's whole measure.
            heroCaption.frame(maxWidth: dynamicTypeSize.isAccessibilitySize ? .infinity : 356, alignment: .leading)
        }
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
            + (fuel.map { [FuelCopy.todayRow($0, context: context).figure] } ?? [])
    }

    private var overnightRows: some View {
        VStack(alignment: .leading, spacing: 0) {
            row(TodayCopy.sleepRow(facts, context: context), kind: .sleep)
            row(TodayCopy.hrvRow(facts, context: context), kind: .hrv)
            row(TodayCopy.rhrRow(facts, context: context), kind: .rhr)
        }
    }

    private var dayRows: some View {
        VStack(alignment: .leading, spacing: 0) {
            row(TodayCopy.strainRow(facts, now: now, context: context), kind: .strain)
            row(TodayCopy.stepsRow(facts, context: context), kind: .steps)
            fuelRow
            workoutRows
        }
    }

    /// What has been eaten against the day's target; it opens Fuel.
    @ViewBuilder
    private var fuelRow: some View {
        if let fuel {
            let built = FuelCopy.todayRow(fuel, context: context)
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
                Text("No workouts yet today")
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
    private func row(_ row: TodayCopy.Row, kind: MetricKind) -> some View {
        let view = MarginRow(figure: row.figure, label: row.label, note: loading ? nil : row.note)
        if interactive {
            Button { onOpen(kind) } label: { view }
                .buttonStyle(MarginRowButtonStyle())
        } else {
            view
        }
    }

    /// The one primary action, and at most one quiet link under it, in `ink2`.
    private var actions: some View {
        VStack(alignment: .leading, spacing: 14) {
            InkCapsule(title: "Review with Coach", action: onReview)
                .accessibilityIdentifier("today-review-with-coach")
            if let analysisTitle {
                InkLink(title: analysisTitle, action: onOpenAnalysis)
                    .accessibilityIdentifier("today-last-analysis")
            }
        }
        .allowsHitTesting(interactive)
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
        mask {
            VStack(spacing: 0) {
                Rectangle()
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: height)
            }
        }
    }
}
