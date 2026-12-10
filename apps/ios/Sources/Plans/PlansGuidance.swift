import Foundation

/// The sentences on Plans, as pure functions of plain values so every state is
/// testable. The rule is the one Today follows: a sentence is true of the data
/// it was built from, and a missing value is said to be missing.
enum PlansGuidance {
    /// The hero: one sentence of guidance for today, with the reading it stands on.
    struct Hero: Equatable {
        /// The big sentence ("Keep it easy.").
        var sentence: String
        /// The first clause of the caption, set semibold ("Moderate recovery.").
        var lead: String
        /// What follows on the same paragraph: what drove the guidance.
        var rest: String?
    }

    /// Yesterday's strain from this high up is a hard day on its own.
    static let heavyStrain = 14.0
    /// A night this many hours under the need counts as short sleep.
    static let shortSleepDebtHours = 1.5

    /// What yesterday and last night add to today's band.
    struct Load: Equatable {
        var strain: Strain
        var sleep: Sleep

        enum Strain: Equatable { case unknown, light, heavy }
        enum Sleep: Equatable { case unknown, enough, short }

        /// How many of the two weigh on today.
        var flags: Int { (strain == .heavy ? 1 : 0) + (sleep == .short ? 1 : 0) }
    }

    static func load(_ facts: TodayFacts?) -> Load {
        guard let facts else { return Load(strain: .unknown, sleep: .unknown) }
        let strain: Load.Strain = facts.strain.map { $0 >= heavyStrain ? .heavy : .light } ?? .unknown
        var sleep = Load.Sleep.unknown
        if let hours = facts.sleepHours {
            if let need = facts.sleepNeedHours { sleep = need - hours >= shortSleepDebtHours ? .short : .enough }
            else { sleep = hours < 6 ? .short : .enough }
        }
        return Load(strain: strain, sleep: sleep)
    }

    /// The guidance for a band after yesterday's strain and last night's sleep.
    /// The band alone said "A steady session is a good call" to a 52 that
    /// followed a 17.2-strain day and 6.1 hours of sleep against a need of 8.4.
    static func sentence(band: RecoveryBand, load: Load) -> String {
        switch band {
        case .high:
            return load.flags == 0 ? "Green light for a hard session." : "Recovered, so a steady session is a good call."
        case .mid:
            switch load.flags {
            case 0: return "A steady session is a good call."
            case 1: return "Keep it light today."
            default: return "Keep it easy."
            }
        case .low:
            return load.flags == 0 ? "Keep it to mobility or rest." : "Rest today."
        }
    }

    static func hero(score: Double?, band: RecoveryBand?, facts: TodayFacts?,
                     context: TodayCopyContext = .current) -> Hero {
        guard let score, let band else {
            // The page is already titled "Plans": the sentence says what is
            // missing instead of starting with the title's word again.
            return Hero(sentence: "No reading yet today.", lead: "Guidance follows your recovery.",
                        rest: "It appears here once today’s reading arrives.")
        }
        let load = load(facts)
        let lead = "\(band.ruleLabel) recovery."
        var reasons = reasonText(facts, load: load, context: context)
        if reasons == nil {
            reasons = TodayCopy.comparison(score: score, average: facts?.recoveryAverage, context: context)
                .map { "Today’s \(context.number(score.rounded()))% is \($0.lowercasedFirst)" }
        }
        return Hero(sentence: sentence(band: band, load: load), lead: lead, rest: reasons)
    }

    /// "Sunday was your hardest day since Mar 9 and you slept 6.1 of a needed
    /// 8.4 hours." Nil when neither weighs on today.
    static func reasonText(_ facts: TodayFacts?, load: Load, context: TodayCopyContext = .current) -> String? {
        guard let facts else { return nil }
        var clauses: [String] = []
        if load.strain == .heavy {
            let day = facts.strainDay.map(context.weekday) ?? "Yesterday"
            switch facts.hardest {
            case .record: clauses.append("\(day) was your hardest day on record")
            case .since(let date):
                let sameYear = context.calendar.component(.year, from: date)
                    == context.calendar.component(.year, from: facts.strainDay ?? date)
                let since = sameYear ? context.monthDay(date) : context.monthDayYear(date)
                clauses.append("\(day) was your hardest day since \(since)")
            case .unknown:
                if let strain = facts.strain {
                    clauses.append("\(day)’s strain was \(context.number(strain, fractionDigits: 1...1))")
                }
            }
        }
        if load.sleep == .short, let hours = facts.sleepHours {
            let slept = context.number(hours, fractionDigits: 0...1)
            if let need = facts.sleepNeedHours {
                clauses.append("you slept \(slept) of a needed \(context.number(need, fractionDigits: 0...1)) hours")
            } else {
                clauses.append("you slept \(slept) hours")
            }
        }
        guard !clauses.isEmpty else { return nil }
        let joined = clauses.joined(separator: " and ")
        return joined.prefix(1).uppercased() + joined.dropFirst() + "."
    }
}

