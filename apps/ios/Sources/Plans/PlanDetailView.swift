import SwiftUI

/// A saved plan. Landscape: the sessions on the left page, 32 pt under the
/// plan's why, and the chosen session's exercises on the right, its head level
/// with "Why this plan" at y 116. Portrait: the sessions in the upper page, the
/// exercises in two columns in the lower. Folded: the sessions, each opening
/// its own page, and the capsule pinned to the bottom.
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
    /// The session shown on the right page at first; the first session by default.
    var initialSelection: Int?
    var onOpenGuide: () -> Void = {}

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.drawsPageTitle) private var drawsPageTitle
    @State private var selected: Int?
    /// How far the session window is scrolled.
    @State private var sessionsScrolled: CGFloat = 0
    /// How far portrait's exercise window is scrolled.
    @State private var exercisesScrolled: CGFloat = 0

    init(plan: WorkoutPlan, recovery: PlanRecovery? = nil, buildOn: PlanBuildContext? = nil, miles: Bool = true,
         pane: PaneGeometry, interactive: Bool = true, initialSelection: Int? = nil,
         onOpenGuide: @escaping () -> Void = {}) {
        self.plan = plan
        self.recovery = recovery
        self.buildOn = buildOn
        self.miles = miles
        self.pane = pane
        self.interactive = interactive
        self.initialSelection = initialSelection
        self.onOpenGuide = onOpenGuide
        _selected = State(initialValue: initialSelection)
    }

    private var days: [WorkoutPlan.Day] { plan.plan.days }
    private var numbers: [Int?] { PlansPresentation.sessionNumbers(days) }
    private var current: Int? {
        if let selected, days.indices.contains(selected) { return selected }
        return days.firstIndex(where: PlansPresentation.isSession) ?? days.firstIndex(where: PlansPresentation.hasDetails)
    }
    private var ramp: PlanRamp.Built? { PlanRamp.build(plan: plan, buildOn: buildOn, miles: miles) }
    private var effort: PlanEffort.Built? { PlanEffort.build(plan: plan) }

    /// At accessibility text sizes nothing is pinned: the page is one scroll.
    private var pinsActions: Bool { !dynamicTypeSize.isAccessibilitySize }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if pinsActions, pane.pose != .folded { landformLayer }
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

    /// One column, the capsule pinned 32 pt above the bottom in the same slot
    /// as every other pose; the page scrolls in a window above it that rests
    /// on a whole session (`WholeRowWindow`), so the top of the next
    /// session's number never shows as a smudge above the capsule.
    private var folded: some View {
        let window = max(0, pane.capsuleTop - 12)
        return ZStack(alignment: .topLeading) {
            WholeRowWindow(height: window, fullHeight: window, sinkLimit: 0, rowPitch: pane.rowMinHeight,
                           fadesFoot: true, scrolled: $sessionsScrolled) {
                VStack(alignment: .leading, spacing: 0) {
                    header.reportsRestingBottom(true)
                    sessionList(spacing: 0, resting: true).padding(.top, 20)
                }
                .padding(.leading, pane.leftPage.lowerBound)
                .padding(.trailing, pane.size.width - pane.leftPage.upperBound)
                .padding(.top, pane.foldedContentTop(drawsTitle: drawsPageTitle))
                .padding(.bottom, 24)
                .frame(width: pane.size.width, alignment: .topLeading)
            }
            .frame(width: pane.size.width, height: window, alignment: .topLeading)
            actions
                .frame(width: pane.leftWidth, height: PaneGeometry.actionsHeight, alignment: .topLeading)
                .padding(.leading, pane.leftPage.lowerBound)
                .padding(.top, pane.capsuleTop)
        }
    }

    /// The accessibility-size fallback: one scroll, in order.
    private var flowing: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                sessionRows.padding(.top, 24)
                if pane.pose != .folded {
                    exerciseHead.padding(.top, 24)
                    exerciseRows.padding(.top, 16)
                }
                actions.padding(.top, 24)
            }
            .padding(.leading, pane.leftPage.lowerBound)
            .padding(.trailing, pane.size.width - pane.leftPage.upperBound)
            .padding(.top, pane.contentTop(drawsTitle: drawsPageTitle))
            .padding(.bottom, pane.scrollEndInset)
            .frame(width: pane.size.width, alignment: .topLeading)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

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

    private func note(_ day: WorkoutPlan.Day) -> String? {
        var parts: [String] = []
        if PlansPresentation.hasDetails(day) { parts.append(day.intensity.label) }
        // "Moderate, aerobic base": one sentence-case line, not Title Case.
        if let focus = day.focus, !focus.isEmpty { parts.append(parts.isEmpty ? PlanScheme.sentenceStart(focus) : PlanScheme.midSentence(focus)) }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    private var sessionRows: some View { sessionList(spacing: 0) }

    /// The sessions, `spacing` apart: portrait spreads them over its upper page.
    /// `resting` marks each session's foot as a place a window may rest.
    private func sessionList(spacing: CGFloat, rowHeight: CGFloat? = nil, resting: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: spacing) {
            ForEach(Array(days.enumerated()), id: \.offset) { index, day in
                sessionRow(index, day, rowHeight: rowHeight).reportsRestingBottom(resting)
            }
        }
        .accessibilityIdentifier("plan-sessions")
    }

    @ViewBuilder
    private func sessionRow(_ index: Int, _ day: WorkoutPlan.Day, rowHeight: CGFloat? = nil) -> some View {
                let number = numbers[index]
                if !PlansPresentation.hasDetails(day) {
                    // A day with nothing to do: a quiet dash where a session's
                    // number goes, so it reads as a day of its own rather than
                    // one more line of the session above, and "Rest" regular in ink2.
                    MarginRow(figure: .value("—"), label: day.name.isEmpty ? "Rest" : day.name,
                              labelColor: Theme.Palette.ink2, minHeightOverride: rowHeight, labelWeight: .regular)
                } else {
                    let row = MarginRow(
                        figure: .value(number.map(String.init) ?? ""),
                        label: day.name, note: note(day),
                        showsChevron: pane.pose == .folded, minHeightOverride: rowHeight)
                    if !interactive {
                        row
                    } else if pane.pose == .folded {
                        NavigationLink {
                            PlanSessionPage(plan: plan, index: index, number: number) { selected = index }
                        } label: { row }
                            .buttonStyle(MarginRowButtonStyle())
                    } else {
                        Button { selected = index } label: { row.overlay(alignment: .topLeading) { here(index) } }
                            .buttonStyle(MarginRowButtonStyle())
                            .accessibilityAddTraits(index == current ? .isSelected : [])
                            .accessibilityHint("Shows the exercises")
                    }
                }
    }

    /// The dot in the margin beside the session on the right page.
    @ViewBuilder
    private func here(_ index: Int) -> some View {
        if index == current {
            Circle().fill(Theme.Palette.ink).frame(width: 8, height: 8)
                .offset(x: -18, y: 16)
                .accessibilityHidden(true)
        }
    }

    /// The chosen session's name and what it is, as the head of the right page.
    @ViewBuilder
    private var exerciseHead: some View {
        if let index = current {
            PlanSessionHead(day: days[index], number: numbers[index], sessions: PlansPresentation.sessionCount(plan))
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

/// "Why this plan." in semibold, then the reason, in the hero caption's voice.
struct PlanWhy: View {
    let text: String

    var body: some View {
        (Text("Why this plan. ").fontWeight(.semibold) + Text(text))
            .typeRole(.heroCaption)
            .foregroundStyle(Theme.Palette.ink)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A session's name, and what it is: "Session 2 of 4. Hard intensity."
struct PlanSessionHead: View {
    let day: WorkoutPlan.Day
    let number: Int?
    let sessions: Int
    var showsName = true

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if showsName {
                Text(day.name)
                    .typeRole(.heroCaption)
                    .fontWeight(.semibold)
                    .foregroundStyle(Theme.Palette.ink)
                    .accessibilityAddTraits(.isHeader)
            }
            Text(Self.summary(day: day, number: number, sessions: sessions))
                .typeRole(.rowNote)
                .foregroundStyle(Theme.Palette.ink2)
                .padding(.vertical, 1.5)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    /// "Session 2 of 4. Hard intensity." or, for a day that is not a session, "Reduced intensity."
    static func summary(day: WorkoutPlan.Day, number: Int?, sessions: Int) -> String {
        var sentences: [String] = []
        if let number { sentences.append("Session \(number) of \(sessions).") }
        sentences.append("\(day.intensity.label) intensity.")
        return sentences.joined(separator: " ")
    }
}

/// One session's exercises: sets and reps in the margin, the name beside it,
/// and what does not fit the margin as the note.
struct PlanExerciseRows: View {
    let exercises: [WorkoutPlan.Exercise]

    init(day: WorkoutPlan.Day) {
        self.exercises = day.exercises
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(exercises.enumerated()), id: \.offset) { _, exercise in
                let row = PlanScheme.row(exercise)
                MarginRow(figure: row.figure, label: row.label, note: row.note)
            }
        }
        // "3 × 40 s" is wider than the pane's column: the session's rows share one that holds it.
        .marginFigures(exercises.map { PlanScheme.row($0).figure })
        .accessibilityIdentifier("plan-exercises")
    }
}

/// One session's exercises two abreast, for the inner display held portrait:
/// in order across each line, then down (`PlansLayout.exerciseLines`). The
/// two of a line share its height, so a window rests under both at once.
struct PlanExerciseLines: View {
    let exercises: [WorkoutPlan.Exercise]
    let columnWidth: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(PlansLayout.exerciseLines(exercises).enumerated()), id: \.offset) { _, line in
                HStack(alignment: .top, spacing: PaneGeometry.columnGap) {
                    ForEach(Array(line.enumerated()), id: \.offset) { _, exercise in
                        let row = PlanScheme.row(exercise)
                        MarginRow(figure: row.figure, label: row.label, note: row.note)
                            .frame(width: columnWidth, alignment: .topLeading)
                    }
                }
                .reportsRestingBottom(true)
            }
        }
        // "3 × 40 s" is wider than the pane's column: the session's rows share one that holds it.
        .marginFigures(exercises.map { PlanScheme.row($0).figure })
        .accessibilityIdentifier("plan-exercises")
    }
}

