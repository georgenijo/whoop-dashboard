import SwiftUI

/// Plans, drawn from plain values so it can be rendered in any pose with
/// fixtures. The hero is today's guidance as one sentence; the week's recovery
/// is the landform; saved plans are `MarginRow`s, or, with none, what a plan
/// would build on. One `InkCapsule` builds a plan with Coach, in the same
/// slot as Today's.
///
/// Layout follows `PaneGeometry`, like Today:
/// - landscape: guidance on the left page over the landform; on the right the
///   head at y 162, the rows from y 232 and the capsule pinned at y 556;
/// - portrait: guidance across the upper page; the head and rows in the left
///   column of the lower page and the capsule in the right, nothing in the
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

    var onBuild: () -> Void = {}
    var onOpenGuide: () -> Void = {}

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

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
            if pinsActions { landformLayer }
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

    /// Left page: the title and the sentence. Right page: the head at y 162 and
    /// the rows from y 232 scroll in a window that ends above the capsule,
    /// which is pinned in Today's slot.
    private var landscape: some View {
        let right = pane.rightPage ?? pane.leftPage
        return ZStack(alignment: .topLeading) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    titleBlock
                    heroBlock.padding(.top, PaneGeometry.landscapeHeroTop - (pane.titleTop + 64) - 9)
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
                    .padding(.top, PaneGeometry.landscapeHeadTop)
                    .padding(.bottom, 24)
                    .frame(width: pane.rightWidth, alignment: .topLeading)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(width: pane.rightWidth, height: pane.capsuleTop - 12, alignment: .topLeading)
            .padding(.leading, right.lowerBound)
            actions
                .frame(width: pane.rightWidth, height: PaneGeometry.actionsHeight, alignment: .topLeading)
                .padding(.leading, right.lowerBound)
                .padding(.top, pane.capsuleTop)
        }
    }

    /// Upper page: the title, the sentence and what drove it. Lower page: the
    /// head and rows in the left column, the capsule in the right; the ground
    /// is fixed along the bottom.
    private var portrait: some View {
        let columns = pane.columns
        let widthOne = columns.map { $0.leading.upperBound - $0.leading.lowerBound } ?? pane.leftWidth / 2
        let lowerTop = pane.lowerPageTop ?? 507
        let groundTop = pane.size.height - LandformShape.Layout.pane(pane, frame: pane.size).band
        return ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 0) {
                titleBlock
                heroBlock.padding(.top, 20)
            }
            .padding(.leading, pane.leftPage.lowerBound)
            .padding(.trailing, pane.size.width - pane.leftPage.upperBound)
            .padding(.top, pane.titleTop)
            ScrollView {
                rightPage.padding(.bottom, 24).frame(width: widthOne, alignment: .topLeading)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(width: widthOne, height: max(0, groundTop - 12 - lowerTop), alignment: .topLeading)
            .padding(.leading, columns?.leading.lowerBound ?? pane.leftPage.lowerBound)
            .padding(.top, lowerTop)
            actions
                .frame(width: widthOne, alignment: .topLeading)
                .padding(.leading, columns?.trailing.lowerBound ?? pane.leftPage.lowerBound)
                .padding(.top, lowerTop)
        }
    }

    /// One column in a window that ends just above the ridge, so what scrolls
    /// up disappears behind the ground rather than over it.
    private var folded: some View {
        let compact = pane.size.height < 700
        let ridgeTop = pane.size.height - LandformShape.Layout.pane(pane, frame: pane.size).band
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                titleBlock
                heroBlock.padding(.top, compact ? 10 : 16)
                rightPage.padding(.top, compact ? 20 : 28)
                actions.padding(.top, 24)
            }
            .padding(.leading, pane.leftPage.lowerBound)
            .padding(.trailing, pane.size.width - pane.leftPage.upperBound)
            .padding(.top, compact ? 20 : pane.titleTop)
            .padding(.bottom, 24)
            .frame(width: pane.size.width, alignment: .topLeading)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(width: pane.size.width, height: ridgeTop - 12, alignment: .topLeading)
    }

    /// The accessibility-size fallback: one scroll, no ground.
    private var flowing: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                titleBlock
                heroBlock.padding(.top, 24)
                rightPage.padding(.top, 24)
                actions.padding(.top, 24)
            }
            .padding(.leading, pane.leftPage.lowerBound)
            .padding(.trailing, pane.size.width - pane.leftPage.upperBound)
            .padding(.top, pane.titleTop)
            .padding(.bottom, PaneGeometry.capsuleBottomInset)
            .frame(width: pane.size.width, alignment: .topLeading)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    // MARK: Pieces

    private var titleBlock: some View {
        Text("Plans")
            .typeRole(.pageTitle)
            .foregroundStyle(Theme.Palette.ink)
            .accessibilityAddTraits(.isHeader)
    }

    /// The sentence's size: 56 on 60 in the inner poses, 48 on 52 folded.
    private var sentenceSize: CGFloat { pane.pose == .folded ? 48 : 56 }
    private var sentenceLine: CGFloat { pane.pose == .folded ? 52 : 60 }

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
    @ViewBuilder
    private var rightPage: some View {
        if plans.isEmpty {
            emptyRows
        } else {
            savedRows.padding(.top, PaneGeometry.landscapeBodyTop - PaneGeometry.landscapeHeadTop)
        }
    }

    private var emptyRows: some View {
        let all = buildOn.map { PlansBuildOn.rows($0, miles: miles, locale: context.locale, calendar: context.calendar) } ?? []
        // Folded, one row of evidence, so the whole capsule is on the first screen.
        let rows = pane.pose == .folded ? Array(all.prefix(1)) : all
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Text("No plans yet")
                    .typeRole(.heroCaption)
                    .fontWeight(.semibold)
                    .foregroundStyle(Theme.Palette.ink)
                Text(rows.isEmpty ? "Coach builds one from your recent training and recovery." : "Here is what Coach would build on.")
                    .typeRole(.rowNote)
                    .foregroundStyle(Theme.Palette.ink2)
                    .padding(.vertical, 1.5)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(rows) { row in
                    MarginRow(figure: row.figure, label: row.label, note: row.note,
                              labelColor: row.id == "longest" ? Theme.Palette.runText : Theme.Palette.ink)
                }
            }
            .padding(.top, rows.isEmpty ? 0 : 24)
            .accessibilityIdentifier("plans-build-on")
        }
        .accessibilityIdentifier("plans-empty")
    }

    private var savedRows: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(plans) { plan in
                let count = PlansPresentation.sessionCount(plan)
                // The figure column is 96 at every width, so "3 sessions" never crowds the title.
                let row = MarginRow(
                    figure: .value("\(count)", unit: count == 1 ? "session" : "sessions"),
                    label: plan.title, note: PlansPresentation.savedNote(plan),
                    noteLineLimit: 1, figureColumn: 96)
                if interactive {
                    NavigationLink { PlanDetailView(plan: plan, recovery: recovery, buildOn: buildOn, miles: miles) } label: { row }
                        .buttonStyle(MarginRowButtonStyle())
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
        .allowsHitTesting(interactive)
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