private extension String {
    /// The sentence with its first letter lowercased, to follow "Today's 52% is".
    var lowercasedFirst: String { prefix(1).lowercased() + dropFirst() }
}

// MARK: - What a plan would build on

/// The part of `GET /api/ios/activity` the empty Plans screen reads: last
/// week's running, the longest run, and the weekly build.
struct PlanBuildContext: Decodable, Equatable {
    var weeks: [Week]
    var runDistanceByWeek: [RunWeek]
    var records: Records

    struct Week: Decodable, Equatable {
        var start: String
        var isCurrent: Bool
        var totals: Totals
        struct Totals: Decodable, Equatable {
            var runDistanceM: Double
            enum CodingKeys: String, CodingKey { case runDistanceM = "run_distance_m" }
        }
        enum CodingKeys: String, CodingKey { case start, totals; case isCurrent = "is_current" }
    }

    struct RunWeek: Decodable, Equatable {
        var start: String
        var distanceM: Double
        enum CodingKeys: String, CodingKey { case start; case distanceM = "distance_m" }
    }

    struct Records: Decodable, Equatable {
        var longestRun: LongestRun?
        var biggestRunWeek: BiggestWeek?
        struct LongestRun: Decodable, Equatable {
            var date: String
            var distanceM: Double
            enum CodingKeys: String, CodingKey { case date; case distanceM = "distance_m" }
        }
        struct BiggestWeek: Decodable, Equatable {
            var start: String
            var distanceM: Double
            enum CodingKeys: String, CodingKey { case start; case distanceM = "distance_m" }
        }
        enum CodingKeys: String, CodingKey {
            case longestRun = "longest_run"
            case biggestRunWeek = "biggest_run_week"
        }
    }

    enum CodingKeys: String, CodingKey {
        case weeks, records
        case runDistanceByWeek = "run_distance_by_week"
    }
}

enum PlansBuildOn {
    /// Metres in a half marathon.
    static let halfMarathonM = 21_097.5

    /// Up to three rows of evidence for a plan: last week's running, the
    /// longest run, and the weekly build. A row without data is left out.
    static func rows(_ context: PlanBuildContext, miles: Bool, locale: Locale = .current,
                     calendar: Calendar = .current) -> [TodayCopy.Row] {
        var rows: [TodayCopy.Row] = []
        let copy = TodayCopyContext(locale: locale, calendar: calendar)
        func distance(_ meters: Double) -> Double { miles ? meters / 1609.344 : meters / 1000 }
        func text(_ meters: Double) -> String { copy.number(distance(meters), fractionDigits: 0...1) }
        // A week's total reads to one decimal and a single run to two, as on
        // Activity and Year, so the same run is the same figure on every page.
        func weekText(_ meters: Double) -> String { copy.number(distance(meters), fractionDigits: 1...1) }
        func runText(_ meters: Double) -> String { copy.number(distance(meters), fractionDigits: 2...2) }
        let unit = miles ? "mi" : "km"
        let finished = context.weeks.filter { !$0.isCurrent }

        if let last = finished.first, last.totals.runDistanceM > 0 {
            let isBest = context.records.biggestRunWeek.map {
                $0.start == last.start && $0.distanceM == last.totals.runDistanceM
            } ?? false
            rows.append(TodayCopy.Row(
                id: "last-week", figure: .value(weekText(last.totals.runDistanceM), unit: unit),
                label: "Running last week", note: isBest ? "Biggest running week this year" : nil))
        }
        if let longest = context.records.longestRun, longest.distanceM > 0 {
            var note = [monthDay(longest.date, locale: locale, calendar: calendar)].compactMap { $0 }
            let short = halfMarathonM - longest.distanceM
            if short > 0 { note.append("\(text(short)) \(unit) short of a half") }
            rows.append(TodayCopy.Row(
                id: "longest", figure: .value(runText(longest.distanceM), unit: unit),
                label: "Longest run yet", note: note.isEmpty ? nil : note.joined(separator: ", ")))
        }
        let build = buildWeeks(context)
        if build.count >= 2 {
            let rising = zip(build, build.dropFirst()).allSatisfy { $0 <= $1 }
            rows.append(TodayCopy.Row(
                id: "build", figure: .value("\(build.count)", unit: "weeks"),
                label: rising ? "Building" : "Weekly running",
                note: buildNote(build, rising: rising, unit: unit, text: text)))
        }
        return rows
    }

    /// The weekly build as a sentence rather than a list of figures: "From 10
    /// up to 25 mi a week" when every week grew, else the range the weeks kept
    /// to, "Between 4.1 and 41.3 mi a week".
    static func buildNote(_ build: [Double], rising: Bool, unit: String, text: (Double) -> String) -> String? {
        guard let first = build.first, let last = build.last, let low = build.min(), let high = build.max() else { return nil }
        if text(low) == text(high) { return "\(text(high)) \(unit) every week" }
        if rising { return "From \(text(first)) up to \(text(last)) \(unit) a week" }
        return "Between \(text(low)) and \(text(high)) \(unit) a week"
    }

