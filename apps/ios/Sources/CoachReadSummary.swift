import Foundation

/// What Coach read, as the sentence under the question and the lines it opens
/// to. Pure: it takes tool names and row counts and returns words, so every
/// phrasing is testable.
///
/// "Read 30 days of recovery, 7 nights of sleep and 2 workouts."
enum CoachReadSummary {
    /// One tool call, from a finished work log or a live turn.
    struct Call: Equatable {
        var name: String
        var rows: Int?
        var durationMs: Int? = nil
        var failed = false
        /// The days the call read, once known (while it runs, from its start).
        var range: CoachDigestRange? = nil
        /// What it found.
        var digest: CoachDigest? = nil
    }

    /// One line of the opened sentence: what a single tool call returned.
    struct Line: Equatable {
        var figure: String
        var unit: String?
        /// Nil when the unit already names what was read ("35 workouts",
        /// not "35 workouts Workouts").
        var label: String?
        /// What the call looked at and found, one thing per line: the days it
        /// covered ("Nov 26 to Dec 10"), then the digest's sentence. "Failed"
        /// leads a call that failed. There is no timing: it is noise.
        var note: String?
        /// The data behind the line, when it has a series to show.
        var detail: Detail?

        /// The note's lines.
        var noteLines: [String] { note?.components(separatedBy: "\n").filter { !$0.isEmpty } ?? [] }

