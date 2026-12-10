import SwiftUI

/// Plans, drawn from plain values so it can be rendered in any pose with
/// fixtures. The hero is today's guidance as one sentence; the week's recovery
/// is the landform; saved plans are `MarginRow`s, or, with none, what a plan
/// would build on. One `InkCapsule` builds a plan with Coach, in the same
/// slot as Today's.
///
/// Layout follows `PaneGeometry`, like Today:
/// - landscape: guidance on the left page over the landform; on the right the
///   first saved plan at y 152 (the sentence's cap height), or, with none, the
///   head at y 128 and its rows below it, and the capsule pinned at y 556;
/// - portrait: guidance centered in the upper page; saved plans, or the head
///   and two rows of evidence, in the left column of the lower page; in the
///   right the third row and the capsule in Today's slot, nothing in the
///   fold band;
/// - folded: one column that scrolls in a window above the landform, which is
///   pinned to the pane bottom with its ridge between y 512 and 598.
struct PlansScreen: View {
    let plans: [WorkoutPlan]
    let recovery: PlanRecovery?
    /// Today's figures (strain, sleep) the guidance accounts for; nil when they didn't load.
    let facts: TodayFacts?
    /// What a plan would build on; nil until the activity log loads or when it fails.
    let buildOn: PlanBuildContext?
    let miles: Bool
    let now: Date
    let pane: PaneGeometry
    var interactive = true
    var context = TodayCopyContext.current
    /// Garmin workouts Coach scheduled ("On your watch"), under the plans; none shows nothing.
    var scheduled: [PlansScheduled.Row] = []

    var onBuild: () -> Void = {}
    var onOpenGuide: () -> Void = {}

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// Where landscape's right page ends, measured: the capsule follows it in a dense pane.
    @State private var rowsBottom: CGFloat = 0
    /// How far the folded page is scrolled; the ground sinks away with it.
    @State private var foldedScroll: CGFloat = 0
    /// Height of the folded page's column, measured.
    @State private var foldedColumnHeight: CGFloat = 0

    private var score: Double? { recovery?.today?.recoveryScore }
    private var band: RecoveryBand? {
        recovery?.today.map { RecoveryBand(serverBand: $0.band, score: $0.recoveryScore) }
    }
    private var hero: PlansGuidance.Hero {
        PlansGuidance.hero(score: score, band: band, facts: facts, context: context)
    }