    /// The last five finished weeks of running, oldest first, from the first
    /// week that had any running; empty without at least one run.
    static func buildWeeks(_ context: PlanBuildContext, limit: Int = 5) -> [Double] {
        let currentStart = context.weeks.first(where: \.isCurrent)?.start
        let finished = context.runDistanceByWeek.filter { $0.start != currentStart }
        let window = Array(finished.suffix(limit)).map(\.distanceM)
        guard let first = window.firstIndex(where: { $0 > 0 }) else { return [] }
        return Array(window[first...])
    }

    private static func monthDay(_ key: String, locale: Locale, calendar: Calendar) -> String? {
        guard let date = ChartDate.parse(String(key.prefix(10))) else { return nil }
        return TodayCopyContext(locale: locale, calendar: calendar).monthDay(date)
    }
}

// MARK: - A session's exercises

/// A scheme such as "5x5 @ 80%" or "30 min" split into the figure for the
/// margin and what remains for the note. A scheme that doesn't start with a
/// short figure ("Until the heart rate settles") has none and wraps to the note.
enum PlanScheme {
    struct Parts: Equatable {
        var figure: String?
        var unit: String?
        /// What follows the figure; joins the exercise's own note.
        var rest: String?
    }

    /// The widest a figure may be and still fit the margin column.
    static let maxFigureLength = 8

    static func split(_ scheme: String) -> Parts {
        let trimmed = scheme.trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = #"^(\d+(?:[-–]\d+)?\s*[x×]\s*\d+(?:[-–]\d+)?|\d+(?:\.\d+)?(?:[-–]\d+(?:\.\d+)?)?)\s*(/\w+|min|mins|minutes|sec|secs|s|reps|rep|mi|km|m)?(?=$|[\s,;@(])(.*)$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
              let figureRange = Range(match.range(at: 1), in: trimmed) else {
            return Parts(figure: nil, unit: nil, rest: trimmed.isEmpty ? nil : trimmed)
        }
        let compact = trimmed[figureRange].replacingOccurrences(of: " ", with: "")
        guard compact.count <= maxFigureLength else {
            return Parts(figure: nil, unit: nil, rest: trimmed)
        }
        // "5x5" reads "5 × 5".
        let figure = compact.replacingOccurrences(of: "x", with: " × ").replacingOccurrences(of: "×", with: " × ")
            .replacingOccurrences(of: "  ", with: " ")
        func group(_ index: Int) -> String? {
            Range(match.range(at: index), in: trimmed).map { String(trimmed[$0]) }
        }
        var unit = group(2)?.trimmingCharacters(in: .whitespaces)
        var rest = group(3)?.trimmingCharacters(in: CharacterSet(charactersIn: " ,;"))
        // "3x12/leg": the unit would run into the label, so it reads in the note ("per leg").
        if let u = unit, u.hasPrefix("/") {
            let per = "per \(u.dropFirst())"
            rest = rest.flatMap { $0.isEmpty ? nil : $0 }.map { "\(per), \($0)" } ?? per
            unit = nil
        }
        return Parts(figure: figure, unit: unit?.isEmpty == false ? unit : nil, rest: rest?.isEmpty == false ? rest : nil)
    }

    /// The margin row for one exercise: the scheme as the figure, the name as
    /// the label, and anything that did not fit the margin as the note.
    static func row(_ exercise: WorkoutPlan.Exercise) -> (figure: MarginRow.Figure, label: String, note: String?) {
        let parts = split(exercise.scheme)
        // "Per leg · Slow on the way down": each part starts a line of its
        // own thought, so each starts with a capital. Joined with a period
        // they read "easy. Talking pace", a note that began in lowercase.
        let note = [parts.rest, exercise.note.flatMap { $0.isEmpty ? nil : $0 }].compactMap { $0 }
            .map(sentenceStart).joined(separator: " · ")
        return (parts.figure.map { .value($0, unit: parts.unit) } ?? .value(""), exercise.name, note.isEmpty ? nil : note)
    }

    /// `text` with its first letter capitalised and nothing else touched.
    static func sentenceStart(_ text: String) -> String {
        text.prefix(1).uppercased() + text.dropFirst()
    }

    /// `text` as it reads after a comma: "Aerobic base" becomes "aerobic
    /// base", while a first word with capitals of its own ("HIIT", "VO2")
    /// is left alone.
    static func midSentence(_ text: String) -> String {
        let first = text.prefix { !$0.isWhitespace }
        guard !first.dropFirst().contains(where: { $0.isUppercase || $0.isNumber }) else { return text }
        return text.prefix(1).lowercased() + text.dropFirst()
    }
}
