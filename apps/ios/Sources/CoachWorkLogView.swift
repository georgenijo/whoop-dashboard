import Foundation
import SwiftUI

/// What Coach read, as one `ink2` sentence that opens to one line per tool
/// call ("30 days  Recovery  0.4s"). Nothing about it is boxed or ruled.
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
                    })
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

/// The opened sentence: one line per tool call with what it returned, capped
/// with "and N more", then what Coach said while it worked, one paragraph
/// per sentence group.
///
/// Each line is the figure and its unit, the lookup, and its time, in that
/// order with real gaps between them. It sits on one line when it fits and
/// stacks the lookup and time under the figure when it does not (a narrow
/// column or a large text size), so no piece ever runs into the next.
struct CoachReadLines: View {
    let calls: [CoachReadSummary.Call]
    var notes: [String] = []
    var errors: [String] = []

    var body: some View {
        let built = CoachReadSummary.lines(calls)
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(built.lines.enumerated()), id: \.offset) { _, line in
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        figure(line, wraps: false)
                        details(line)
                    }
                    // Stacked, every piece may wrap and the time gets its own
                    // line, so nothing is wider than the column at any size.
                    VStack(alignment: .leading, spacing: 0) {
                        figure(line, wraps: true)
                        stackedDetails(line)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(line.spoken)
            }
            if built.more > 0 {
                Text("and \(built.more) more")
                    .typeRole(.rowNote)
                    .foregroundStyle(Theme.Palette.ink2)
            }
            ForEach(Array(CoachNarration.paragraphs(notes).enumerated()), id: \.offset) { _, note in
                Text(note).typeRole(.rowNote).foregroundStyle(Theme.Palette.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(Array(errors.enumerated()), id: \.offset) { _, error in
                Text(error).typeRole(.rowNote).foregroundStyle(Theme.Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// "35 workouts": the figure in rounded tabular digits, its unit beside it.
    /// On one line it keeps its natural width; stacked, the unit wraps.
    @ViewBuilder
    private func figure(_ line: CoachReadSummary.Line, wraps: Bool) -> some View {
        if !line.figure.isEmpty || line.unit != nil {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                if !line.figure.isEmpty {
                    Text(line.figure)
                        .font(Theme.FontStyle.mono(20))
                        .foregroundStyle(Theme.Palette.ink)
                        .fixedSize()
                }
                if let unit = line.unit {
                    Text(unit).typeRole(.rowUnit).foregroundStyle(Theme.Palette.ink2)
                        .fixedSize(horizontal: !wraps, vertical: true)
                }
            }
            .fixedSize(horizontal: !wraps, vertical: false)
        }
    }

    /// The lookup over its time, each wrapping in the column.
    private func stackedDetails(_ line: CoachReadSummary.Line) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let label = line.label {
                Text(label).typeRole(.rowLabel).foregroundStyle(Theme.Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let note = line.note {
                Text(note).typeRole(.rowNote).foregroundStyle(Theme.Palette.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// The lookup ("Recovery") and its time ("0.4s").
    private func details(_ line: CoachReadSummary.Line) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if let label = line.label {
                Text(label).typeRole(.rowLabel).foregroundStyle(Theme.Palette.ink)
            }
            if let note = line.note {
                Text(note).typeRole(.rowNote).foregroundStyle(Theme.Palette.ink2)
            }
        }
        .fixedSize()
    }
}

/// While a reply runs: the sentence for what has been read, and the step still
/// running as a line with an ink dot.
struct LiveCoachWorkView: View {
    let tools: [LiveToolActivity]
    /// What Coach said before its tools ran, folded out of the answer.
    var notes: [String] = []

    /// Opened by default is not needed: the sentence is short and the running
    /// step is always visible. Opening shows one line per finished call.
    @State private var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var finished: [CoachReadSummary.Call] {
        tools.filter(\.isComplete).map(CoachReadSummary.Call.init)
    }

    private var running: LiveToolActivity? { tools.last { !$0.isComplete } }

    private var sentence: String? { CoachReadSummary.sentence(finished) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let sentence {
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
                .accessibilityLabel(sentence)
                .accessibilityValue(expanded ? "Expanded" : "Collapsed")
                if expanded {
                    CoachReadLines(calls: finished, notes: notes).padding(.vertical, 8)
                }
            }
            // The step still running, in ink on the text edge, with an 8 pt dot
            // in the gutter 18 pt to its left, level with the x-height.
            Text(runningText)
                .typeRole(.rowNote)
                .foregroundStyle(Theme.Palette.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .topLeading) {
                    WorkingDot()
                        .offset(x: -18, y: 7)
                        .accessibilityHidden(true)
                }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.updatesFrequently)
            .accessibilityIdentifier("coach-working")
            ForEach(tools.filter { $0.hasFailed }) { tool in
                if let message = tool.error ?? tool.message, !message.isEmpty {
                    Text(message).typeRole(.rowNote).foregroundStyle(Theme.Palette.ink2)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(reduceMotion ? nil : .snappy, value: tools)
    }

    private var runningText: String {
        if let running { return CoachReadSummary.runningText(running.name) }
        return tools.isEmpty ? "Thinking…" : "Writing the answer…"
    }
}

/// The running step's dot. It breathes while Coach works, so a long wait
/// never looks stalled; with Reduce Motion it is a steady dot.
private struct WorkingDot: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dim = false

    var body: some View {
        Circle()
            .fill(Theme.Palette.ink)
            .frame(width: 8, height: 8)
            .opacity(dim ? 0.3 : 1)
            .scaleEffect(dim ? 0.8 : 1)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { dim = true }
            }
    }
}

#Preview("Work log states") {
    VStack(alignment: .leading, spacing: 24) {
        LiveCoachWorkView(tools: [])
        LiveCoachWorkView(tools: [
            LiveToolActivity(name: "query_sleep", stage: nil),
            LiveToolActivity(name: "query_recovery", stage: "reading 30 days")
        ])
    }
    .padding()
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .background(Theme.Palette.canvas)
}
