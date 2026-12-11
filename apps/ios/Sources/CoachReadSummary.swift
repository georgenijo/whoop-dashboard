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
        /// Why it failed, when it said.
        var error: String? = nil
        /// How many notes Coach had said when it started; nil on old logs.
        var notesBefore: Int? = nil
        /// Still running, live only.
        var running = false
    }

    /// One step of the opened work, in the order it happened.
    enum Step: Equatable {
        /// Something Coach said while it worked.
        case note(String)
        case tool(Tool)
        /// "and 3 more": tool lines past the cap.
        case more(Int)
    }

    /// One tool call as a single quiet line, and what opens under it.
    struct Tool: Equatable {
        /// One sentence: "Read 13 days of strain, Nov 26 to Dec 10".
        var title: String
        /// The digest's sentence, shown when the line is opened.
        var summary: String?
        /// The failure's message, shown instead of the summary.
        var error: String?
        /// The data behind it, when it has a series to show.
        var detail: Detail?
        var running = false

        /// Something to open under the line, so it gets a chevron.
        var isOpenable: Bool { summary != nil || error != nil || detail != nil }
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
    /// How many tool lines the opened work shows before it says "and N more".
    static let toolLineLimit = 12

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
    private static let actions: [String: (done: String, doing: String)] = [
        "save_workout_plan": ("Saved a workout plan", "Saving a workout plan"),
        "trigger_whoop_sync": ("Synced Whoop", "Syncing Whoop"),
        // Estimating saves nothing to the log, but it runs inference and keeps
        // an estimate for the yes that follows, so it reads as an action.
        "estimate_food": ("Estimated the food", "Estimating the food"),
        "log_food": ("Logged food to Fuel", "Logging food"),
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

    // MARK: Steps

    /// The opened work in the order it happened: each note where Coach said
    /// it, each tool call as one line. `notesBefore` places the notes; a log
    /// from before it has the notes first, then the calls. Notes left over
    /// come after the last call. Past `limit` tool lines it says "and N more".
    static func steps(calls: [Call], notes: [String], limit: Int = toolLineLimit) -> [Step] {
        var steps: [Step] = []
        var said = 0
        let ordered = calls.contains { $0.notesBefore != nil }
        func say(upTo count: Int) {
            let upper = min(count, notes.count)
            guard upper > said else { return }
            for note in CoachNarration.paragraphs(Array(notes[said..<upper])) { steps.append(.note(note)) }
            said = upper
        }
        var shown = 0
        for call in calls {
            say(upTo: call.notesBefore ?? (ordered ? said : notes.count))
            if shown == limit {
                steps.append(.more(calls.count - limit))
                return steps
            }
            steps.append(.tool(tool(call)))
            shown += 1
        }
        say(upTo: notes.count)
        return steps
    }

    private static func tool(_ call: Call) -> Tool {
        let t = actions[call.name] == nil ? topic(for: call.name) : nil
        let error = call.failed ? call.error?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty : nil
        let summary = call.failed ? nil
            : call.digest?.summary?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        return Tool(title: toolTitle(call), summary: summary, error: error,
                    detail: t.flatMap { detail(call, topic: $0) }, running: call.running)
    }

    /// The line for one call. A read says what it read and the days it
    /// covered, an action says what it did, a failure says what it couldn't.
    /// Never a dash, never a lowercase topic standing as a label.
    ///
    /// "Read 13 days of strain, Nov 26 to Dec 10", "Read 23 daily snapshots,
    /// Dec 4 to Dec 11", "Read workout plans", "Saved a workout plan",
    /// "Couldn’t read sleep", "Reading strain, Nov 26 to Dec 10…".
    static func toolTitle(_ call: Call) -> String {
        let range = rangeText(call.range ?? call.digest?.range)
        if call.running { return runningText(call.name, range: call.range ?? call.digest?.range) }
        if let action = actions[call.name] {
            return call.failed ? "\(action.doing) failed" : action.done
        }
        let t = topic(for: call.name)
        let what: String
        if call.failed {
            what = "Couldn’t read \(t.bare)"
        } else if let rows = call.rows {
            what = rows == 0 ? "Found no \(t.bare)" : "Read \(t.phrase(rows: rows))"
        } else {
            what = "Read \(t.bare)"
        }
        return [what, range].compactMap { $0 }.joined(separator: ", ")
    }

    // MARK: Header

    /// What the collapsed work says: "Worked for 14s", "Stopped after 4s"
    /// when the turn ended early, and the "Read …" sentence when no time was
    /// recorded. Nil when there is nothing to say.
    static func header(durationMs: Int?, endedEarly: Bool, sentence: String?) -> String? {
        if let time = durationText(durationMs) { return endedEarly ? "Stopped after \(time)" : "Worked for \(time)" }
        return sentence
    }

    /// "14s", "9s", "1m 5s": whole seconds, never under 1s; nil for no time.
    static func durationText(_ milliseconds: Int?) -> String? {
        guard let milliseconds, milliseconds > 0 else { return nil }
        if milliseconds < 60_000 { return "\(max(1, Int((Double(milliseconds) / 1_000).rounded())))s" }
        return duration(milliseconds)
    }

    /// The steps opened under the working line, without a trailing note that
    /// the line itself is already showing.
    static func steps(_ steps: [Step], showing line: String) -> [Step] {
        guard case .note(let last)? = steps.last,
              last.trimmingCharacters(in: .whitespacesAndNewlines) == line.trimmingCharacters(in: .whitespacesAndNewlines)
        else { return steps }
        return Array(steps.dropLast())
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
        durationText(milliseconds).map { "Worked for \($0)" }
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
                  range: tool.digest?.range, digest: tool.digest, error: tool.error, notesBefore: tool.notesBefore)
    }

    init(_ tool: LiveToolActivity) {
        self.init(name: tool.name, rows: tool.rows, failed: tool.hasFailed,
                  range: tool.digest?.range ?? tool.range, digest: tool.digest,
                  error: tool.error ?? tool.message, notesBefore: tool.notesBefore, running: !tool.isComplete)
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
