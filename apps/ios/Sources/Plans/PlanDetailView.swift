import SwiftUI

/// A saved plan. Landscape: the week on the left page, 32 pt under the
/// plan's why, and the chosen day's exercises on the right, its head level
/// with the why at y 116. Portrait: the week in the upper page, the exercises
/// in two columns in the lower. Folded and on a phone: one scrolling page,
/// the week as one line a day, each day opening its own page, and the
/// capsule after the last day instead of pinned over the page's foot.
struct PlanDetailView: View {
    let plan: WorkoutPlan
    /// Today's recovery, for the sentence under the title. Optional: the
    /// detail view also opens from places that only have the plan.
    var recovery: PlanRecovery? = nil
    /// The running log, for the ramp a running plan stands on.
    var buildOn: PlanBuildContext? = nil
    var miles = true

    @State private var showsGuide = false

    var body: some View {
        PaneReader { pane in
            TitledPane(pane: pane) { pane in
                PlanDetailScreen(plan: plan, recovery: recovery, buildOn: buildOn, miles: miles, pane: pane,
                                 onOpenGuide: { showsGuide = true })
            }
        }
        .background(Theme.Palette.canvas)
        .pageTitle(plan.title)
        .sheet(isPresented: $showsGuide) { RecoveryGuideSheet() }
    }
}

/// The weekly miles a running plan stands on.
enum PlanRamp {
    struct Built: Equatable {
        /// Weekly distance in the display unit, oldest first.
        var values: [Double]
        var labels: [String]
        /// "Miles a week, the last five weeks".
        var caption: String
    }

    /// A plan is a running plan when its tag or title says so.
    static func isRunning(_ plan: WorkoutPlan) -> Bool {
        let words = ["run", "marathon", "5k", "10k"]
        let text = "\(plan.tag ?? "") \(plan.title)".lowercased()
        return words.contains { text.contains($0) }
    }

    static func build(plan: WorkoutPlan, buildOn: PlanBuildContext?, miles: Bool,
                      locale: Locale = .current) -> Built? {
        guard isRunning(plan), let buildOn else { return nil }
        let weeks = PlansBuildOn.buildWeeks(buildOn)
        guard weeks.count >= LandformShape.minimumSamples else { return nil }
        let values = weeks.map { miles ? $0 / 1609.344 : $0 / 1000 }
        let copy = TodayCopyContext(locale: locale, calendar: .current)
        let labels = values.map { copy.number($0, fractionDigits: 1...1) }
        let count = weeks.count
        let words = [3: "three", 4: "four", 5: "five", 6: "six", 7: "seven", 8: "eight"]
        let unit = miles ? "Miles" : "Kilometers"
        return Built(values: values, labels: labels,
                     caption: "\(unit) a week, the last \(words[count] ?? "\(count)") weeks")
    }
}

