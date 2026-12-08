import SwiftUI

/// A saved plan. Landscape: the sessions on the left page and the chosen
/// session's exercises on the right, both lists from y 232, the right head at
/// y 162. Portrait: the sessions in the upper page, the exercises in the lower.
/// Folded: the sessions, each opening its own page.
struct PlanDetailView: View {
    let plan: WorkoutPlan
    /// Today's recovery, for the sentence under the title. Optional: the
    /// detail view also opens from places that only have the plan.
    var recovery: PlanRecovery? = nil
    /// The running log, for the ramp a running plan stands on.
    var buildOn: PlanBuildContext? = nil
    var miles = true

    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var showsGuide = false

    var body: some View {
        GeometryReader { viewport in
            let fold = FoldGeometry.measure(viewport)
            let pane = PaneGeometry.resolve(fold: fold, isRegular: sizeClass == .regular)
            PlanDetailScreen(plan: plan, recovery: recovery, buildOn: buildOn, miles: miles, pane: pane,
                             onOpenGuide: { showsGuide = true })
                .environment(\.foldGeometry, fold)
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .background(Theme.Palette.canvas)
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
        let labels = values.map { copy.number($0, fractionDigits: 0...1) }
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
    @State private var selected: Int?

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

    /// A running plan stands on its weekly miles, in running's blue, along the
    /// bottom of the left page (the whole width in portrait). Other plans have
    /// no series to stand on and stand on the canvas.
    @ViewBuilder
    private func landform(size: CGSize) -> some View {
        if let ramp {
            let frame = CGSize(width: pane.pose == .landscape ? pane.bleedTrailing : size.width, height: size.height)
            let layout = PlansScreen.groundLayout(pane: pane, frame: frame, band: 112, floor: 47)
            let samples = ramp.values.enumerated().map { LandformShape.Sample(day: $0.offset, value: $0.element) }
            let shape = LandformShape.make(samples: samples, days: ramp.values.count, average: nil, layout: layout,
                                           sigma: LandformShape.Sigma.exact)
            let fill = Landform.Fill.run
            // The caption sits 32 pt above the ridge under it, on the text edge.
            let width = ceil((ramp.caption as NSString).size(withAttributes: [
                .font: UIFont.systemFont(ofSize: 13, weight: .medium)]).width)
            let ridge = stride(from: pane.leftPage.lowerBound, through: pane.leftPage.lowerBound + width, by: 6)
                .map { shape?.ridgeY(at: $0) ?? frame.height }.min() ?? frame.height
            ZStack(alignment: .topLeading) {
                Landform(shape: shape, fill: fill, averageLabel: nil, startLabel: nil, endLabel: nil,
                         leadingEdge: pane.leftPage.lowerBound, trailingEdge: pane.leftPage.upperBound)
                LandformPointLabels(labels: ramp.labels, layout: layout, color: fill.labelColor, centerFromBottom: 19.5)
                Text(ramp.caption)
                    .typeRole(.chartLabel)
                    .foregroundStyle(Theme.Palette.ink2)
                    .lineLimit(1)
                    .fixedSize()
                    .offset(x: pane.leftPage.lowerBound, y: ridge - 41)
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

    /// Left page: the title, the note and why, and the sessions from y 232.
    /// Right page: the chosen session's head at y 162 and its exercises from
    /// y 232, with the capsule pinned in Today's slot.
    private var landscape: some View {
        let right = pane.rightPage ?? pane.leftPage
        let pageWidth = pane.leftPage.upperBound + PaneGeometry.pageGap
        return ZStack(alignment: .topLeading) {
            ScrollView {
                ZStack(alignment: .topLeading) {
                    header.padding(.top, pane.titleTop)
                    sessionRows.padding(.top, PaneGeometry.landscapeBodyTop)
                }
                .padding(.bottom, 24)
                .frame(width: pane.leftWidth, alignment: .topLeading)
                .padding(.leading, pane.leftPage.lowerBound)
                .frame(width: pageWidth, alignment: .topLeading)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(width: pageWidth, height: pane.size.height, alignment: .topLeading)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    exerciseHead
                    exerciseRows.padding(.top, 24)
                }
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

    /// Upper page: the title, note and why on the left, the sessions on the
    /// right, all above the fold band. Lower page: the chosen session in the
    /// left column and the capsule in the right.
    private var portrait: some View {
        let columns = pane.columns
        let widthOne = columns.map { $0.leading.upperBound - $0.leading.lowerBound } ?? pane.leftWidth / 2
        let lowerTop = pane.lowerPageTop ?? 507
        let upperHeight = max(0, (pane.upperPageBottom ?? 451) - 12 - pane.titleTop)
        let groundTop = pane.size.height - LandformShape.Layout.pane(pane, frame: pane.size).band
        let bottom = ramp == nil ? pane.size.height - 24 : groundTop - 12
        return ZStack(alignment: .topLeading) {
            ScrollView {
                header.frame(width: widthOne, alignment: .topLeading)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(width: widthOne, height: upperHeight, alignment: .topLeading)
            .padding(.leading, columns?.leading.lowerBound ?? pane.leftPage.lowerBound)
            .padding(.top, pane.titleTop)
            ScrollView {
                sessionRows.frame(width: widthOne, alignment: .topLeading)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(width: widthOne, height: upperHeight, alignment: .topLeading)
            .padding(.leading, columns?.trailing.lowerBound ?? pane.leftPage.lowerBound)
            .padding(.top, pane.titleTop)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    exerciseHead
                    exerciseRows.padding(.top, 16)
                }
                .padding(.bottom, 24)
                .frame(width: widthOne, alignment: .topLeading)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(width: widthOne, height: max(0, bottom - lowerTop), alignment: .topLeading)
            .padding(.leading, columns?.leading.lowerBound ?? pane.leftPage.lowerBound)
            .padding(.top, lowerTop)
            actions
                .frame(width: widthOne, alignment: .topLeading)
                .padding(.leading, columns?.trailing.lowerBound ?? pane.leftPage.lowerBound)
                .padding(.top, lowerTop)
        }
    }

    private var folded: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                sessionRows.padding(.top, 20)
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
            .padding(.top, pane.titleTop)
            .padding(.bottom, PaneGeometry.capsuleBottomInset)
            .frame(width: pane.size.width, alignment: .topLeading)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    // MARK: Pieces

    private var rationale: String? { plan.plan.why ?? plan.recoveryContext?.note ?? plan.description }

    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(plan.title)
                .typeRole(.pageTitle)
                .foregroundStyle(Theme.Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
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
        if let focus = day.focus, !focus.isEmpty { parts.append(focus.capitalized) }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    private var sessionRows: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(days.enumerated()), id: \.offset) { index, day in
                let number = numbers[index]
                if !PlansPresentation.hasDetails(day) {
                    // A day with nothing to do: no figure, "Rest" regular in ink2.
                    MarginRow(figure: .value(""), label: day.name.isEmpty ? "Rest" : day.name,
                              labelColor: Theme.Palette.ink2, labelWeight: .regular)
                } else {
                    let row = MarginRow(
                        figure: .value(number.map(String.init) ?? ""),
                        label: day.name, note: note(day),
                        showsChevron: pane.pose == .folded)
                    if !interactive {
                        row
                    } else if pane.pose == .folded {
                        NavigationLink {
                            PlanSessionPage(plan: plan, index: index, number: number)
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
        }
        .accessibilityIdentifier("plan-sessions")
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
    let day: WorkoutPlan.Day

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(day.exercises.enumerated()), id: \.offset) { _, exercise in
                let row = PlanScheme.row(exercise)
                MarginRow(figure: row.figure, label: row.label, note: row.note)
            }
        }
        .accessibilityIdentifier("plan-exercises")
    }
}

/// The folded display's page for one session: its name once, as the title.
struct PlanSessionPage: View {
    let plan: WorkoutPlan
    let index: Int
    let number: Int?

    @Environment(\.paneGeometry) private var pane

    var body: some View {
        let day = plan.plan.days[index]
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(day.name)
                    .typeRole(.pageTitle)
                    .foregroundStyle(Theme.Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                PlanSessionHead(day: day, number: number, sessions: PlansPresentation.sessionCount(plan),
                                showsName: false)
                    .padding(.top, 1)
                PlanExerciseRows(day: day).padding(.top, 20)
                InkCapsule(title: "Adjust with Coach") {
                    CoachCompose.request(PlansPresentation.adjustDraft(planTitle: plan.title))
                }
                .padding(.top, 24)
            }
            .padding(.horizontal, pane?.leftPage.lowerBound ?? PaneGeometry.foldedInset)
            .padding(.top, 22)
            .padding(.bottom, PaneGeometry.capsuleBottomInset)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .background(Theme.Palette.canvas)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
    }
}
