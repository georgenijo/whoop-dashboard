import Foundation

/// Pure formatting for the Plans screens, kept out of the views for tests.
enum PlansPresentation {
    /// "Mon" and "Nov 9" for a calendar date like "2026-11-09".
    static func dayParts(_ date: String) -> (weekday: String, day: String)? {
        guard let parsed = ChartDate.parse(String(date.prefix(10))) else { return nil }
        return (
            parsed.formatted(.dateTime.weekday(.abbreviated)),
            parsed.formatted(.dateTime.month(.abbreviated).day())
        )
    }

    /// "Nov 9 – Nov 15" for the first and last day of a week. Weekdays are
    /// named elsewhere ("Tue", "Thu"), never reduced to one letter.
    static func weekRange(_ days: [PlanRecovery.Day]) -> String? {
        guard let first = days.first.flatMap({ dayParts($0.date) }),
              let last = days.last.flatMap({ dayParts($0.date) }) else { return nil }
        return "\(first.day) – \(last.day)"
    }

    static func instant(_ iso: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: iso) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: iso)
    }

    static func monthDay(_ iso: String) -> String? {
        instant(iso)?.formatted(.dateTime.month(.abbreviated).day())
    }

    /// Sessions are the days that have something to do; rest days stay in the
    /// list but are not numbered.
    static func isSession(_ day: WorkoutPlan.Day) -> Bool {
        day.intensity != .rest && !day.exercises.isEmpty
    }

    /// Any day with exercises is expandable, whatever its intensity: a rest
    /// day can still carry stretching or mobility work.
    static func hasDetails(_ day: WorkoutPlan.Day) -> Bool { !day.exercises.isEmpty }

    /// 1-based session numbers aligned with `days`; nil for rest days.
    static func sessionNumbers(_ days: [WorkoutPlan.Day]) -> [Int?] {
        var next = 0
        return days.map { day in
            guard isSession(day) else { return nil }
            next += 1
            return next
        }
    }

    static func sessionCount(_ plan: WorkoutPlan) -> Int {
        plan.plan.days.filter(isSession).count
    }

    static func countText(_ plan: WorkoutPlan) -> String {
        let count = sessionCount(plan)
        return "\(count) session\(count == 1 ? "" : "s")"
    }

    static func authorText(_ author: WorkoutPlan.Author) -> String? {
        switch author {
        case .coach: return "by Coach"
        case .user: return "by you"
        case .unknown: return nil
        }
    }

    /// "4 sessions, by Coach, updated Nov 2"
    static func savedMeta(_ plan: WorkoutPlan) -> String {
        var parts = [countText(plan)]
        if let author = authorText(plan.createdBy) { parts.append(author) }
        if let updated = monthDay(plan.updatedAt) { parts.append("updated \(updated)") }
        return parts.joined(separator: ", ")
    }

    /// "By Coach, active, updated Nov 2": the note under a saved plan.
    static func savedNote(_ plan: WorkoutPlan) -> String {
        var parts: [String] = []
        switch plan.createdBy {
        case .coach: parts.append("By Coach")
        case .user: parts.append("By you")
        case .unknown: break
        }
        if plan.isActive { parts.append("active") }
        if let updated = monthDay(plan.updatedAt) { parts.append("updated \(updated)") }
        return parts.joined(separator: ", ")
    }

    /// `note` with each of its parts held on one line, so a note that wraps in
    /// a narrow column breaks after a comma ("By Coach, active," / "updated
    /// Dec 4"), never between "updated" and its date.
    static func wrappingByPart(_ note: String) -> String {
        note.components(separatedBy: ", ")
            .map { $0.replacingOccurrences(of: " ", with: "\u{00A0}") }
            .joined(separator: ", ")
    }

    /// "Made by Coach on Nov 2, updated Nov 9"
    static func provenance(_ plan: WorkoutPlan) -> String? {
        var parts: [String] = []
        let created = monthDay(plan.createdAt)
        switch (plan.createdBy, created) {
        case (.coach, let date?): parts.append("Made by Coach on \(date)")
        case (.user, let date?): parts.append("Made by you on \(date)")
        case (.coach, nil): parts.append("Made by Coach")
        case (.user, nil): parts.append("Made by you")
        case (.unknown, let date?): parts.append("Created \(date)")
        case (.unknown, nil): break
        }
        if let updated = monthDay(plan.updatedAt), updated != created { parts.append("updated \(updated)") }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    /// The first few exercise names, then how many more.
    static func exerciseSummary(_ day: WorkoutPlan.Day, limit: Int = 4) -> String {
        let names = day.exercises.map(\.name)
        guard names.count > limit else { return names.joined(separator: ", ") }
        return names.prefix(limit).joined(separator: ", ") + " +\(names.count - limit)"
    }

    // MARK: A plan's week

    /// A day's name taken apart for the week list: "Tuesday – Easy + Strength"
    /// is Tuesday in the margin and "Easy + Strength" as the label, and
    /// "Thu Dec 10 – Controlled Tempo" also carries its date.
    struct DayTitle: Equatable {
        /// "Tuesday", when the name starts with a weekday.
        var weekday: String?
        /// 1 (Sunday) to 7, the `Calendar` convention.
        var weekdayNumber: Int?
        /// "Dec 10", when a date follows the weekday.
        var date: String?
        var month: Int?
        var dayOfMonth: Int?
        /// The name without its weekday and date; empty when that was all of it.
        var label: String

        /// "Tue": the weekday as the margin shows it.
        var shortWeekday: String? { weekday.map { String($0.prefix(3)) } }
    }

    private static let weekdays = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
    private static let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
    private static let dayTitlePattern = try? NSRegularExpression(
        pattern: #"^(sun|mon|tue|wed|thu|fri|sat)([a-z]*)\.?(?![a-z])(?:\s+(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\.?\s+(\d{1,2})\b)?\s*(?:[–—:,·-]\s*)?(.*)$"#,
        options: [.caseInsensitive])

    static func dayTitle(_ name: String) -> DayTitle {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let range = NSRange(trimmed.startIndex..., in: trimmed)
        guard let pattern = dayTitlePattern, let match = pattern.firstMatch(in: trimmed, range: range) else {
            return DayTitle(label: trimmed)
        }
        func group(_ index: Int) -> String? {
            Range(match.range(at: index), in: trimmed).map { String(trimmed[$0]) }
        }
        // "Thurs" is Thursday; "Monster truck" is not Monday.
        let word = ((group(1) ?? "") + (group(2) ?? "")).lowercased()
        guard let index = weekdays.firstIndex(where: { $0.lowercased().hasPrefix(word) }) else {
            return DayTitle(label: trimmed)
        }
        var title = DayTitle(weekday: weekdays[index], weekdayNumber: index + 1,
                             label: (group(5) ?? "").trimmingCharacters(in: .whitespaces))
        if let month = group(3), let day = group(4), let monthIndex = months.firstIndex(of: month.lowercased()),
           let dayNumber = Int(day) {
            title.month = monthIndex + 1
            title.dayOfMonth = dayNumber
            title.date = "\(month.prefix(1).uppercased())\(month.dropFirst().lowercased()) \(dayNumber)"
        }
        return title
    }

    /// What the week list and the session's page call a day: its name
    /// without the weekday, else its focus, else its effort.
    static func dayLabel(_ day: WorkoutPlan.Day) -> String {
        let label = dayTitle(day.name).label
        if !label.isEmpty { return PlanScheme.sentenceStart(label) }
        if let focus = day.focus, !focus.isEmpty { return PlanScheme.sentenceStart(focus) }
        if day.intensity != .unknown { return day.intensity.label }
        return day.name
    }

    /// A day's effort in plain words: "reduced" is an easy day.
    static func effortWord(_ intensity: WorkoutPlan.Intensity) -> String? {
        switch intensity {
        case .hard: return "Hard"
        case .moderate: return "Moderate"
        case .reduced: return "Easy"
        case .rest: return "Rest"
        case .unknown: return nil
        }
    }

    /// The quiet word at the end of a day's row ("Hard"), or nil when the
    /// day's name already says it ("Thursday – Easy" is not "Easy Easy").
    static func dayEffort(_ day: WorkoutPlan.Day) -> String? {
        guard let word = effortWord(day.intensity) else { return nil }
        return says(dayLabel(day), word) ? nil : word
    }

    /// The line under a session's name: "Wednesday, hard effort",
    /// "Thursday, Dec 10", or "Hard effort" for a day with no weekday.
    static func daySubtitle(_ day: WorkoutPlan.Day) -> String? {
        let title = dayTitle(day.name)
        var parts: [String] = []
        if let weekday = title.weekday { parts.append(weekday) }
        if let date = title.date { parts.append(date) }
        if let word = effortWord(day.intensity), !says(dayLabel(day), word) {
            let phrase = day.intensity == .rest ? "rest day" : "\(word.lowercased()) effort"
            parts.append(phrase)
        }
        guard !parts.isEmpty else { return nil }
        return PlanScheme.sentenceStart(parts.joined(separator: ", "))
    }

    /// Whether `label` has `word` in it as a word of its own.
    private static func says(_ label: String, _ word: String) -> Bool {
        label.lowercased().split(whereSeparator: { !$0.isLetter }).contains { $0 == word.lowercased() }
    }

    /// The day of the week that is today, on the plan being followed: the
    /// day named for today's weekday, or for a day named with its date
    /// ("Thu Dec 10"), only on that date. Nil when no day, or more than one, fits.
    static func todayIndex(_ plan: WorkoutPlan, now: Date, calendar: Calendar = .current) -> Int? {
        guard plan.isActive else { return nil }
        let parts = calendar.dateComponents([.weekday, .month, .day], from: now)
        let hits = plan.plan.days.indices.filter { index in
            let title = dayTitle(plan.plan.days[index].name)
            guard let weekday = title.weekdayNumber, weekday == parts.weekday else { return false }
            guard let month = title.month, let day = title.dayOfMonth else { return true }
            return month == parts.month && day == parts.day
        }
        return hits.count == 1 ? hits[0] : nil
    }

    // MARK: A session's exercises

    /// One exercise as the session's page reads it: the name, the amount at
    /// the end of its line when it is short ("3 mi", "2 × 10–12") or on a
    /// line of its own when it is not, then what the name's colon held back
    /// and the note.
    struct ExerciseParts: Equatable {
        var label: String
        var amount: String?
        /// The amount fits at the end of the name's line.
        var amountTrails: Bool
        /// "Split squats, single-leg RDL, calf raises, plank" from
        /// "Runner strength: split squats, …".
        var detail: String?
        var note: String?
    }

    /// The longest amount that still sits at the end of the name's line.
    static let trailingAmountLength = 14

    static func exerciseParts(_ exercise: WorkoutPlan.Exercise) -> ExerciseParts {
        var label = exercise.name.trimmingCharacters(in: .whitespacesAndNewlines)
        var detail: String?
        if let colon = label.range(of: ": ") {
            let head = label[..<colon.lowerBound].trimmingCharacters(in: .whitespaces)
            let tail = label[colon.upperBound...].trimmingCharacters(in: .whitespaces)
            if !head.isEmpty, !tail.isEmpty {
                label = head
                detail = PlanScheme.sentenceStart(tail)
            }
        }
        let amount = self.amount(exercise.scheme)
        let note = exercise.note.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .flatMap { $0.isEmpty ? nil : PlanScheme.sentenceStart($0) }
        return ExerciseParts(label: label, amount: amount,
                             amountTrails: (amount?.count ?? 0) <= trailingAmountLength,
                             detail: detail, note: note)
    }

    /// A scheme as it reads beside its exercise: one set reads as its amount
    /// ("1 × 3 mi" is "3 mi"), sets read "2 × 10–12", and ranges take an en dash.
    static func amount(_ scheme: String) -> String? {
        var text = scheme.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        text = text.replacingOccurrences(of: #"^1\s*[x×]\s*(?=\d)"#, with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: #"(\d)\s*[x×]\s*(?=\d)"#, with: "$1 × ", options: .regularExpression)
        text = text.replacingOccurrences(of: #"(\d)\s*-\s*(?=\d)"#, with: "$1–", options: .regularExpression)
        return PlanScheme.sentenceStart(text)
    }

    static func percent(_ value: Double) -> String { "\(Int(value.rounded()))%" }

    static func signedPercent(_ value: Double) -> String {
        let rounded = Int(value.rounded())
        return rounded > 0 ? "+\(rounded)%" : "\(rounded)%"
    }

    /// Coach drafts. Both only pre-fill the composer; nothing is sent.
    static func swapDraft(planTitle: String, score: Double) -> String {
        "My recovery is \(percent(score)) today. Swap today's session in my \"\(planTitle)\" plan for a Zone 2 session and tell me why."
    }

    static func askDraft(planTitle: String, score: Double?) -> String {
        if let score {
            return "My recovery is \(percent(score)) today. Is today's session in my \"\(planTitle)\" plan still the right call?"
        }
        return "Is today's session in my \"\(planTitle)\" plan still the right call?"
    }

    static func adjustDraft(planTitle: String) -> String {
        "I'd like to adjust my \"\(planTitle)\" plan. Ask what I want to change first."
    }

    static let newPlanDraft = "Help me build a training plan that adjusts to my recovery. Ask about my goals, schedule and available equipment first."
}