/// The plan, drawn from plain values for any pose.
struct PlanDetailScreen: View {
    let plan: WorkoutPlan
    var recovery: PlanRecovery? = nil
    var buildOn: PlanBuildContext? = nil
    var miles = true
    let pane: PaneGeometry
    var interactive = true
    /// The day shown on the right page at first; today's, else the first session.
    var initialSelection: Int?
    /// When "today" is, for marking today's day on the plan being followed.
    var now: Date = Date()
    var onOpenGuide: () -> Void = {}

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.drawsPageTitle) private var drawsPageTitle
    @State private var selected: Int?
    /// How far the session window is scrolled.
    @State private var sessionsScrolled: CGFloat = 0
    /// How far portrait's exercise window is scrolled.
    @State private var exercisesScrolled: CGFloat = 0

    init(plan: WorkoutPlan, recovery: PlanRecovery? = nil, buildOn: PlanBuildContext? = nil, miles: Bool = true,
         pane: PaneGeometry, interactive: Bool = true, initialSelection: Int? = nil, now: Date = Date(),
         onOpenGuide: @escaping () -> Void = {}) {
        self.plan = plan
        self.recovery = recovery
        self.buildOn = buildOn
        self.miles = miles
        self.pane = pane
        self.interactive = interactive
        self.initialSelection = initialSelection
        self.now = now
        self.onOpenGuide = onOpenGuide
        _selected = State(initialValue: initialSelection)
    }

    private var days: [WorkoutPlan.Day] { plan.plan.days }
    private var today: Int? { PlansPresentation.todayIndex(plan, now: now) }
    private var current: Int? {
        if let selected, days.indices.contains(selected) { return selected }
        if let today, PlansPresentation.hasDetails(days[today]) { return today }
        return days.firstIndex(where: PlansPresentation.isSession) ?? days.firstIndex(where: PlansPresentation.hasDetails)
    }
    /// The week's margin: each day's weekday, "Today" on today's, or none
    /// at all when the plan's days are not named for weekdays.
    private var margins: [String?] {
        days.indices.map { index in
            index == today ? "Today" : PlansPresentation.dayTitle(days[index].name).shortWeekday
        }
    }
    private var ramp: PlanRamp.Built? { PlanRamp.build(plan: plan, buildOn: buildOn, miles: miles) }
    private var effort: PlanEffort.Built? { PlanEffort.build(plan: plan) }

    /// At accessibility text sizes nothing is pinned: the page is one scroll.
    private var pinsActions: Bool { !dynamicTypeSize.isAccessibilitySize }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if pinsActions, pane.pose != .folded { landformLayer }
            if !pinsActions || pane.pose == .folded {
                document
            } else {
                switch pane.pose {
                case .landscape: landscape
                case .portrait: portrait
                case .folded: document
                }
            }
        }
        .environment(\.paneGeometry, pane)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.Palette.canvas)
    }

    // MARK: Ground

    /// What the page stands on.
    private struct Ground {
        var values: [Double]
        var labels: [String]
        var caption: String
        var fill: Landform.Fill
    }

    /// A running plan stands on its weekly miles, in running's blue; any other
    /// plan on its own week's effort, in the neutral ground, so a lifting plan
    /// does not leave the bottom of the page empty. Both run along the bottom
    /// of the left page (the whole width in portrait). A plan with nothing to
    /// stand on stands on the canvas.
    private var ground: Ground? {
        if let ramp { return Ground(values: ramp.values, labels: ramp.labels, caption: ramp.caption, fill: .run) }
        if let effort { return Ground(values: effort.values, labels: [], caption: effort.caption, fill: .ground) }
        return nil
    }

    /// The ground's caption starts this far above the ridge under it.
    static let groundCaptionRise: CGFloat = 41

    @ViewBuilder
    private func landform(size: CGSize) -> some View {
        if let ground {
            let frame = CGSize(width: pane.pose == .landscape ? pane.bleedTrailing : size.width, height: size.height)
            let layout = PlansScreen.groundLayout(pane: pane, frame: frame, band: PlansLayout.detailGroundBand(pane),
                                                  floor: PlansLayout.detailGroundFloor(pane))
            let samples = ground.values.enumerated().map { LandformShape.Sample(day: $0.offset, value: $0.element) }
            let shape = LandformShape.make(samples: samples, days: ground.values.count, average: nil, layout: layout,
                                           sigma: LandformShape.Sigma.exact)
            let fill = ground.fill
            // The caption sits 32 pt above the ridge under it, on the text edge.
            let width = ceil((ground.caption as NSString).size(withAttributes: [
                .font: UIFont.systemFont(ofSize: 13, weight: .medium)]).width)
            let ridge = stride(from: pane.leftPage.lowerBound, through: pane.leftPage.lowerBound + width, by: 6)
                .map { shape?.ridgeY(at: $0) ?? frame.height }.min() ?? frame.height
            ZStack(alignment: .topLeading) {
                Landform(shape: shape, fill: fill, averageLabel: nil, startLabel: nil, endLabel: nil,
                         leadingEdge: pane.leftPage.lowerBound, trailingEdge: pane.leftPage.upperBound)
                LandformPointLabels(labels: ground.labels, layout: layout, color: fill.labelColor, centerFromBottom: PlansLayout.detailLabelCenter(pane))
                Text(ground.caption)
                    .typeRole(.chartLabel)
                    .foregroundStyle(Theme.Palette.ink2)
                    .lineLimit(1)
                    .fixedSize()
                    .offset(x: pane.leftPage.lowerBound, y: ridge - Self.groundCaptionRise)
            }
            .frame(width: frame.width, height: frame.height, alignment: .topLeading)
        }
    }

    private var landformLayer: some View {
        GeometryReader { proxy in landform(size: proxy.size) }
            .ignoresSafeArea(.container, edges: [.bottom, .horizontal])
            .allowsHitTesting(false)
    }

    // MARK: Poses

    /// Left page: the title, the note and why, and the sessions 32 pt under
    /// them. Right page: the chosen session's head level with "Why this plan"
    /// and its exercises 32 pt under it, with the capsule pinned in Today's slot.
    private var landscape: some View {
        let right = pane.rightPage ?? pane.leftPage
        let pageWidth = pane.leftPage.upperBound + PaneGeometry.pageGap
        // A plan of many sessions scrolls in a window that ends above the
        // ground's caption, never over the ground and its figures.
        let leftWindow = ground == nil ? pane.size.height
            : pane.size.height - PlansLayout.groundBand - Self.groundCaptionRise - Theme.Spacing.xs
        return ZStack(alignment: .topLeading) {
            // The window rests on a whole session (`WholeRowWindow`), as every
            // other window over a ground does: the next session's number never
            // shows as a stroke just above the ground's caption.
            WholeRowWindow(height: leftWindow, fullHeight: leftWindow, sinkLimit: 0, rowPitch: pane.rowMinHeight,
                           scrolled: $sessionsScrolled) {
                VStack(alignment: .leading, spacing: 0) {
                    header.reportsRestingBottom(true)
                    sessionList(spacing: 0, resting: true).padding(.top, PlansLayout.detailLandscapeSessionGap)
                }
                .padding(.top, pane.titleTop)
                .padding(.bottom, ground == nil ? 24 : Theme.Spacing.xl)
                .frame(width: pane.leftWidth, alignment: .topLeading)
                .padding(.leading, pane.leftPage.lowerBound)
                .frame(width: pageWidth, alignment: .topLeading)
            }
            .frame(width: pageWidth, height: leftWindow, alignment: .topLeading)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    exerciseHead
                    exerciseRows.padding(.top, PlansLayout.detailLandscapeSessionGap)
                }
                .padding(.top, PlansLayout.detailLandscapeHeadTop)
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

    /// Upper page: the title, note and why on the left, the sessions on the
    /// right, spaced to fill the page above the fold band. Lower page: the
    /// chosen session's head across the top, its exercises two abreast under
    /// it, and the capsule bottom-aligned under the right column. The
    /// sessions and the exercises each scroll in a window that rests on a
    /// whole row (`WholeRowWindow`): a plan of six sessions was cut through
    /// the fifth's note at the fold band, and a session's second exercise
    /// through its note above the capsule.
    private var portrait: some View {
        let columns = pane.columns
        let widthOne = columns.map { $0.leading.upperBound - $0.leading.lowerBound } ?? pane.leftWidth / 2
        let lowerTop = pane.lowerPageTop ?? 507
        let top = pane.contentTop(drawsTitle: drawsPageTitle)
        let upperHeight = max(0, (pane.upperPageBottom ?? 451) - 12 - top)
        let actionsTop = PlansLayout.detailActionsTop(pane, hasGround: ground != nil)
        let rhythm = PlansLayout.sessionRhythm(count: days.count, available: upperHeight, rowHeight: pane.rowMinHeight)
        let lowerHeight = max(0, actionsTop - 12 - lowerTop)
        return ZStack(alignment: .topLeading) {
            ScrollView {
                header.frame(width: widthOne, alignment: .topLeading)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(width: widthOne, height: upperHeight, alignment: .topLeading)
            .padding(.leading, columns?.leading.lowerBound ?? pane.leftPage.lowerBound)
            .padding(.top, top)
            // The rhythm already ends the page on a whole session or on the
            // next one's name, so the window gives up nothing to rest (pitch 0).
            WholeRowWindow(height: upperHeight, fullHeight: upperHeight, sinkLimit: 0, rowPitch: 0,
                           fadesFoot: true, opensUnderTitle: false, scrolled: $sessionsScrolled) {
                sessionList(spacing: rhythm.spacing, rowHeight: rhythm.row, resting: true)
                    .padding(.bottom, Theme.Spacing.xl)
                    .frame(width: widthOne, alignment: .topLeading)
            }
            .frame(width: widthOne, height: upperHeight, alignment: .topLeading)
            .padding(.leading, columns?.trailing.lowerBound ?? pane.leftPage.lowerBound)
            .padding(.top, top)
            WholeRowWindow(height: lowerHeight, fullHeight: lowerHeight, sinkLimit: 0, rowPitch: pane.rowMinHeight,
                           fadesFoot: true, opensUnderTitle: false, scrolled: $exercisesScrolled) {
                VStack(alignment: .leading, spacing: 0) {
                    exerciseHead.reportsRestingBottom(true)
                    if let index = current {
                        PlanExerciseLines(exercises: days[index].exercises, columnWidth: widthOne)
                            .padding(.top, 16)
                    }
                }
                .padding(.bottom, Theme.Spacing.xl)
                .frame(width: pane.leftWidth, alignment: .topLeading)
            }
            // Another session starts from its first exercise.
            .id(current)
            .frame(width: pane.leftWidth, height: lowerHeight, alignment: .topLeading)
            .padding(.leading, pane.leftPage.lowerBound)
            .padding(.top, lowerTop)
            actions
                .frame(width: widthOne, alignment: .topLeading)
                .padding(.leading, columns?.trailing.lowerBound ?? pane.leftPage.lowerBound)
                .padding(.top, actionsTop)
        }
    }

    /// One column (folded, a phone, and every pose at accessibility text
    /// sizes): one scroll that uses the whole height. The week is one line a
    /// day, and the capsule follows the last day. Pinned, it held an empty
    /// band over the page's foot that cut the week off at Friday.
    private var document: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                sessionList(spacing: 0, rowHeight: pinsActions ? Self.documentRow : nil)
                    .padding(.top, Theme.Spacing.md)
                if pane.pose != .folded {
                    exerciseHead.padding(.top, Theme.Spacing.xl)
                    exerciseRows.padding(.top, Theme.Spacing.md)
                }
                actions.padding(.top, Theme.Spacing.xl)
            }
            .padding(.leading, pane.leftPage.lowerBound)
            .padding(.trailing, pane.size.width - pane.leftPage.upperBound)
            .padding(.top, pane.contentTop(drawsTitle: drawsPageTitle))
            .padding(.bottom, pane.scrollEndInset)
            .frame(width: pane.size.width, alignment: .topLeading)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    /// A day's row in one column: one line, so a week of seven fits a
    /// folded display with the plan's head above it.
    static let documentRow: CGFloat = 48

    // MARK: Pieces

    private var rationale: String? { plan.plan.why ?? plan.recoveryContext?.note ?? plan.description }

    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageTitleText(plan.title)
                .fixedSize(horizontal: false, vertical: true)
            Text(PlansPresentation.savedNote(plan))
                .typeRole(.date)
                .foregroundStyle(Theme.Palette.ink2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 1)
            if let rationale {
                PlanWhy(text: rationale)
                    .padding(.top, pane.pose == .landscape ? 24 : 16)
                    .accessibilityIdentifier("plan-why")
            }
        }
        .frame(maxWidth: pane.pose == .landscape ? 372 : .infinity, alignment: .leading)
    }

    /// The week, `spacing` apart: portrait spreads it over its upper page.
    /// `resting` marks each day's foot as a place a window may rest.
    private func sessionList(spacing: CGFloat, rowHeight: CGFloat? = nil, resting: Bool = false) -> some View {
        let margins = self.margins
        let column = PlanDayRow.marginColumn(margins.compactMap { $0 }, dynamicTypeSize)
        return VStack(alignment: .leading, spacing: spacing) {
            ForEach(Array(days.enumerated()), id: \.offset) { index, day in
                sessionRow(index, day, margin: margins[index], column: column, rowHeight: rowHeight)
                    .reportsRestingBottom(resting)
            }
        }
        .accessibilityIdentifier("plan-sessions")
    }

    @ViewBuilder
    private func sessionRow(_ index: Int, _ day: WorkoutPlan.Day, margin: String?, column: CGFloat?,
                            rowHeight: CGFloat?) -> some View {
        let opens = PlansPresentation.hasDetails(day)
        let row = PlanDayRow(day: day, margin: margin, marginColumn: column, isToday: index == today,
                             showsChevron: opens && pane.pose == .folded,
                             marked: opens && pane.pose != .folded && index == current,
                             minHeight: rowHeight ?? pane.rowMinHeight)
        if !interactive || !opens {
            row
        } else if pane.pose == .folded {
            NavigationLink {
                PlanSessionPage(plan: plan, index: index) { selected = index }
            } label: { row }
                .buttonStyle(MarginRowButtonStyle())
        } else {
            Button { selected = index } label: { row }
                .buttonStyle(MarginRowButtonStyle())
                .accessibilityAddTraits(index == current ? .isSelected : [])
                .accessibilityHint("Shows the exercises")
        }
    }

    /// The chosen day's name and what it is, as the head of the right page.
    @ViewBuilder
    private var exerciseHead: some View {
        if let index = current {
            PlanSessionHead(day: days[index])
        }
    }

    @ViewBuilder
    private var exerciseRows: some View {
        if let index = current {
            PlanExerciseRows(day: days[index])
        }
    }

    private var actions: some View {
        VStack(alignment: .leading, spacing: 14) {
            InkCapsule(title: "Adjust with Coach") {
                CoachCompose.request(PlansPresentation.adjustDraft(planTitle: plan.title))
            }
            .accessibilityHint("Opens Coach with a draft message. Nothing is sent until you send it.")
            .accessibilityIdentifier("plan-adjust")
            InkLink(title: "How Coach reads recovery", action: onOpenGuide)
        }
        .allowsHitTesting(interactive)
    }
}

