import Foundation
import SwiftUI

/// What Coach read, as one `ink2` sentence that opens to one line per tool
/// call: what it looked at and what it found ("13 days  Strain  Nov 26 to
/// Dec 10. Averaged 10.3."), then the turn's time once. A call with a series
/// opens it. Nothing about it is boxed or ruled.
struct CoachWorkLogView: View {
    let workLog: CoachWorkLog?
    /// The message itself is stored as stopped (`status: aborted`). A turn
    /// stopped mid-answer is stored with no work log, so the label cannot
    /// come from the work log alone.
    var stopped = false

    @State private var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var calls: [CoachReadSummary.Call] { (workLog?.tools ?? []).map(CoachReadSummary.Call.init) }

    private var sentence: String? { Self.sentence(for: workLog, stopped: stopped) }

    /// Something to open: tool lines, notes or errors.
    private var hasDetail: Bool {
        guard let workLog else { return false }
        return !workLog.tools.isEmpty || !workLog.notes.isEmpty
    }

    /// What the sentence says, or nil when the turn read nothing and stopped normally.
    static func sentence(for workLog: CoachWorkLog?, stopped: Bool = false) -> String? {
        var text = workLog.flatMap { CoachReadSummary.sentence($0.tools.map(CoachReadSummary.Call.init)) }
        let endedEarly = stopped || workLog?.status == .error || workLog?.status == .aborted
        if endedEarly { text = [text, "Stopped early."].compactMap { $0 }.joined(separator: " ") }
        return text
    }