/// The folded display's page for one session: its name once, as the title.
struct PlanSessionPage: View {
    let plan: WorkoutPlan
    let index: Int
    let number: Int?
    /// Called as the page hands its session back to the plan's page.
    var onUnfold: () -> Void = {}

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let day = plan.plan.days[index]
        PaneReader { pane in
            TitledPane(pane: pane) { pane in
                PlanSessionScreen(plan: plan, day: day, number: number, pane: pane)
            }
            // This page exists only for one column. Opened out, the plan's
            // page shows a session beside its rows, so the session goes back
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
        .pageTitle(day.name)
    }
}

/// One session's exercises in a window above the capsule, which is pinned in
/// the same slot as every other page's (clear of an iPhone's tab bar) instead
/// of floating after the last row.
struct PlanSessionScreen: View {
    let plan: WorkoutPlan
    let day: WorkoutPlan.Day
    let number: Int?
    let pane: PaneGeometry

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.drawsPageTitle) private var drawsPageTitle

    private var contentTop: CGFloat { pane.contentTop(drawsTitle: drawsPageTitle) }

    var body: some View {
        // At accessibility text sizes nothing is pinned: the capsule follows the last row.
        let pins = !dynamicTypeSize.isAccessibilitySize
        ZStack(alignment: .topLeading) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    PageTitleText(day.name)
                        .fixedSize(horizontal: false, vertical: true)
                    PlanSessionHead(day: day, number: number, sessions: PlansPresentation.sessionCount(plan),
                                    showsName: false)
                        .padding(.top, 1)
                    PlanExerciseRows(day: day).padding(.top, 20)
                    if !pins { capsule.padding(.top, Theme.Spacing.xl) }
                }
                // The column is the page's text width, then moved onto its edge.
                .frame(width: pane.leftWidth, alignment: .topLeading)
                .padding(.leading, pane.leftPage.lowerBound)
                .padding(.top, contentTop)
                .padding(.bottom, pins ? Theme.Spacing.md : pane.scrollEndInset)
                .frame(width: pane.size.width, alignment: .topLeading)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(width: pane.size.width, height: pins ? pane.capsuleTop - 12 : pane.size.height, alignment: .topLeading)
            if pins {
                capsule
                    .frame(width: pane.leftWidth, alignment: .topLeading)
                    .padding(.leading, pane.leftPage.lowerBound)
                    .padding(.top, pane.capsuleTop)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var capsule: some View {
        InkCapsule(title: "Adjust with Coach") {
            CoachCompose.request(PlansPresentation.adjustDraft(planTitle: plan.title))
        }
        .accessibilityHint("Opens Coach with a draft message. Nothing is sent until you send it.")
    }
}
