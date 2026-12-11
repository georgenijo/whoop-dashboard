import Foundation
import SwiftUI

/// What Coach did, as the agent transcripts set it: one quiet `ink2` line,
/// "Worked for 14s ›", that opens to the work in the order it happened. What
/// Coach said while it worked is a plain paragraph; each tool call is one
/// line, and a line with something under it ends in a chevron that opens its
/// finding. Nothing is boxed or ruled, and there is no figure column: a
/// column wide enough for "23 daily snapshots" would take the line's width.
struct CoachWorkLogView: View {
    let workLog: CoachWorkLog?
    /// The message itself is stored as stopped (`status: aborted`). A turn
    /// stopped mid-answer is stored with no work log, so the label cannot
    /// come from the work log alone.
    var stopped = false

    @State private var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var steps: [CoachReadSummary.Step] {
        guard let workLog else { return [] }
        return CoachReadSummary.steps(calls: workLog.tools.map(CoachReadSummary.Call.init), notes: workLog.notes)
    }

    /// Something to open: tool lines or notes.
    private var hasDetail: Bool { !steps.isEmpty }

    private static func endedEarly(_ workLog: CoachWorkLog?, stopped: Bool) -> Bool {
        stopped || workLog?.status == .error || workLog?.status == .aborted
    }

    /// The "Read …" sentence, or nil when the turn read nothing and stopped normally.
    static func sentence(for workLog: CoachWorkLog?, stopped: Bool = false) -> String? {
        var text = workLog.flatMap { CoachReadSummary.sentence($0.tools.map(CoachReadSummary.Call.init)) }
        if endedEarly(workLog, stopped: stopped) { text = [text, "Stopped early."].compactMap { $0 }.joined(separator: " ") }
        return text
    }

    /// What the collapsed line says: "Worked for 14s", "Stopped after 4s",
    /// or the "Read …" sentence for a log with no time.
    static func header(for workLog: CoachWorkLog?, stopped: Bool = false) -> String? {
        guard let sentence = sentence(for: workLog, stopped: stopped) else { return nil }
        return CoachReadSummary.header(durationMs: workLog?.durationMs,
                                       endedEarly: endedEarly(workLog, stopped: stopped), sentence: sentence)
    }