/// Why the plan is what it is: one quiet paragraph under the title, in the
/// note's voice, so the week below is what the page leads with.
struct PlanWhy: View {
    let text: String

    var body: some View {
        Text(text)
            .typeRole(.rowNote)
            .foregroundStyle(Theme.Palette.ink2)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// One day of a plan's week, on one line: its weekday in a narrow margin
/// ("Tue", or "Today" on the plan being followed), its name, and its effort
/// as a quiet word at the end ("Hard") when the name doesn't already say it.
/// A rest day is regular `ink2`. No numbers: a day is found by its weekday.
struct PlanDayRow: View {
    let day: WorkoutPlan.Day
    /// "Tue", "Today", or nil for a day not named for a weekday.
    var margin: String?
    /// The week's margin width; nil when no day has a weekday, and the
    /// names start on the text edge.
    var marginColumn: CGFloat?
    var isToday = false
    var showsChevron = false
    /// The day whose exercises the other page shows: a dot in the page margin.
    var marked = false
    var minHeight: CGFloat = 48

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// Clear space after the widest weekday in the margin.
    static let marginGutter: CGFloat = 12

    /// The margin a week shares: as wide as its widest entry ("Today", "Wed")
    /// at the text size in use, or nil when no day has one.
    static func marginColumn(_ margins: [String], _ dynamicTypeSize: DynamicTypeSize) -> CGFloat? {
        guard !margins.isEmpty else { return nil }
        let font = UIFont.systemFont(ofSize: Theme.TypeRole.rowNote.scaledSize(dynamicTypeSize), weight: .semibold)
        let widest = margins.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        return ceil(widest) + marginGutter
    }

    private var rest: Bool { !PlansPresentation.isSession(day) }

    var body: some View {
        let stacked = dynamicTypeSize.isAccessibilitySize
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.Spacing.xxs))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 0))
        let effort = PlansPresentation.dayEffort(day)
        layout {
            if let marginColumn {
                Text(margin ?? " ")
                    .fontWeight(isToday ? .semibold : .medium)
                    .typeRole(.rowNote)
                    .foregroundStyle(isToday ? Theme.Palette.ink : Theme.Palette.ink2)
                    .lineLimit(1)
                    .frame(width: stacked ? nil : marginColumn, alignment: .leading)
                    .overlay(alignment: .leading) { dot }
            }
            HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.xs) {
                Text(PlansPresentation.dayLabel(day))
                    .fontWeight(rest ? .regular : .semibold)
                    .typeRole(.rowLabel)
                    .foregroundStyle(rest ? Theme.Palette.ink2 : Theme.Palette.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .overlay(alignment: .leading) { if marginColumn == nil { dot } }
                if let effort {
                    Text(effort)
                        .typeRole(.rowNote)
                        .foregroundStyle(Theme.Palette.ink2)
                        .lineLimit(1)
                        .fixedSize()
                }
                if showsChevron {
                    Image(systemName: "chevron.right")
                        .font(.system(size: MarginRow.scaled(13, dynamicTypeSize), weight: .semibold))
                        .foregroundStyle(Theme.Palette.ink3)
                        .accessibilityHidden(true)
                }
            }
        }
        .padding(.vertical, stacked ? Theme.Spacing.sm : 0)
        .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    /// The dot sits in the page margin, 18 pt before the text edge.
    @ViewBuilder private var dot: some View {
        if marked {
            Circle().fill(Theme.Palette.ink).frame(width: 8, height: 8)
                .offset(x: -18)
                .accessibilityHidden(true)
        }
    }

    /// "Today, Tuesday, Easy + Strength" or "Wednesday, Quality, hard".
    private var spoken: String {
        var parts: [String] = []
        if isToday { parts.append("Today") }
        if let weekday = PlansPresentation.dayTitle(day.name).weekday { parts.append(weekday) }
        parts.append(PlansPresentation.dayLabel(day))
        if let effort = PlansPresentation.dayEffort(day) { parts.append(effort.lowercased()) }
        return parts.joined(separator: ", ")
    }
}

