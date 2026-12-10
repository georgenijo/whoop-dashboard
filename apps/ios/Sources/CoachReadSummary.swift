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
    }

    /// One line of the opened sentence: what a single tool call returned.
    struct Line: Equatable {
        var figure: String
        var unit: String?
        /// Nil when the unit already names what was read ("35 workouts",
        /// not "35 workouts Workouts").
        var label: String?
        var note: String?

        /// One sentence for VoiceOver: "35 workouts, 38ms", "30 days, Recovery, 0.4s".
        var spoken: String {
            [[figure, unit].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " "), label, note]
                .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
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
        if let action = actions[call.name] {
            return Line(figure: "", unit: nil, label: action.title, note: note(call))
        }
        let t = topic(for: call.name)
        let figure = call.rows.map(String.init) ?? "—"
        let unit = call.rows.map { $0 == 1 ? t.one : t.many }
        // A topic that is its own unit ("workouts") is already said by the
        // unit; the title would only repeat it. Without a count it is the label.
        let label = t.of == nil && unit != nil ? nil : t.title
        return Line(figure: figure, unit: unit, label: label, note: note(call))
    }

    private static func note(_ call: Call) -> String? {
        var parts: [String] = []
        if call.failed { parts.append("Failed") }
        if let ms = call.durationMs, ms >= 0 { parts.append(duration(ms)) }
        return parts.isEmpty ? nil : parts.joined(separator: ". ")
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

    /// The line for the step still running: "Reading workouts…".
    static func runningText(_ name: String) -> String {
        if let action = actions[name] { return "\(action.doing)…" }
        return "Reading \(topic(for: name).bare)…"
    }
}

extension CoachReadSummary.Call {
    init(_ tool: CoachToolActivity) {
        self.init(name: tool.name, rows: tool.rows, durationMs: tool.durationMs, failed: tool.status == "error")
    }

    init(_ tool: LiveToolActivity) {
        self.init(name: tool.name, rows: tool.rows, failed: tool.hasFailed)
    }
}