    var body: some View {
        if let sentence, !hasDetail {
            Text(sentence)
                .typeRole(.rowNote)
                .foregroundStyle(Theme.Palette.ink2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("coach-read-sentence")
        } else if let sentence, let workLog {
            VStack(alignment: .leading, spacing: 0) {
                Button {
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { expanded.toggle() }
                } label: {
                    (Text(sentence) + Text("\u{00A0}") + Text(Image(systemName: expanded ? "chevron.down" : "chevron.right")).font(.system(size: 12, weight: .semibold)))
                        .typeRole(.rowNote)
                        .foregroundStyle(Theme.Palette.ink2)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .sensoryFeedback(.selection, trigger: expanded)
                .accessibilityLabel(sentence)
                .accessibilityValue(expanded ? "Expanded" : "Collapsed")
                .accessibilityHint("Shows each lookup Coach made")
                .accessibilityIdentifier("coach-read-sentence")

                if expanded {
                    CoachReadLines(calls: calls, notes: workLog.notes, errors: workLog.tools.compactMap { tool in
                        guard let error = tool.error, !error.isEmpty else { return nil }
                        return error
                    }, workedFor: CoachReadSummary.workedFor(workLog.durationMs))
                    .padding(.top, 10)
                    .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    static func duration(_ milliseconds: Int?) -> String {
        guard let milliseconds else { return "0s" }
        return CoachReadSummary.duration(milliseconds)
    }
}

/// The opened sentence: one line per tool call with what it looked at and
/// found, capped with "and N more", then what Coach said while it worked, one
/// paragraph per sentence group, then the turn's time.
///
/// Each line is a `MarginRow`: the count and its unit in the margin ("13
/// days"), the lookup beside it ("Strain") and under it the days it covered
/// and the digest's sentence. A call without a count leads with its label,
/// never a dash. A call with a series is a button that opens its data; the
/// others show no chevron. At accessibility sizes the row stacks, so no
/// piece ever runs into the next.
struct CoachReadLines: View {
    let calls: [CoachReadSummary.Call]
    var notes: [String] = []
    var errors: [String] = []
    /// The step still running ("Reading strain, Nov 26 to Dec 10…"), live only.
    var running: String?
    /// "Worked for 14s", the turn's total, once and last.
    var workedFor: String?

    @State private var shown: CoachReadSummary.Detail?
    @State private var width: CGFloat = 0
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.paneGeometry) private var pane

    var body: some View {
        let built = CoachReadSummary.lines(calls)
        // One figure column for every line, as wide as the widest figure and
        // its unit ("124 daily snapshots") need. When even the widest column
        // a row allows can't hold it, every line stacks its figure over its
        // words instead, so a long unit never runs into the label.
        let figures = built.lines.filter { !$0.figure.isEmpty }.map { MarginRow.Figure.value($0.figure, unit: $0.unit) }
        let widest = figures.map { MarginRow.figureWidth($0, dynamicTypeSize) }.max() ?? 0
        let column = MarginRow.figureColumn(for: figures, base: pane?.figureColumn ?? 96,
                                            rowWidth: width > 0 ? width : 320, dynamicTypeSize: dynamicTypeSize)
        let stacks = dynamicTypeSize.isAccessibilitySize || widest > column
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(built.lines.enumerated()), id: \.offset) { index, line in
                lineView(line, column: column, stacks: stacks)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("coach-read-line-\(index)")
            }
            if built.more > 0 {
                Text("and \(built.more) more")
                    .typeRole(.rowNote)
                    .foregroundStyle(Theme.Palette.ink2)
            }
            if let running {
                Text(running).typeRole(.rowNote).foregroundStyle(Theme.Palette.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("coach-read-running")
            }
            ForEach(Array(CoachNarration.paragraphs(notes).enumerated()), id: \.offset) { _, note in
                Text(note).typeRole(.rowNote).foregroundStyle(Theme.Palette.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(Array(errors.enumerated()), id: \.offset) { _, error in
                Text(error).typeRole(.rowNote).foregroundStyle(Theme.Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let workedFor {
                Text(workedFor).typeRole(.rowNote).foregroundStyle(Theme.Palette.ink2)
                    .accessibilityIdentifier("coach-worked-for")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .sheet(item: $shown) { CoachReadDataSheet(detail: $0) }
    }

    @ViewBuilder
    private func lineView(_ line: CoachReadSummary.Line, column: CGFloat, stacks: Bool) -> some View {
        if let detail = line.detail {
            Button { shown = detail } label: { row(line, column: column, stacks: stacks) }
                .buttonStyle(MarginRowButtonStyle())
                .accessibilityHint("Shows the data Coach read")
        } else {
            row(line, column: column, stacks: stacks)
        }
    }

    @ViewBuilder
    private func row(_ line: CoachReadSummary.Line, column: CGFloat, stacks: Bool) -> some View {
        let notes = line.noteLines
        Group {
            if line.figure.isEmpty {
                leadingLabel(line, notes: notes)
            } else if stacks {
                stacked(line, notes: notes)
            } else {
                // A unit that already names the lookup ("35 workouts") leaves
                // no label; the first line of the note takes its place.
                let label = line.label ?? notes.first ?? ""
                let rest = line.label == nil ? Array(notes.dropFirst()) : notes
                MarginRow(figure: .value(line.figure, unit: line.unit), label: label,
                          note: rest.isEmpty ? nil : rest.joined(separator: "\n"),
                          showsChevron: line.detail != nil, figureColumn: column, minHeightOverride: 0)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(line.spoken)
    }

    /// At accessibility sizes, or when a figure and its unit are too wide for
    /// the margin, the figure sits over its words, and every piece
    /// may wrap, so nothing is wider than the column at any size.
    private func stacked(_ line: CoachReadSummary.Line, notes: [String]) -> some View {
        let label = line.label ?? notes.first ?? ""
        let rest = line.label == nil ? Array(notes.dropFirst()) : notes
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(line.figure).typeRole(.rowFigure).foregroundStyle(Theme.Palette.ink).fixedSize()
                    if let unit = line.unit {
                        Text(unit).typeRole(.rowUnit).foregroundStyle(Theme.Palette.ink2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if !label.isEmpty {
                    Text(label).typeRole(.rowLabel).foregroundStyle(Theme.Palette.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !rest.isEmpty {
                    Text(rest.joined(separator: "\n")).typeRole(.rowNote).foregroundStyle(Theme.Palette.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if line.detail != nil {
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.Palette.ink3)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
    }

    /// A call with no count: the label leads, its note under it.
    private func leadingLabel(_ line: CoachReadSummary.Line, notes: [String]) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                if let label = line.label {
                    Text(label).typeRole(.rowLabel).foregroundStyle(Theme.Palette.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !notes.isEmpty {
                    Text(notes.joined(separator: "\n")).typeRole(.rowNote).foregroundStyle(Theme.Palette.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if line.detail != nil {
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.Palette.ink3)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
    }
}

/// While a reply runs. Until the answer starts: the pixel wave and one line
/// saying what Coach is doing, each new status replacing the last. Once the
/// answer's words arrive: the "Read …" sentence for what was read, which opens
/// to one line per call. The status line is set apart from the answer (13 pt,
/// `ink2`, beside the indicator) so it never reads as the answer's start.
///
/// The pixel wave and its line are a button: it opens, right under itself,
/// the steps so far (each finished call with what it found, the one running,
/// and what Coach said). If the answer starts while it is open, the "Read …"
/// sentence takes over and stays open.
struct LiveCoachWorkView: View {
    let tools: [LiveToolActivity]
    /// What Coach said before its tools ran, folded out of the answer.
    var notes: [String] = []
    /// The status line the server is holding back from the answer, if any.
    var status: String?
    /// The answer has started streaming.
    var answering = false

    @State private var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var finished: [CoachReadSummary.Call] {
        tools.filter(\.isComplete).map(CoachReadSummary.Call.init)
    }

    private var running: LiveToolActivity? { tools.last { !$0.isComplete } }

    private var sentence: String? { CoachReadSummary.sentence(finished) }

    private func toggle() {
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { expanded.toggle() }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if answering {
                if let sentence { readSentence(sentence) }
            } else {
                CoachWorkingLine(text: Self.line(status: status, notes: notes, tools: tools, range: running?.range),
                                 segment: segment, expanded: expanded, onToggle: toggle)
                    .accessibilityIdentifier("coach-working")
                if expanded {
                    steps.padding(.top, 10).transition(.opacity)
                }
            }
            ForEach(tools.filter { $0.hasFailed }) { tool in
                if let message = tool.error ?? tool.message, !message.isEmpty {
                    Text(message).typeRole(.rowNote).foregroundStyle(Theme.Palette.ink2)
                        .padding(.top, 6)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(reduceMotion ? nil : .snappy, value: answering)
        .sensoryFeedback(.selection, trigger: expanded)
    }

    /// The steps so far, in the opened sentence's own lines: what finished
    /// with what it found, the step running, and what Coach said.
    @ViewBuilder
    private var steps: some View {
        if finished.isEmpty && running == nil && notes.isEmpty {
            Text("Coach hasn’t read anything yet.")
                .typeRole(.rowNote).foregroundStyle(Theme.Palette.ink2)
                .accessibilityIdentifier("coach-working-steps")
        } else {
            CoachReadLines(calls: finished, notes: notes,
                           running: running.map { CoachReadSummary.runningText($0.name, range: $0.range) })
                .accessibilityIdentifier("coach-working-steps")
        }
    }

    /// Which status the line is showing: a new one comes in as the last
    /// leaves, while one being written grows in place.
    private var segment: String {
        if status != nil { return "status-\(notes.count)" }
        if let running { return "tool-\(running.id)" }
        return "idle-\(tools.count)"
    }

    /// The one line beside the indicator: what Coach is saying it does, else
    /// the last thing it said while a tool runs, else the step itself.
    static func line(status: String?, notes: [String], tools: [LiveToolActivity], range: CoachDigestRange? = nil) -> String {
        if let status, !status.isEmpty { return status }
        if let running = tools.last(where: { !$0.isComplete }) {
            return notes.last ?? CoachReadSummary.runningText(running.name, range: range ?? running.range)
        }
        return tools.isEmpty ? "Thinking…" : "Writing the answer…"
    }

    private func readSentence(_ sentence: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: toggle) {
                (Text(sentence) + Text("\u{00A0}") + Text(Image(systemName: expanded ? "chevron.down" : "chevron.right")).font(.system(size: 12, weight: .semibold)))
                    .typeRole(.rowNote)
                    .foregroundStyle(Theme.Palette.ink2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(sentence)
            .accessibilityValue(expanded ? "Expanded" : "Collapsed")
            .accessibilityHint("Shows each lookup Coach made")
            .accessibilityIdentifier("coach-read-sentence")
            if expanded {
                CoachReadLines(calls: finished, notes: notes,
                               running: running.map { CoachReadSummary.runningText($0.name, range: $0.range) })
                    .padding(.top, 10).padding(.bottom, 8)
                    .transition(.opacity)
            }
        }
        .transition(.opacity)
    }
}

/// The pixel wave and one status line beside it, 13 pt in `ink2`. A new
/// status (a new `segment`) rises in as the last one leaves; with Reduce
/// Motion it cross-fades. Given `onToggle`, the whole line is a button that
/// opens what Coach is doing, with a chevron at its end like the finished
/// sentence's.
struct CoachWorkingLine: View {
    let text: String
    var segment: String = ""
    var expanded = false
    var onToggle: (() -> Void)?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// Half the cap height of the 13 pt line, so the glyph sits on its middle.
    @ScaledMetric(relativeTo: .footnote) private var capMiddle: CGFloat = 4.6

    var body: some View {
        if let onToggle {
            Button(action: onToggle) { line.contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .accessibilityLabel(text)
                .accessibilityValue(expanded ? "Expanded" : "Collapsed")
                .accessibilityHint("Shows what Coach is doing")
                .accessibilityAddTraits(.updatesFrequently)
        } else {
            line
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(text)
                .accessibilityAddTraits(.updatesFrequently)
        }
    }

    private var line: some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            CoachPixelWave()
                .alignmentGuide(.firstTextBaseline) { $0.height / 2 + capMiddle }
            ZStack(alignment: .leading) {
                Text(text)
                    .typeRole(.statusLine)
                    .foregroundStyle(Theme.Palette.ink2)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .id(segment)
                    .transition(reduceMotion ? .opacity : .asymmetric(
                        insertion: .opacity.combined(with: .offset(y: 8)),
                        removal: .opacity.combined(with: .offset(y: -8))))
            }
            .clipped()
            .animation(reduceMotion ? .easeInOut(duration: 0.2) : .easeOut(duration: 0.3), value: segment)
            if onToggle != nil {
                Image(systemName: expanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.Palette.ink2)
                    .accessibilityHidden(true)
            }
        }
    }
}

/// Coach's working indicator, ported from the web Coach's `CoachActivityMark`
/// (0ba43c2d): 3 × 3 squares of 4 pt with a 1.5 pt gap, in ink. A wave runs
/// from the middle-left square to the right corners every 650 ms, each square
/// delayed (column + |row − 1|) × 90 ms, easing between 16% at 88% size and
/// 92% at full size (`coach-pixel-wave`). It is on screen only while Coach
/// works, so it loops only then. With Reduce Motion it is a still glyph: the
/// wave held at one moment.
struct CoachPixelWave: View {
    static let square: CGFloat = 4
    static let gap: CGFloat = 1.5
    static let period: Double = 0.65
    static let step: Double = 0.09
    /// The moment Reduce Motion holds: the crest on the middle column.
    static let stillMoment: Double = period / 2 + step

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start = Date()

    static var side: CGFloat { 3 * square + 2 * gap }

    static func delay(_ index: Int) -> Double {
        let row = index / 3, column = index % 3
        return Double(column + abs(row - 1)) * step
    }

    /// One square's opacity and scale `elapsed` seconds after the wave began.
    /// Before its delay a square shows the resting 22% at full size, as the
    /// CSS did before its animation started.
    static func frame(_ index: Int, at elapsed: Double) -> (opacity: Double, scale: Double) {
        let t = elapsed - delay(index)
        guard t >= 0 else { return (0.22, 1) }
        let progress = t.truncatingRemainder(dividingBy: period) / period
        let low = (opacity: 0.16, scale: 0.88), high = (opacity: 0.92, scale: 1.0)
        let (from, to, local) = progress < 0.5 ? (low, high, progress / 0.5) : (high, low, (progress - 0.5) / 0.5)
        let eased = easeInOut(local)
        return (from.opacity + (to.opacity - from.opacity) * eased, from.scale + (to.scale - from.scale) * eased)
    }

    /// CSS `ease-in-out`, cubic-bezier(0.42, 0, 0.58, 1), applied per keyframe.
    static func easeInOut(_ x: Double) -> Double {
        let p1 = 0.42, p2 = 0.58
        func bezier(_ t: Double, _ a: Double, _ b: Double) -> Double {
            3 * (1 - t) * (1 - t) * t * a + 3 * (1 - t) * t * t * b + t * t * t
        }
        var lo = 0.0, hi = 1.0, t = x
        for _ in 0..<24 {
            t = (lo + hi) / 2
            if bezier(t, p1, p2) < x { lo = t } else { hi = t }
        }
        return bezier(t, 0, 1)
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: nil, paused: reduceMotion)) { context in
            let elapsed = reduceMotion ? Self.stillMoment : context.date.timeIntervalSince(start)
            VStack(spacing: Self.gap) {
                ForEach(0..<3, id: \.self) { row in
                    HStack(spacing: Self.gap) {
                        ForEach(0..<3, id: \.self) { column in
                            let frame = Self.frame(row * 3 + column, at: elapsed)
                            RoundedRectangle(cornerRadius: 1, style: .continuous)
                                .fill(Theme.Palette.ink)
                                .frame(width: Self.square, height: Self.square)
                                .scaleEffect(frame.scale)
                                .opacity(frame.opacity)
                        }
                    }
                }
            }
        }
        .frame(width: Self.side, height: Self.side)
        .accessibilityHidden(true)
    }
}

#Preview("Work log states") {
    VStack(alignment: .leading, spacing: 24) {
        LiveCoachWorkView(tools: [])
        LiveCoachWorkView(tools: [
            LiveToolActivity(name: "query_sleep", stage: nil),
            LiveToolActivity(name: "query_recovery", stage: "reading 30 days")
        ], status: "Pulling this week’s recovery, sleep and strain first.")
        LiveCoachWorkView(tools: {
            var sleep = LiveToolActivity(name: "query_sleep", stage: nil)
            sleep.isComplete = true
            sleep.rows = 7
            return [sleep]
        }(), answering: true)
    }
    .padding()
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .background(Theme.Palette.canvas)
}