/// A day's name, and what it is: "Quality" over "Wednesday, hard effort".
struct PlanSessionHead: View {
    let day: WorkoutPlan.Day
    var showsName = true

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if showsName {
                Text(PlansPresentation.dayLabel(day))
                    .typeRole(.heroCaption)
                    .fontWeight(.semibold)
                    .foregroundStyle(Theme.Palette.ink)
                    .accessibilityAddTraits(.isHeader)
            }
            if let subtitle = PlansPresentation.daySubtitle(day) {
                Text(subtitle)
                    .typeRole(showsName ? .rowNote : .date)
                    .foregroundStyle(Theme.Palette.ink2)
                    .padding(.vertical, showsName ? 1.5 : 0)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// One exercise, across the whole column: the name with its amount at the
/// end of the line ("Easy run … 3 mi"), or on a line of its own when it is
/// long, then what the name's colon held back and the note, quiet. No
/// margin figure, so the words keep the measure.
struct PlanExerciseItem: View {
    let exercise: WorkoutPlan.Exercise
    /// A rest day's optional work: the name in regular weight.
    var quiet = false

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let parts = PlansPresentation.exerciseParts(exercise)
        let trails = parts.amountTrails && !dynamicTypeSize.isAccessibilitySize
        VStack(alignment: .leading, spacing: 2) {
            if let amount = parts.amount, trails {
                HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.sm) {
                    label(parts.label).frame(maxWidth: .infinity, alignment: .leading)
                    amountText(amount, size: 17).fixedSize()
                }
            } else {
                label(parts.label)
                if let amount = parts.amount {
                    amountText(amount, size: 15).fixedSize(horizontal: false, vertical: true)
                }
            }
            if let detail = parts.detail { note(detail) }
            if let text = parts.note { note(text) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .fontWeight(quiet ? .regular : .semibold)
            .typeRole(.rowLabel)
            .foregroundStyle(Theme.Palette.ink)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func amountText(_ text: String, size: CGFloat) -> some View {
        Text(text)
            .font(.system(size: MarginRow.scaled(size, dynamicTypeSize), weight: .medium, design: .rounded)
                .monospacedDigit())
            .foregroundStyle(Theme.Palette.ink)
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .typeRole(.rowNote)
            .foregroundStyle(Theme.Palette.ink2)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// One day's exercises, 20 pt apart.
struct PlanExerciseRows: View {
    let day: WorkoutPlan.Day

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.lg) {
            ForEach(Array(day.exercises.enumerated()), id: \.offset) { _, exercise in
                PlanExerciseItem(exercise: exercise, quiet: !PlansPresentation.isSession(day))
            }
        }
        .accessibilityIdentifier("plan-exercises")
    }
}

/// One day's exercises two abreast, for the inner display held portrait:
/// in order across each line, then down (`PlansLayout.exerciseLines`). The
/// two of a line share its height, so a window rests under both at once.
struct PlanExerciseLines: View {
    let exercises: [WorkoutPlan.Exercise]
    let columnWidth: CGFloat
    var quiet = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.lg) {
            ForEach(Array(PlansLayout.exerciseLines(exercises).enumerated()), id: \.offset) { _, line in
                HStack(alignment: .top, spacing: PaneGeometry.columnGap) {
                    ForEach(Array(line.enumerated()), id: \.offset) { _, exercise in
                        PlanExerciseItem(exercise: exercise, quiet: quiet)
                            .frame(width: columnWidth, alignment: .topLeading)
                    }
                }
                .reportsRestingBottom(true)
            }
        }
        .accessibilityIdentifier("plan-exercises")
    }
}

/// The folded display's page for one day: its name once, as the title.
struct PlanSessionPage: View {
    let plan: WorkoutPlan
    let index: Int
    /// Called as the page hands its day back to the plan's page.
    var onUnfold: () -> Void = {}

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let day = plan.plan.days[index]
        PaneReader { pane in
            TitledPane(pane: pane) { pane in
                PlanSessionScreen(plan: plan, day: day, pane: pane)
            }
            // This page exists only for one column. Opened out, the plan's
            // page shows a day beside its week, so the day goes back
            // there, chosen, instead of standing in one column beside an
            // empty page.
            .onChange(of: pane.pose == .folded) { _, folded in
                guard !folded else { return }
                onUnfold()
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) { dismiss() }
            }
        }
        .background(Theme.Palette.canvas)
        .pageTitle(PlansPresentation.dayLabel(day))
    }
}