        /// One sentence for VoiceOver: "13 days, Strain, Nov 26 to Dec 10. Averaged 10.3."
        var spoken: String {
            [[figure, unit].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " "), label,
             noteLines.isEmpty ? nil : noteLines.joined(separator: ". ").replacingOccurrences(of: "..", with: ".")]
                .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
        }
    }

    /// What a tap on a call shows: its series, as the words around it.
    struct Detail: Equatable, Identifiable {
        /// The topic ("Strain").
        var title: String
        /// "Nov 26 to Dec 10, 13 days".
        var subtitle: String
        /// The digest's sentence.
        var summary: String?
        var unit: String?
        var points: [CoachDigest.Point]

        var id: String { "\(title)|\(subtitle)" }

        /// The semibold first clause of the summary, and the rest.
        var caption: (lead: String, rest: String?) { CoachReadSummary.captionSplit(summary ?? "") }

        /// Newest first.
        var newestFirst: [CoachDigest.Point] { points.sorted { $0.date > $1.date } }

        var average: Double? {
            points.isEmpty ? nil : points.map(\.value).reduce(0, +) / Double(points.count)
        }
    }

    /// How many items the sentence names before it says "and N more".
    static let sentenceLimit = 3
    /// How many lines the opened sentence shows before it says "and N more".
    static let lineLimit = 6

    // MARK: Tool vocabulary

    private struct Topic {
        /// What one row is, singular and plural ("day", "days").
        var one: String
        var many: String
        /// What the rows are of ("recovery"); nil when the unit is the topic ("workouts").
        var of: String?
        /// The heading of the opened line.
        var title: String

        /// "30 days of recovery", "1 workout", or "no recovery" for none.
        func phrase(rows: Int) -> String {
            if rows == 0 { return "no \(of ?? many)" }
            let unit = rows == 1 ? one : many
            return of.map { "\(rows) \(unit) of \($0)" } ?? "\(rows) \(unit)"
        }
        /// "recovery" or "workouts": the topic without a count.
        var bare: String { of ?? many }
    }

    private static let topics: [String: Topic] = [
        "query_recovery": Topic(one: "day", many: "days", of: "recovery", title: "Recovery"),
        "query_sleep": Topic(one: "night", many: "nights", of: "sleep", title: "Sleep"),
        "query_strain": Topic(one: "day", many: "days", of: "strain", title: "Strain"),
        "query_workouts": Topic(one: "workout", many: "workouts", of: nil, title: "Workouts"),
        "query_naps": Topic(one: "nap", many: "naps", of: nil, title: "Naps"),
        "query_journal": Topic(one: "journal entry", many: "journal entries", of: nil, title: "Journal"),
        "query_daily_snapshot": Topic(one: "daily snapshot", many: "daily snapshots", of: nil, title: "Daily snapshot"),
        "query_workout_plans": Topic(one: "workout plan", many: "workout plans", of: nil, title: "Workout plans"),
        "query_food": Topic(one: "day", many: "days", of: "food", title: "Food"),
    ]

    /// Tools that change something rather than read it.
    private static let actions: [String: (done: String, doing: String, title: String)] = [
        "save_workout_plan": ("Saved a workout plan", "Saving a workout plan", "Saving workout plan"),
        "trigger_whoop_sync": ("Synced Whoop", "Syncing Whoop", "Syncing Whoop"),
        // Estimating saves nothing to the log, but it runs inference and keeps
        // an estimate for the yes that follows, so it reads as an action.
        "estimate_food": ("Estimated the food", "Estimating the food", "Estimating food"),
        "log_food": ("Logged food to Fuel", "Logging food", "Logging food"),
    ]

    static func isRead(_ name: String) -> Bool { actions[name] == nil }

    private static func topic(for name: String) -> Topic {
        if let known = topics[name] { return known }
        let words = name.replacingOccurrences(of: "query_", with: "").replacingOccurrences(of: "_", with: " ")
        return Topic(one: "row", many: "rows", of: words, title: words.prefix(1).uppercased() + words.dropFirst())
    }

    // MARK: Sentence

    /// The `ink2` sentence: what Coach read, then what it did. Nil when the
    /// turn used no tools.
    static func sentence(_ calls: [Call], limit: Int = sentenceLimit) -> String? {
        let reads = calls.filter { isRead($0.name) && !$0.failed }
        var parts: [String] = []
        // Calls of one tool add up, in the order the tools first appeared.
        var totals: [(name: String, rows: Int?)] = []
        for call in reads {
            if let index = totals.firstIndex(where: { $0.name == call.name }) {
                if let more = call.rows { totals[index].rows = (totals[index].rows ?? 0) + more }
            } else {
                totals.append((call.name, call.rows))
            }
        }
        let phrases = totals.map { total -> String in
            let t = topic(for: total.name)
            return total.rows.map { t.phrase(rows: $0) } ?? t.bare
        }
        if !phrases.isEmpty {
            parts.append("Read \(join(phrases, limit: limit)).")
        }
        var seenActions = Set<String>()
        for call in calls where !call.failed {
            if let action = actions[call.name], seenActions.insert(call.name).inserted {
                parts.append("\(action.done).")
            }
        }
        var failedReads: [String] = []
        for call in calls where call.failed {
            if let action = actions[call.name] {
                parts.append("\(action.doing) failed.")
            } else {
                let bare = topic(for: call.name).bare
                if !failedReads.contains(bare) { failedReads.append(bare) }
            }
        }
        if !failedReads.isEmpty {
            parts.append("Couldn’t read \(join(failedReads, limit: limit)).")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    /// "A", "A and B", "A, B and C", and "A, B, C and 2 more" past `limit`.
    static func join(_ items: [String], limit: Int) -> String {
        guard items.count > limit, limit > 0 else {
            switch items.count {
            case 0: return ""
            case 1: return items[0]
            default: return items.dropLast().joined(separator: ", ") + " and " + items[items.count - 1]
            }
        }
        return items.prefix(limit).joined(separator: ", ") + " and \(items.count - limit) more"
    }

    // MARK: Lines

    /// One line per tool call, capped with "and N more".
    static func lines(_ calls: [Call], limit: Int = lineLimit) -> (lines: [Line], more: Int) {
        let shown = calls.prefix(limit).map(line)
        return (Array(shown), max(0, calls.count - limit))
    }

    private static func line(_ call: Call) -> Line {
        let note = note(call)
        if let action = actions[call.name] {
            return Line(figure: "", unit: nil, label: action.title, note: note)
        }
        let t = topic(for: call.name)
        // No count, no figure: the line leads with its label, never a dash.
        let figure = call.rows.map(String.init) ?? ""
        let unit = call.rows.map { $0 == 1 ? t.one : t.many }
        // A topic that is its own unit ("workouts") is already said by the
        // unit; the title would only repeat it. Without a count it is the label.
        let label = t.of == nil && unit != nil ? nil : t.title
        return Line(figure: figure, unit: unit, label: label, note: note, detail: detail(call, topic: t))
    }

    private static func note(_ call: Call) -> String? {
        var parts: [String] = []
        if call.failed { parts.append("Failed") }
        if let range = rangeText(call.range ?? call.digest?.range) { parts.append(range) }
        if let summary = call.digest?.summary?.trimmingCharacters(in: .whitespacesAndNewlines), !summary.isEmpty {
            parts.append(summary)
        }
        return parts.isEmpty ? nil : parts.joined(separator: "\n")
    }

    private static func detail(_ call: Call, topic t: Topic) -> Detail? {
        guard !call.failed, let digest = call.digest, let series = digest.chartSeries else { return nil }
        let count = call.rows ?? series.points.count
        let counted = "\(count) \(count == 1 ? t.one : t.many)"
        let subtitle = [rangeText(call.range ?? digest.range), counted].compactMap { $0 }.joined(separator: ", ")
        let summary = digest.summary?.trimmingCharacters(in: .whitespacesAndNewlines)
        return Detail(title: t.title, subtitle: subtitle, summary: summary?.isEmpty == false ? summary : nil,
                      unit: series.unit, points: series.points)
    }

    // MARK: Words for days and values

    private static func formatter(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = .current
        f.dateFormat = format
        return f
    }

    /// "Dec 6" for a day ("2026-12-06"); nil when it doesn't parse.
    static func dayText(_ day: String?) -> String? {
        guard let day, let date = ChartDate.parse(day) else { return nil }
        return formatter("MMM d").string(from: date)
    }

    /// "Nov 26 to Dec 10", "Dec 3" for one day, and "Dec 28, 2025 to Jan 3"
    /// across a year. Nil when neither end reads.
    static func rangeText(_ range: CoachDigestRange?) -> String? {
        guard let range else { return nil }
        let start = range.start.flatMap(ChartDate.parse)
        let end = range.end.flatMap(ChartDate.parse)
        let calendar = Calendar(identifier: .gregorian)
        switch (start, end) {
        case (nil, nil): return nil
        case (let one?, nil), (nil, let one?): return formatter("MMM d").string(from: one)
        case (let start?, let end?):
            if calendar.isDate(start, inSameDayAs: end) { return formatter("MMM d").string(from: start) }
            let crosses = calendar.component(.year, from: start) != calendar.component(.year, from: end)
            return "\(formatter(crosses ? "MMM d, yyyy" : "MMM d").string(from: start)) to \(formatter("MMM d").string(from: end))"
        }
    }

    /// 9.68 as "9.7", 2150 as "2,150", with its unit: "72 ms", "9.7", "64%".
    static func valueText(_ value: Double, unit: String?) -> String {
        let number = value.formatted(.number.locale(Locale(identifier: "en_US")).precision(.fractionLength(0...1)))
        guard let unit, !unit.isEmpty else { return number }
        return unit == "%" ? number + unit : "\(number) \(unit)"
    }

    /// The summary's first sentence (semibold in the caption) and the rest.
    static func captionSplit(_ summary: String) -> (lead: String, rest: String?) {
        let text = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let stop = text.range(of: ". ") else { return (text, nil) }
        let lead = String(text[..<stop.upperBound]).trimmingCharacters(in: .whitespaces)
        let rest = String(text[stop.upperBound...]).trimmingCharacters(in: .whitespaces)
        return (lead, rest.isEmpty ? nil : rest)
    }

    /// A series as the readings of a `Landform`: each day's place in the span
    /// from the first to the last, so a missing day leaves a gap the ridge
    /// bridges. A day that doesn't parse takes its order instead.
    static func landformSamples(_ points: [CoachDigest.Point]) -> (samples: [LandformShape.Sample], days: Int) {
        let ordered = points.sorted { $0.date < $1.date }
        let dates = ordered.map { ChartDate.parse($0.date) }
        let calendar = Calendar(identifier: .gregorian)
        guard let first = dates.first ?? nil, dates.allSatisfy({ $0 != nil }) else {
            return (ordered.enumerated().map { .init(day: $0.offset, value: $0.element.value) }, max(ordered.count, 2))
        }
        let days = zip(ordered, dates).map { point, date -> LandformShape.Sample in
            let offset = calendar.dateComponents([.day], from: first, to: date ?? first).day ?? 0
            return .init(day: offset, value: point.value)
        }
        return (days, max((days.map(\.day).max() ?? 0) + 1, 2))
    }

    /// "Worked for 14s": the turn's total, once, in place of a time per call.
    static func workedFor(_ milliseconds: Int?) -> String? {
        guard let milliseconds, milliseconds > 0 else { return nil }
        return "Worked for \(duration(milliseconds).replacingOccurrences(of: ".0s", with: "s"))"
    }

    /// "0.4s", "12s", "1m 5s".
    static func duration(_ milliseconds: Int) -> String {
        if milliseconds < 1_000 { return "\(milliseconds)ms" }
        if milliseconds < 60_000 {
            let seconds = Double(milliseconds) / 1_000
            return seconds < 10 ? String(format: "%.1fs", seconds) : "\(Int(seconds.rounded()))s"
        }
        return "\(milliseconds / 60_000)m \((milliseconds % 60_000) / 1_000)s"
    }

    // MARK: Live

    /// The line for the step still running: "Reading strain, Nov 26 to Dec 10…".
    static func runningText(_ name: String, range: CoachDigestRange? = nil) -> String {
        if let action = actions[name] { return "\(action.doing)…" }
        let bare = topic(for: name).bare
        return rangeText(range).map { "Reading \(bare), \($0)…" } ?? "Reading \(bare)…"
    }
}

extension CoachReadSummary.Call {
    init(_ tool: CoachToolActivity) {
        self.init(name: tool.name, rows: tool.rows, durationMs: tool.durationMs, failed: tool.status == "error",
                  range: tool.digest?.range, digest: tool.digest)
    }

    init(_ tool: LiveToolActivity) {
        self.init(name: tool.name, rows: tool.rows, failed: tool.hasFailed,
                  range: tool.digest?.range ?? tool.range, digest: tool.digest)
    }
}