    /// At accessibility text sizes nothing is pinned: the page is one scroll,
    /// the capsule in the flow, and the ground is left out.
    private var pinsActions: Bool { !dynamicTypeSize.isAccessibilitySize }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if pinsActions { landformLayer.offset(y: pane.pose == .folded ? foldedSunk : 0) }
            if !pinsActions {
                flowing
            } else {
                switch pane.pose {
                case .landscape: landscape
                case .portrait: portrait
                case .folded: folded
                }
            }
        }
        .environment(\.paneGeometry, pane)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: Landform

    private var landformSamples: PlansLandform.Built? {
        PlansLandform.samples(week: recovery?.week ?? [], today: recovery?.today?.date, context: context)
    }

    /// The week as ground. Its points run from 14 pt inside the leading text
    /// edge to 14 pt inside the trailing one, and each day's name is centered
    /// on its point.
    @ViewBuilder
    private func landform(size: CGSize) -> some View {
        if let data = landformSamples {
            let frame = CGSize(width: pane.pose == .landscape ? pane.bleedTrailing : size.width, height: size.height)
            let average = facts?.recoveryAverage ?? PlansLandform.mean(recovery?.week ?? [])
            let layout = Self.groundLayout(pane: pane, frame: frame)
            let shape = LandformShape.make(samples: data.samples, days: data.days, average: average, layout: layout,
                                           sigma: LandformShape.Sigma.exact)
            let fill = score.map { Landform.Fill(recoveryScore: $0) } ?? .ground
            ZStack(alignment: .topLeading) {
                Landform(
                    shape: shape, fill: fill,
                    averageLabel: TodayCopy.averageLabel(average, context: context),
                    startLabel: nil, endLabel: nil,
                    leadingEdge: pane.leftPage.lowerBound, trailingEdge: pane.leftPage.upperBound,
                    scrub: interactive ? .init(readings: data.readings) : nil)
                LandformPointLabels(labels: data.labels, layout: layout, color: fill.labelColor)
            }
            .frame(width: frame.width, height: frame.height, alignment: .topLeading)
        }
    }

    /// How far inside the text edges the first and last day's points sit.
    static let pointInset: CGFloat = 14

    /// The pane's landform layout with the points inset from the text edges.
    static func groundLayout(pane: PaneGeometry, frame: CGSize, band: CGFloat? = nil,
                             floor: CGFloat? = nil) -> LandformShape.Layout {
        var layout = LandformShape.Layout.pane(pane, frame: frame)
        layout.startX = pane.leftPage.lowerBound + pointInset
        layout.nowX = pane.leftPage.upperBound - pointInset
        if let band { layout.band = band }
        if let floor { layout.floor = floor }
        return layout
    }

    /// The ground, fixed to the pane bottom at full width: it never scrolls.
    private var landformLayer: some View {
        GeometryReader { proxy in landform(size: proxy.size) }
            .ignoresSafeArea(.container, edges: [.bottom, .horizontal])
            .allowsHitTesting(false)
    }

    // MARK: Poses

    /// Left page: the title and the sentence. Right page: the saved plans from
    /// y 152, or the head and rows of evidence from y 128, scroll in a window
    /// that ends above the capsule, which is pinned in Today's slot.
    private var landscape: some View {
        let right = pane.rightPage ?? pane.leftPage
        let capsuleTop = pane.capsuleTop(underRowsEndingAt: rowsBottom)
        let rowsWindow = capsuleTop < pane.capsuleTop ? capsuleTop - Theme.Spacing.xs : capsuleTop - 12
        return ZStack(alignment: .topLeading) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    titleBlock
                    heroBlock.padding(.top, PlansLayout.landscapeSentenceGap(pane))
                }
                .frame(width: pane.leftWidth, alignment: .topLeading)
                .padding(.top, pane.titleTop)
                .padding(.leading, pane.leftPage.lowerBound)
                .frame(width: pane.leftPage.upperBound + PaneGeometry.pageGap, alignment: .topLeading)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(width: pane.leftPage.upperBound + PaneGeometry.pageGap, height: pane.size.height, alignment: .topLeading)
            ScrollView {
                rightPage
                    .padding(.top, PlansLayout.landscapeRightTop(hasPlans: !plans.isEmpty, pane: pane))
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { rowsBottom = $0 }
                    .padding(.bottom, 24)
                    .frame(width: pane.rightWidth, alignment: .topLeading)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(width: pane.rightWidth, height: rowsWindow, alignment: .topLeading)
            .padding(.leading, right.lowerBound)
            actions
                .frame(width: pane.rightWidth, height: PaneGeometry.actionsHeight, alignment: .topLeading)
                .padding(.leading, right.lowerBound)
                .padding(.top, capsuleTop)
        }
    }

    /// Upper page: the title, then the sentence and what drove it, centered in
    /// the page below it. Lower page, with the first row at its top in both
    /// columns: saved plans, or the head and the first two rows of evidence, on
    /// the left; on the right the third row (when there is one) and the capsule
    /// in Today's slot. The ground is fixed along the bottom.
    private var portrait: some View {
        let columns = pane.columns
        let widthOne = columns.map { $0.leading.upperBound - $0.leading.lowerBound } ?? pane.leftWidth / 2
        let lowerTop = pane.lowerPageTop ?? 507
        let actionsTop = PlansLayout.portraitActionsTop(pane)
        let groundTop = pane.size.height - LandformShape.Layout.pane(pane, frame: pane.size).band
        let trailingX = columns?.trailing.lowerBound ?? pane.leftPage.lowerBound
        let split = PlansLayout.buildOnSplit(allBuildOnRows)
        return ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 0) {
                titleBlock
                heroBlock.frame(maxWidth: .infinity, minHeight: PlansLayout.portraitHeroRegion(pane), alignment: .leading)
            }
            .padding(.leading, pane.leftPage.lowerBound)
            .padding(.trailing, pane.size.width - pane.leftPage.upperBound)
            .padding(.top, pane.titleTop)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if plans.isEmpty {
                        emptyRows(leading: split.leading, compact: true)
                    } else {
                        savedRows
                    }
                    scheduledRows
                }
                .padding(.bottom, 24)
                .frame(width: widthOne, alignment: .topLeading)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(width: widthOne, height: max(0, groundTop - 12 - lowerTop), alignment: .topLeading)
            // Plans and the workouts on their way to the watch can run past
            // the window: the last row fades out instead of being sliced, as
            // Today's day rows do.
            .fadesBottomEdge()
            .padding(.leading, columns?.leading.lowerBound ?? pane.leftPage.lowerBound)
            .padding(.top, lowerTop)
            if plans.isEmpty, !split.trailing.isEmpty {
                buildOnList(split.trailing, figureColumn: PlansLayout.compactFigureColumn)
                    .frame(width: widthOne, alignment: .topLeading)
                    .padding(.leading, trailingX)
                    .padding(.top, lowerTop)
            }
            actions
                .frame(width: widthOne, alignment: .topLeading)
                .padding(.leading, trailingX)
                .padding(.top, actionsTop)
        }
    }

    /// One column. With no saved plans the first screen carries as many rows
    /// of evidence as leave the capsule and its link whole above the ridge,
    /// and stands still: the column is measured against the window, never cut
    /// by it. Anything longer (saved plans, more evidence, larger type) is one
    /// page that scrolls from anywhere, as Today does (`foldedPage`).
    private var folded: some View {
        let window = PlansLayout.foldedWindow(pane, hasGround: landformSamples != nil)
        let fitting = plans.isEmpty ? PlansLayout.foldedBuildOnCounts(available: allBuildOnRows.count) : []
        return ViewThatFits(in: .vertical) {
            ForEach(fitting, id: \.self) { count in
                foldedColumn(rows: Array(allBuildOnRows.prefix(count)))
                    // It fits only above the ridge: the rest of the pane is the ground's.
                    .padding(.bottom, max(0, pane.size.height - window))
            }
            foldedPage
        }
        .frame(width: pane.size.width, height: pane.size.height, alignment: .topLeading)
    }

    /// The whole column as one page: the title, the guidance, the plans and
    /// the capsule scroll together. The ground is pinned to the pane bottom
    /// and sinks away three times as fast as the page scrolls; the column is
    /// cut just above it, under a short fade, so a row never sits over the
    /// ground, and what the cut hides can't be pressed (`AboveFoldedCut`).
    private var foldedPage: some View {
        let compact = compactFolded
        let fade = Theme.Spacing.lg
        let window = PlansLayout.foldedWindow(pane, hasGround: true)
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                foldedHead
                rightPage(rows: allBuildOnRows).padding(.top, compact ? Theme.Spacing.md : Theme.Spacing.xl)
                actions.padding(.top, compact ? Theme.Spacing.xs : Theme.Spacing.lg)
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { foldedColumnHeight = $0 }
            .padding(.leading, pane.leftPage.lowerBound)
            .padding(.trailing, pane.size.width - pane.leftPage.upperBound)
            .padding(.top, pane.titleTop(compact: compact))
            .padding(.bottom, Self.foldedBottomPadding + pane.bottomBar)
            // A column that fits the display but runs past the ridge must
            // still scroll far enough to bring its end above the cut.
            .frame(minHeight: PlansLayout.foldedMinContentHeight(
                pane, columnBottom: pane.titleTop(compact: compact) + foldedColumnHeight,
                window: foldedCut.map { _ in window } ?? .infinity, fade: fade), alignment: .top)
            .frame(width: pane.size.width, alignment: .topLeading)
            .coordinateSpace(name: Self.foldedContentSpace)
            .mask(alignment: .top) {
                if let cut = foldedCut {
                    VStack(spacing: 0) {
                        Rectangle().frame(height: max(0, cut - fade))
                        LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                            .frame(height: fade)
                    }
                } else {
                    Rectangle()
                }
            }
            .background(alignment: .top) {
                GeometryReader { proxy in
                    Color.clear.preference(key: FoldedScrollKey.self,
                                           value: -proxy.frame(in: .named("plansFolded")).minY)
                }
            }
        }
        .coordinateSpace(name: "plansFolded")
        .trackingScrollOffset($foldedScroll)
        // It answers a drag from anywhere even when it fits, as Today does,
        // so pull to refresh works on a short page too.
        .scrollBounceBehavior(.always)
    }

    /// The folded column's content coordinates, where `foldedCut` is measured.
    static let foldedContentSpace = "plansFoldedContent"
    /// Scroll room under the capsule and its link, as on Today: scrolled to
    /// the end, the link sits clear of the bar and of the cut above the ground.
    private static let foldedBottomPadding: CGFloat = PaneGeometry.capsuleBottomInset + 36

    /// How far the folded ground has sunk: three times the scroll, at most the pane.
    private var foldedSunk: CGFloat { min(max(foldedScroll, 0) * 3, pane.size.height) }

    /// Where the folded column is cut, in its own coordinates: the window's
    /// end on the pinned ground, moved down by how far the ground has sunk
    /// and by how far the page has scrolled. Nil where nothing is cut (no
    /// ground, another pose, accessibility sizes).
    private var foldedCut: CGFloat? {
        guard pane.pose == .folded, pinsActions, landformSamples != nil else { return nil }
        let window = PlansLayout.foldedWindow(pane, hasGround: true)
        return window + foldedSunk + max(foldedScroll, 0)
    }

    private var compactFolded: Bool { pane.size.height < 700 }

    /// The title and the guidance: the top of the folded column.
    private var foldedHead: some View {
        VStack(alignment: .leading, spacing: 0) {
            titleBlock
            heroBlock.padding(.top, compactFolded ? Theme.Spacing.xs : Theme.Spacing.md)
        }
    }

    private func foldedColumn(rows: [TodayCopy.Row]) -> some View {
        let compact = compactFolded
        return VStack(alignment: .leading, spacing: 0) {
            foldedHead
            rightPage(rows: rows).padding(.top, compact ? Theme.Spacing.md : Theme.Spacing.xl)
            // A row's minimum height already leaves air under its one line.
            actions.padding(.top, compact ? Theme.Spacing.xs : Theme.Spacing.lg)
        }
        .padding(.leading, pane.leftPage.lowerBound)
        .padding(.trailing, pane.size.width - pane.leftPage.upperBound)
        .padding(.top, pane.titleTop(compact: compact))
        .frame(width: pane.size.width, alignment: .topLeading)
        .coordinateSpace(name: Self.foldedContentSpace)
    }

    /// The accessibility-size fallback: nothing pinned, no ground. Landscape
    /// keeps the guidance on the left page and the plans on the right.
    private var flowing: some View {
        FlowingPane(pane: pane) {
            VStack(alignment: .leading, spacing: Theme.Spacing.xl) {
                titleBlock
                heroBlock
            }
        } trailing: {
            VStack(alignment: .leading, spacing: Theme.Spacing.xl) {
                rightPage
                actions
            }
        }
    }

    // MARK: Pieces

    private var titleBlock: some View {
        Text("Plans")
            .typeRole(.pageTitle)
            .foregroundStyle(Theme.Palette.ink)
            .accessibilityAddTraits(.isHeader)
    }

    /// The sentence's size: 56 on 60 in landscape, 64 on 68 in portrait, where
    /// it has the whole upper page, and 48 on 52 folded.
    private var sentenceSize: CGFloat { PlansLayout.sentence(pane.pose, density: pane.density).size }
    private var sentenceLine: CGFloat { PlansLayout.sentence(pane.pose, density: pane.density).line }

    private var heroBlock: some View {
        let size = Theme.TypeRole.heroFigure(size: sentenceSize).scaledSize(dynamicTypeSize)
        let natural = Theme.TypeRole.heroFigure(size: sentenceSize).uiFont(pointSize: size).lineHeight
        return VStack(alignment: .leading, spacing: 12) {
            Text(hero.sentence)
                .font(.system(size: size, weight: .regular, design: .rounded))
                .tracking(pane.pose == .folded ? -1.2 : -1.5)
                .lineSpacing(sentenceLine * size / sentenceSize - natural)
                .foregroundStyle(Theme.Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, -3)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("plans-guidance")
            caption
                .frame(maxWidth: 372, alignment: .leading)
        }
    }

    private var caption: some View {
        let lead = Text(hero.lead).fontWeight(.semibold)
        return Group {
            if let rest = hero.rest { Text("\(lead) \(rest)") } else { lead }
        }
        .typeRole(.heroCaption)
        .foregroundStyle(Theme.Palette.ink)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    /// The saved plans, or what a plan would build on.
    /// Nothing is reserved for a head that saved plans don't have: their first
    /// row starts where the page's content starts.
    private var rightPage: some View { rightPage(rows: allBuildOnRows) }

    private func rightPage(rows: [TodayCopy.Row]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if plans.isEmpty {
                emptyRows(leading: rows, compact: false)
            } else {
                savedRows
            }
            scheduledRows
        }
    }

    /// The Garmin workouts Coach scheduled, under a head of their own, each
    /// dated by its day of the month over its weekday as the training log is.
    /// Nothing at all when there are none.
    @ViewBuilder
    private var scheduledRows: some View {
        if !scheduled.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Text(PlansScheduled.title)
                    .typeRole(.heroCaption)
                    .fontWeight(.semibold)
                    .foregroundStyle(Theme.Palette.ink)
                    .accessibilityAddTraits(.isHeader)
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(scheduled) { row in
                        MarginRow(figure: .day(row.dayNumber, row.weekday), label: row.name, note: row.note,
                                  quiet: row.pending)
                    }
                }
                .padding(.top, pane.pose == .folded ? Theme.Spacing.md : Theme.Spacing.xl)
            }
            .padding(.top, Theme.Spacing.xxl)
            .accessibilityIdentifier("plans-scheduled")
        }
    }

    /// The evidence a plan would build on.
    private var allBuildOnRows: [TodayCopy.Row] {
        buildOn.map { PlansBuildOn.rows($0, miles: miles, locale: context.locale, calendar: context.calendar) } ?? []
    }

    /// The head and rows of evidence. `compact` is portrait's left column, with
    /// a tighter figure column and head-to-rows gap; the rows it doesn't carry
    /// go in the right column (`buildOnList`).
    private func emptyRows(leading rows: [TodayCopy.Row], compact: Bool) -> some View {
        let hasRows = !allBuildOnRows.isEmpty
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Text("No plans yet")
                    .typeRole(.heroCaption)
                    .fontWeight(.semibold)
                    .foregroundStyle(Theme.Palette.ink)
                Text(hasRows ? "Here is what Coach would build on." : "Coach builds one from your recent training and recovery.")
                    .typeRole(.rowNote)
                    .foregroundStyle(Theme.Palette.ink2)
                    .padding(.vertical, 1.5)
                    .fixedSize(horizontal: false, vertical: true)
            }
            buildOnList(rows, figureColumn: compact ? PlansLayout.compactFigureColumn : nil)
                .padding(.top, rows.isEmpty ? 0 : (compact || pane.pose == .folded ? 16 : 24))
        }
        .accessibilityIdentifier("plans-empty")
    }

    private func buildOnList(_ rows: [TodayCopy.Row], figureColumn: CGFloat? = nil) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(rows) { row in
                MarginRow(figure: row.figure, label: row.label, note: row.note, figureColumn: figureColumn)
            }
        }
        .accessibilityIdentifier("plans-build-on")
    }

    private var savedRows: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(plans) { plan in
                let count = PlansPresentation.sessionCount(plan)
                // The figure column is 96 at every width, so "3 sessions" never crowds the title.
                let row = MarginRow(
                    figure: .value("\(count)", unit: count == 1 ? "session" : "sessions"),
                    label: plan.title, note: PlansPresentation.wrappingByPart(PlansPresentation.savedNote(plan)),
                    noteLineLimit: 2, figureColumn: 96)
                if interactive {
                    NavigationLink { PlanDetailView(plan: plan, recovery: recovery, buildOn: buildOn, miles: miles) } label: { row }
                        .buttonStyle(MarginRowButtonStyle())
                        .modifier(AboveFoldedCut(cut: foldedCut))
                } else {
                    row
                }
            }
        }
        .accessibilityIdentifier("plans-saved")
    }

    /// The one primary action, and the quiet link under it.
    private var actions: some View {
        VStack(alignment: .leading, spacing: 14) {
            InkCapsule(title: "Build a plan with Coach", action: onBuild)
                .accessibilityIdentifier("plans-build")
            InkLink(title: "How Coach reads recovery", action: onOpenGuide)
        }
        .modifier(AboveFoldedCut(cut: foldedCut))
        .allowsHitTesting(interactive)
    }
}