/// One day's exercises and then the capsule, in one scroll over the whole
/// height. The capsule follows the last exercise: pinned to the page's
/// foot, it left the middle of a two-exercise day empty.
struct PlanSessionScreen: View {
    let plan: WorkoutPlan
    let day: WorkoutPlan.Day
    let pane: PaneGeometry

    @Environment(\.drawsPageTitle) private var drawsPageTitle

    private var contentTop: CGFloat { pane.contentTop(drawsTitle: drawsPageTitle) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                PageTitleText(PlansPresentation.dayLabel(day))
                    .fixedSize(horizontal: false, vertical: true)
                PlanSessionHead(day: day, showsName: false)
                    .padding(.top, 1)
                PlanExerciseRows(day: day).padding(.top, Theme.Spacing.xl)
                capsule.padding(.top, Theme.Spacing.xxl)
            }
            // The column is the page's text width, then moved onto its edge.
            .frame(width: pane.leftWidth, alignment: .topLeading)
            .padding(.leading, pane.leftPage.lowerBound)
            .padding(.top, contentTop)
            .padding(.bottom, pane.scrollEndInset)
            .frame(width: pane.size.width, alignment: .topLeading)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var capsule: some View {
        InkCapsule(title: "Adjust with Coach") {
            CoachCompose.request(PlansPresentation.adjustDraft(planTitle: plan.title))
        }
        .accessibilityHint("Opens Coach with a draft message. Nothing is sent until you send it.")
    }
}