    var body: some View {
        if let header = Self.header(for: workLog, stopped: stopped) {
            if hasDetail {
                VStack(alignment: .leading, spacing: 0) {
                    CoachWorkHeader(text: header, expanded: expanded) {
                        withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { expanded.toggle() }
                    }
                    .sensoryFeedback(.selection, trigger: expanded)
                    if expanded {
                        CoachWorkSteps(steps: steps)
                            .padding(.top, 10)
                            .transition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text(header)
                    .typeRole(.rowNote)
                    .foregroundStyle(Theme.Palette.ink2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("coach-read-sentence")
            }
        }
    }

    static func duration(_ milliseconds: Int?) -> String {
        guard let milliseconds else { return "0s" }
        return CoachReadSummary.duration(milliseconds)
    }
}

/// The collapsed line: "Worked for 14s" and a chevron that turns down when open.
struct CoachWorkHeader: View {
    let text: String
    let expanded: Bool
    let onToggle: () -> Void

    var body: some View {
        Button(action: onToggle) {
            (Text(text) + Text("\u{00A0}") + Text(Image(systemName: expanded ? "chevron.down" : "chevron.right")).font(.system(size: 12, weight: .semibold)))
                .typeRole(.rowNote)
                .foregroundStyle(Theme.Palette.ink2)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(text)
        .accessibilityValue(expanded ? "Expanded" : "Collapsed")
        .accessibilityHint("Shows what Coach did")
        .accessibilityIdentifier("coach-read-sentence")
    }
}

/// The opened work, one column in the order it happened: what Coach said as
/// a plain `ink2` paragraph, each tool call as one `ink` sentence that wraps
/// when it must. A call with a finding ends in a chevron; opened, the finding
/// sits under it as an indented continuation, with "Show the data" when it
/// has a series, or the error when it failed.
struct CoachWorkSteps: View {
    let steps: [CoachReadSummary.Step]

    @State private var opened: Set<Int> = []
    @State private var shown: CoachReadSummary.Detail?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                switch step {
                case .note(let text):
                    Text(text).typeRole(.rowNote).foregroundStyle(Theme.Palette.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("coach-step-\(index)")
                case .tool(let tool):
                    toolLine(tool, index: index)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("coach-step-\(index)")
                case .more(let count):
                    Text("and \(count) more").typeRole(.rowNote).foregroundStyle(Theme.Palette.ink2)
                }
            }
        }
        .sheet(item: $shown) { CoachReadDataSheet(detail: $0) }
    }

    private func toggle(_ index: Int) {
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) {
            if opened.remove(index) == nil { opened.insert(index) }
        }
    }

    @ViewBuilder
    private func toolLine(_ tool: CoachReadSummary.Tool, index: Int) -> some View {
        let open = opened.contains(index)
        VStack(alignment: .leading, spacing: 6) {
            if tool.isOpenable {
                Button { toggle(index) } label: {
                    (Text(tool.title) + Text("\u{00A0}") + Text(Image(systemName: open ? "chevron.up" : "chevron.down")).font(.system(size: 12, weight: .semibold)))
                        .typeRole(.rowNote)
                        .foregroundStyle(Theme.Palette.ink)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tool.title)
                .accessibilityValue(open ? "Expanded" : "Collapsed")
                .accessibilityHint("Shows what Coach found")
                if open { finding(tool) }
            } else {
                Text(tool.title).typeRole(.rowNote).foregroundStyle(Theme.Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier(tool.running ? "coach-read-running" : "coach-step-text")
            }
        }
    }

    /// What a call found, indented like a continuation of its line.
    private func finding(_ tool: CoachReadSummary.Tool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let text = tool.error ?? tool.summary {
                Text(text).typeRole(.rowNote).foregroundStyle(Theme.Palette.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if tool.error == nil, let detail = tool.detail {
                Button { shown = detail } label: {
                    (Text("Show the data") + Text("\u{00A0}") + Text(Image(systemName: "chevron.right")).font(.system(size: 12, weight: .semibold)))
                        .typeRole(.rowNote)
                        .foregroundStyle(Theme.Palette.ink2)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Shows the data Coach read")
            }
        }
        .padding(.leading, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .transition(.opacity)
    }
}

/// While a reply runs. Until the answer starts: the pixel wave and one line
/// saying what Coach is doing, each new status replacing the last. Once the
/// answer's words arrive: "Worked for 14s", the time since the question was
/// sent. The status line is set apart from the answer (13 pt, `ink2`, beside
/// the indicator) so it never reads as the answer's start.
///
/// The pixel wave and its line are a button: it opens, right under itself,
/// the steps so far in the order they happened (what Coach said, each call,
/// the one running). When the answer starts the header becomes "Worked for"
/// and stays as open or closed as it was.
struct LiveCoachWorkView: View {
    let tools: [LiveToolActivity]
    /// What Coach said before its tools ran, folded out of the answer.
    var notes: [String] = []
    /// The status line the server is holding back from the answer, if any.
    var status: String?
    /// The answer has started streaming.
    var answering = false

    @State private var expanded = false
    /// When this turn's work began, and how long it took once the answer started.
    @State private var began = Date()
    @State private var workedMs: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var calls: [CoachReadSummary.Call] { tools.map(CoachReadSummary.Call.init) }

    private var running: LiveToolActivity? { tools.last { !$0.isComplete } }

    private var steps: [CoachReadSummary.Step] { CoachReadSummary.steps(calls: calls, notes: notes) }

    /// "Worked for 14s", or the "Read …" sentence when no time was taken.
    private var header: String? {
        guard !tools.isEmpty else { return nil }
        return CoachReadSummary.header(durationMs: workedMs, endedEarly: false,
                                       sentence: CoachReadSummary.sentence(calls.filter { !$0.running }))
    }

    private func toggle() {
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { expanded.toggle() }
    }

    private func freezeTime() {
        guard answering, workedMs == nil else { return }
        workedMs = max(1, Int(Date().timeIntervalSince(began) * 1_000))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if answering {
                if let header {
                    CoachWorkHeader(text: header, expanded: expanded, onToggle: toggle)
                    if expanded {
                        CoachWorkSteps(steps: steps).padding(.top, 10).padding(.bottom, 8).transition(.opacity)
                    }
                }
            } else {
                CoachWorkingLine(text: Self.line(status: status, notes: notes, tools: tools, range: running?.range),
                                 segment: segment, expanded: expanded, onToggle: toggle)
                    .accessibilityIdentifier("coach-working")
                if expanded {
                    openedSteps.padding(.top, 10).transition(.opacity)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(reduceMotion ? nil : .snappy, value: answering)
        .sensoryFeedback(.selection, trigger: expanded)
        .onAppear(perform: freezeTime)
        .onChange(of: answering) { _, _ in freezeTime() }
    }

    /// The steps so far, in the order they happened.
    @ViewBuilder
    private var openedSteps: some View {
        let line = Self.line(status: status, notes: notes, tools: tools, range: running?.range)
        let shown = CoachReadSummary.steps(steps, showing: line)
        if shown.isEmpty {
            Text("Coach hasn’t read anything yet.")
                .typeRole(.rowNote).foregroundStyle(Theme.Palette.ink2)
                .accessibilityIdentifier("coach-working-steps")
        } else {
            CoachWorkSteps(steps: shown)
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
