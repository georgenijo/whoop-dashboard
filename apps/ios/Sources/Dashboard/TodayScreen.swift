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
    /// The day "Yesterday and earlier days" opens; nil while Day detail is off.
    let earlierDay: String?
    /// Title of the quiet link to the last analysis; nil when there is none.
    let analysisTitle: String?
    var refreshFailed = false
    let now: Date
    let pane: PaneGeometry
    var interactive = true
    var context = TodayCopyContext.current

    var onOpen: (KPITile.Href) -> Void = { _ in }
    var onReview: () -> Void = {}
    var onOpenAnalysis: () -> Void = {}
    var onRetry: () -> Void = {}

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var hero: TodayCopy.Hero { TodayCopy.hero(facts, context: context) }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if pane.pose == .landscape { landformLayer }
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

    /// The month as ground: bleeds off the leading and bottom edges (and the
    /// trailing edge outside landscape) and stops at the fold band.
    private func landform(size: CGSize) -> some View {
        let samples = TodayLandform.samples(trend: trend, now: now, calendar: context.calendar)
        let frame = CGSize(width: pane.pose == .landscape ? pane.bleedTrailing : size.width, height: size.height)
        let shape = LandformShape.make(samples: samples, days: TodayLandform.days, average: facts.recoveryAverage,
                                       layout: .pane(pane, frame: frame))
        return Landform(
            shape: shape, fill: TodayLandform.fill(score: facts.score),
            averageLabel: TodayCopy.averageLabel(facts.recoveryAverage, context: context),
            startLabel: TodayCopy.landformStart(now: now, context: context),
            endLabel: TodayCopy.landformEnd(facts, context: context),
            leadingEdge: pane.leftPage.lowerBound, trailingEdge: pane.leftPage.upperBound)
    }

    private var landformLayer: some View {
        GeometryReader { proxy in
            landform(size: proxy.size)
        }
        .ignoresSafeArea(.container, edges: [.bottom, .horizontal])
        .allowsHitTesting(false)
    }

    // MARK: Landscape

    private var landscape: some View {
        ScrollView {
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    titleBlock
                    heroBlock
                        .padding(.top, PaneGeometry.landscapeHeroTop - (pane.titleTop + 64))
                }
                .frame(width: pane.leftWidth, alignment: .topLeading)
                .padding(.top, pane.titleTop)
                .padding(.leading, pane.leftPage.lowerBound)
                Spacer(minLength: 0)
                // The right page: rows from the hero's cap height, the capsule
                // pinned 32 pt above the bottom.
                VStack(alignment: .leading, spacing: 0) {
                    overnightRows.padding(.top, PaneGeometry.landscapeRowsTop)
                    dayRows.padding(.top, 24)
                    Spacer(minLength: 24)
                    actions
                }
                .padding(.bottom, PaneGeometry.capsuleBottomInset)
                .frame(width: pane.rightWidth, alignment: .topLeading)
                .frame(minHeight: pane.size.height, alignment: .topLeading)
                .padding(.trailing, pane.size.width - (pane.rightPage?.upperBound ?? pane.size.width))
            }
            .frame(minHeight: pane.size.height, alignment: .topLeading)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    // MARK: Portrait

    private var portrait: some View {
        let columns = pane.columns
        let widthOne = columns.map { $0.leading.upperBound - $0.leading.lowerBound } ?? pane.leftWidth / 2
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                titleBlock
                HStack(alignment: .lastTextBaseline, spacing: PaneGeometry.columnGap) {
                    heroFigure.frame(width: widthOne, alignment: .leading)
                    heroCaption.frame(width: widthOne, alignment: .leading)
                }
                .padding(.top, PaneGeometry.portraitHeroTop - (pane.titleTop + 64))
                HStack(alignment: .top, spacing: PaneGeometry.columnGap) {
                    VStack(alignment: .leading, spacing: 0) { overnightRows }
                        .frame(width: widthOne, alignment: .topLeading)
                    VStack(alignment: .leading, spacing: 0) {
                        dayRows
                        actions.padding(.top, 22)
                    }
                    .frame(width: widthOne, alignment: .topLeading)
                }
                .padding(.top, max(24, (pane.lowerPageTop ?? 507) - (PaneGeometry.portraitHeroTop + 168)))
            }
            .padding(.leading, pane.leftPage.lowerBound)
            .padding(.top, pane.titleTop)
            // Room for the ridge under the rows: with more rows (workouts) the
            // ground moves down with them instead of sitting behind the text.
            .padding(.bottom, PaneGeometry.portraitGroundReserve)
            .frame(width: pane.size.width, alignment: .topLeading)
            .frame(minHeight: pane.size.height, alignment: .topLeading)
            .background(alignment: .bottom) {
                GeometryReader { proxy in landform(size: proxy.size) }
                    .allowsHitTesting(false)
            }
        }
        .ignoresSafeArea(.container, edges: [.bottom, .horizontal])
        .scrollBounceBehavior(.basedOnSize)
    }

    // MARK: Folded

    private var folded: some View {
        let compact = pane.size.height < 700
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                // First screen: title, number, caption, the overnight rows, the ground.
                VStack(alignment: .leading, spacing: 0) {
                    titleBlock
                    heroBlock.padding(.top, compact ? 16 : 30)
                    overnightRows.padding(.top, compact ? 16 : 24)
                }
                .padding(.leading, pane.leftPage.lowerBound)
                .padding(.top, compact ? 20 : pane.titleTop)
                .frame(width: pane.size.width, height: max(pane.size.height, 1), alignment: .topLeading)
                .background(alignment: .topLeading) { landformLayer }
                // The rest is one scroll down.
                VStack(alignment: .leading, spacing: 0) {
                    dayRows
                    actions.padding(.top, 34)
                }
                .padding(.leading, pane.leftPage.lowerBound)
                .padding(.top, 30)
                .padding(.bottom, PaneGeometry.capsuleBottomInset)
                .frame(width: pane.size.width, alignment: .topLeading)
            }
        }
        .scrollBounceBehavior(.basedOnSize)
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
            if refreshFailed {
                InkLink(title: "Couldn't refresh. Retry", action: onRetry)
            }
        }
    }

    private var dateText: String {
        let f = DateFormatter()
        f.locale = context.locale
        f.calendar = context.calendar
        f.timeZone = context.calendar.timeZone
        f.setLocalizedDateFormatFromTemplate("EEEEMMMMd")
        return f.string(from: now)
    }

    /// Figure above, caption below (landscape and folded).
    private var heroBlock: some View {
        VStack(alignment: .leading, spacing: pane.pose == .folded ? 4 : 10) {
            heroFigure
            heroCaption.frame(maxWidth: 356, alignment: .leading)
        }
    }

    private var heroFigure: some View {
        let size = pane.heroFigureSize
        let content = HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(hero.figure)
                .typeRole(.heroFigure(size: size))
                .foregroundStyle(Theme.Palette.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            if hero.hasReading {
                Text("%")
                    .typeRole(.heroFigure(size: size * 0.42))
                    .foregroundStyle(Theme.Palette.ink2)
                    .padding(.leading, size * 0.04)
            }
        }
        .padding(.leading, -size * 0.05)
        // A line box exactly one em tall, as the design specifies: the
        // glyphs are centered in it and the caption sits close underneath.
        .frame(height: size, alignment: .leading)
        return Group {
            if interactive, hero.hasReading {
                Button { onOpen(.recovery) } label: { content }
                    .buttonStyle(MarginRowButtonStyle())
            } else {
                content
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(hero.hasReading ? "Recovery, \(hero.figure) percent" : "Recovery, no reading yet")
        .accessibilityHint(interactive && hero.hasReading ? "Opens recovery history" : "")
    }

    private var heroCaption: some View {
        VStack(alignment: .leading, spacing: 2) {
            let lead = Text(hero.lead).fontWeight(.semibold)
            if let rest = hero.rest {
                Text("\(lead) \(rest)")
            } else {
                lead
            }
            if let quiet = hero.quiet {
                Text(quiet).foregroundStyle(Theme.Palette.ink2)
            }
        }
        .typeRole(.heroCaption)
        .foregroundStyle(Theme.Palette.ink)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    private var overnightRows: some View {
        VStack(alignment: .leading, spacing: 0) {
            row(TodayCopy.sleepRow(facts, context: context), href: .sleep)
            row(TodayCopy.hrvRow(facts, context: context), href: .recovery)
            row(TodayCopy.rhrRow(facts, context: context), href: .recovery)
        }
    }

    private var dayRows: some View {
        VStack(alignment: .leading, spacing: 0) {
            row(TodayCopy.strainRow(facts, now: now, context: context), href: .strain)
            row(TodayCopy.stepsRow(facts, context: context), href: .steps)
            workoutRows
        }
    }

    @ViewBuilder
    private var workoutRows: some View {
        if let workouts {
            if workouts.isEmpty {
                Text("No workouts yet today")
                    .typeRole(.rowNote)
                    .foregroundStyle(Theme.Palette.ink2)
                    .padding(.leading, pane.figureColumn)
                    .frame(maxWidth: .infinity, minHeight: pane.rowMinHeight - 12, alignment: .topLeading)
                    .accessibilityIdentifier("today-no-workouts")
            } else {
                ForEach(workouts) { workout in
                    let built = TodayCopy.workoutRow(workout, context: context)
                    let view = MarginRow(figure: built.row.figure, label: built.row.label, note: built.row.note,
                                         emphasized: built.hard)
                    if interactive {
                        NavigationLink { WorkoutDetailView(id: workout.id) } label: { view }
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
    private func row(_ row: TodayCopy.Row, href: KPITile.Href) -> some View {
        let view = MarginRow(figure: row.figure, label: row.label, note: row.note)
        if interactive {
            Button { onOpen(href) } label: { view }
                .buttonStyle(MarginRowButtonStyle())
        } else {
            view
        }
    }

    /// The one primary action, and the quiet links under it.
    private var actions: some View {
        VStack(alignment: .leading, spacing: 14) {
            InkCapsule(title: "Review with Coach", action: onReview)
                .accessibilityIdentifier("today-review-with-coach")
            VStack(alignment: .leading, spacing: 0) {
                if let analysisTitle {
                    InkLink(title: analysisTitle, action: onOpenAnalysis)
                        .accessibilityIdentifier("today-last-analysis")
                }
                if let earlierDay {
                    NavigationLink { DayDetailView(date: earlierDay) } label: {
                        HStack(spacing: 6) {
                            Text("Yesterday and earlier days").typeRole(.link)
                            Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).opacity(0.7)
                        }
                        .foregroundStyle(Theme.Palette.ink2)
                        .frame(minHeight: 44, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("today-earlier-days")
                }
            }
        }
        .allowsHitTesting(interactive)
    }
}