/// Takes touches only while the element's middle is above the folded cut:
/// a plan or the capsule still under the ground can't be pressed through it.
private struct AboveFoldedCut: ViewModifier {
    let cut: CGFloat?
    @State private var midY: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.frame(in: .named(PlansScreen.foldedContentSpace)).midY
            } action: { midY = $0 }
            .allowsHitTesting(cut.map { midY < $0 } ?? true)
    }
}

/// The week of recovery as the landform: one reading per day, oldest first.
enum PlansLandform {
    struct Built {
        var samples: [LandformShape.Sample]
        var days: Int
        var start: String
        var end: String
        /// One label per day: "Tue" … "Today".
        var labels: [String]
        /// What a finger on the ground reads, day by day.
        var readings: LandformReadings
    }

    /// Samples indexed by day from the first reading; the window runs to the last.
    static func samples(week: [PlanRecovery.Day], today: String?, context: TodayCopyContext = .current) -> Built? {
        let dated = week.compactMap { day -> (Date, Double)? in
            ChartDate.parse(String(day.date.prefix(10))).map { ($0, day.recoveryScore) }
        }.sorted { $0.0 < $1.0 }
        guard let first = dated.first, let last = dated.last, dated.count >= LandformShape.minimumSamples else { return nil }
        let calendar = context.calendar
        func offset(_ date: Date) -> Int {
            calendar.dateComponents([.day], from: calendar.startOfDay(for: first.0), to: calendar.startOfDay(for: date)).day ?? 0
        }
        let samples = dated.map { LandformShape.Sample(day: offset($0.0), value: $0.1) }
        let days = offset(last.0) + 1
        let isToday = today.map { String($0.prefix(10)) } == week.last.map { String($0.date.prefix(10)) }
        let labels = (0..<days).map { index -> String in
            if index == days - 1, isToday { return "Today" }
            let date = calendar.date(byAdding: .day, value: index, to: first.0) ?? first.0
            return context.weekdayShort(date)
        }
        let readings = LandformReadings.daily(samples, days: days, lastDay: last.0, unit: "%", calendar: calendar, locale: context.locale)
        return Built(samples: samples, days: days, start: labels.first ?? "", end: labels.last ?? "", labels: labels,
                     readings: readings)
    }

    static func mean(_ week: [PlanRecovery.Day]) -> Double? {
        week.isEmpty ? nil : week.map(\.recoveryScore).reduce(0, +) / Double(week.count)
    }
}

extension TodayCopyContext {
    /// "Mon".
    func weekdayShort(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = locale
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.setLocalizedDateFormatFromTemplate("EEE")
        return f.string(from: date)
    }
}
