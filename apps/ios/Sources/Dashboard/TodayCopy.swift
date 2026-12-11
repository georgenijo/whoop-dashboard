import Foundation

/// Where the figures and sentences on Today come from. Pure: it takes plain
/// values and returns strings, so every state of the screen is testable. The
/// rule for every sentence is that it is true of the data it was built from:
/// a missing value is said to be missing, never shown as zero.
struct TodayFacts: Equatable {
    /// The recovery reading on show: today's, or the latest day's when today's hasn't arrived.
    var score: Double?
    /// The day that reading belongs to.
    var scoreDate: Date?
    /// True when `score` is not today's.
    var isFallback = false
    /// Mean recovery over the last 30 days; nil with fewer than 7 readings.
    var recoveryAverage: Double?

    var sleepHours: Double?
    var sleepNeedHours: Double?

    var hrv: Double?
    /// Change since yesterday, nil unless the comparison really is with yesterday.
    var hrvChange: Double?
    var hrvAverage: Double?

    var rhr: Double?
    var rhrChange: Double?
    var rhrAverage: Double?

    var strain: Double?
    /// The day `strain` belongs to (yesterday).
    var strainDay: Date?
    var hardest: Hardest = .unknown
    /// Whether the server sent the extended figures (`brief`). Without them
    /// the rows fall back to the older KPI tiles.
    var hasBrief = false

    var stepsToday: Double?
    var stepsYesterday: Double?

    /// Multiple devices is on: until Coach can calculate a recovery score for
    /// an Apple Watch or Garmin main device (it needs a few days of baseline)
    /// the hero leads with HRV or resting heart rate instead of an empty dash.
    var vitalsHero = false
    /// The sentence after the vital when there is no score yet; it names the
    /// device. Nil means the Apple Watch's.
    var vitalsNote: String?

    /// Shown under a recovery score Coach calculated itself, so nobody
    /// mistakes it for a Whoop score. Nil for a Whoop score.
    var scoreNote: String?

    /// Yesterday's workouts; nil when unknown (an older server).
    var yesterdayWorkouts: [Workout]?
    var yesterday: Date?

    enum Hardest: Equatable {
        case unknown
        /// The last earlier day at least as hard.
        case since(Date)
        /// Harder than every earlier day, with enough history to say so.
        case record
    }

    struct Workout: Equatable {
        var sport: String?
        var distanceM: Double?
        var durationSec: Double?
    }

    /// Set when the page shows a day before today: its figures are that day's
    /// own (the whole day's strain and steps, not "so far"), and it has no
    /// "today's reading hasn't arrived" state.
    var past: Past?

    struct Past: Equatable {
        var workoutCount: Int
        /// The day before that day, for the steps note ("1,445 Saturday").
        var previousSteps: Double?
        var previousDay: Date?
    }
}

/// How numbers and dates are written: locale, calendar and unit system, kept
/// out of the copy rules so tests can pin them.
struct TodayCopyContext {
    var locale: Locale = .current
    var calendar: Calendar = .current
    /// Distances in miles rather than kilometres.
    var usesMiles: Bool { locale.measurementSystem == .us }

    static let current = TodayCopyContext()

    func weekday(_ date: Date) -> String { format(date, "EEEE") }
    func monthDay(_ date: Date) -> String { format(date, "MMM d") }
    func monthDayYear(_ date: Date) -> String { format(date, "MMM d, yyyy") }
    func monthYear(_ date: Date) -> String { format(date, "MMM yyyy") }

    private func format(_ date: Date, _ pattern: String) -> String {
        let f = DateFormatter()
        f.locale = locale
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.setLocalizedDateFormatFromTemplate(pattern)
        return f.string(from: date)
    }

    func number(_ value: Double, fractionDigits: ClosedRange<Int> = 0...0) -> String {
        value.formatted(.number.precision(.fractionLength(fractionDigits)).locale(locale))
    }
}

enum TodayCopy {
    /// The hero: figure, caption and the quiet comparison line.
    struct Hero: Equatable {
        /// "52", or "—" when there is no reading.
        var figure: String
        /// The first clause, set semibold: the state.
        var lead: String
        /// What follows on the same paragraph (what drove it), if anything.
        var rest: String?
        /// The quiet second line, set in `ink2`.
        var quiet: String?
        /// Whether a reading is on show (the "%" sign and landform need one).
        var hasReading: Bool
        /// The unit set after the figure: "%" for a recovery score, "ms" or "bpm" for a vital.
        var unit = "%"
        /// Overrides the default accessibility label ("Recovery, 71 percent").
        var accessibilityLabel: String?
        /// The figure is a vital (HRV or resting heart rate), not a recovery score.
        var isVitals = false
        /// Where the score came from when it is not Whoop's, as a quiet line.
        var note: String?
    }

    /// A figure row.
    struct Row: Equatable, Identifiable {
        var id: String
        var figure: MarginRow.Figure
        var label: String
        var note: String?
    }

    /// A cell of the folded page's grid: a figure, its label and a short note.
    struct Cell: Equatable, Identifiable {
        var id: String
        var figure: MarginRow.Figure
        var label: String
        var note: String?

        /// "Sleep, 8.5 hours, Need 9.3 h": one spoken element. A dash is not spoken.
        var accessibilityLabel: String {
            var parts = [label]
            if figure.text != "—", figure.text != " " {
                let unit = figure.unit.map { Self.spokenUnits[$0] ?? $0 }
                parts.append([figure.text, unit].compactMap { $0 }.joined(separator: " "))
            }
            if let note { parts.append(note) }
            return parts.joined(separator: ", ")
        }

        private static let spokenUnits = ["h": "hours", "ms": "milliseconds", "bpm": "beats per minute",
                                          "mi": "miles", "km": "kilometers", "min": "minutes"]
    }

    // MARK: Hero

    /// `drivers: false` leaves out the sentence about what drove the reading
    /// (the folded page's figures say it) and sets the comparison short.
    static func hero(_ facts: TodayFacts, context: TodayCopyContext = .current, drivers withDrivers: Bool = true) -> Hero {
        guard let score = facts.score else {
            if facts.vitalsHero, let vitals = vitalsHero(facts, context: context) { return vitals }
            if facts.past != nil {
                return Hero(figure: "—", lead: "No reading.", rest: "No recovery was scored that morning.",
                            quiet: nil, hasReading: false)
            }
            return Hero(figure: "—", lead: "No reading yet.",
                        rest: "Recovery appears once Whoop has scored a night of sleep.",
                        quiet: nil, hasReading: false)
        }
        let band = RecoveryZone(score: score).bandName
        let figure = context.number(score.rounded())
        let quiet = comparison(score: score, average: facts.recoveryAverage, context: context, short: !withDrivers)
        if facts.isFallback {
            let whose = facts.scoreDate.map { "\(context.weekday($0))’s" } ?? "the latest day’s"
            return Hero(figure: figure, lead: "Today’s reading hasn’t arrived.",
                        rest: "This is \(whose): \(band.lowercased()) recovery.",
                        quiet: quiet, hasReading: true, note: facts.scoreNote)
        }
        return Hero(figure: figure, lead: "\(band) recovery.", rest: withDrivers ? drivers(facts, context: context) : nil,
                    quiet: quiet, hasReading: true, note: facts.scoreNote)
    }

    /// No recovery score, but HRV or resting heart rate exist (an Apple Watch
    /// or Garmin as the main device): show the vital as the figure.
    static func vitalsHero(_ facts: TodayFacts, context: TodayCopyContext = .current) -> Hero? {
        let hrv = facts.hrv.map { context.number($0.rounded()) }
        let rhr = facts.rhr.map { context.number($0.rounded()) }
        let note = facts.vitalsNote ?? "Coach’s recovery score appears after a few days of Apple Watch data."
        if let hrv {
            return Hero(figure: hrv, lead: "HRV \(hrv) ms.",
                        rest: rhr.map { "Resting heart rate \($0) bpm. \(note)" } ?? note,
                        quiet: nil, hasReading: true, unit: "ms",
                        accessibilityLabel: "Heart rate variability, \(hrv) milliseconds", isVitals: true)
        }
        if let rhr {
            return Hero(figure: rhr, lead: "Resting heart rate \(rhr) bpm.", rest: note,
                        quiet: nil, hasReading: true, unit: "bpm",
                        accessibilityLabel: "Resting heart rate, \(rhr) beats per minute", isVitals: true)
        }
        return nil
    }

    /// "9 below your 30-day average." Nil without a baseline to compare with.
    /// `short` is the form for a page whose ground names the average right below:
    /// "9 below your average."
    static func comparison(score: Double, average: Double?, context: TodayCopyContext = .current,
                           short: Bool = false) -> String? {
        guard let average else { return nil }
        let diff = Int(score.rounded() - average.rounded())
        if short {
            if diff == 0 { return "In line with your average." }
            return "\(context.number(Double(abs(diff)))) \(diff > 0 ? "above" : "below") your average."
        }
        if diff == 0 { return "In line with your 30-day average." }
        return "\(context.number(Double(abs(diff)))) \(diff > 0 ? "above" : "below") your 30-day average."
    }

    /// What drove the reading: yesterday's workouts, then the night's sleep.
    /// Nil when neither is known.
    static func drivers(_ facts: TodayFacts, context: TodayCopyContext = .current) -> String? {
        let day = facts.yesterday.map(context.weekday) ?? "yesterday"
        var workouts: String?
        if let sessions = facts.yesterdayWorkouts {
            workouts = sessions.isEmpty ? "No workouts on \(day)" : "\(workoutPhrase(sessions, context: context)) on \(day)"
        }
        let sleep = facts.sleepHours.map { "\(hoursText($0, context: context)) of sleep" }
        switch (workouts, sleep) {
        case let (w?, s?): return "\(w), then \(s)."
        case let (w?, nil): return "\(w)."
        case let (nil, s?): return "\(s.prefix(1).uppercased() + s.dropFirst())."
        case (nil, nil): return nil
        }
    }

    /// "Soccer and a 4.25-mile run": sessions by sport, in the order they happened.
    static func workoutPhrase(_ sessions: [TodayFacts.Workout], context: TodayCopyContext = .current) -> String {
        var order: [String] = []
        var grouped: [String: [TodayFacts.Workout]] = [:]
        for session in sessions {
            let key = TrendsFormat.sport(session.sport)
            if grouped[key] == nil { order.append(key) }
            grouped[key, default: []].append(session)
        }
        let phrases = order.map { sport -> String in
            let group = grouped[sport] ?? []
            let meters = group.compactMap(\.distanceM).reduce(0, +)
            let lower = sport.lowercased()
            if meters > 0 {
                let distance = distanceText(meters: meters, context: context)
                let noun = lower.contains("run") ? "run" : lower.contains("walk") ? "walk"
                    : (lower.contains("cycl") || lower.contains("bik")) ? "ride" : nil
                if group.count == 1 {
                    if let noun { return "a \(distance.adjective) \(noun)" }
                    return "\(sport) for \(distance.phrase)"
                }
                let plural = noun.map { "\($0)s" } ?? "\(lower) sessions"
                return "\(group.count) \(plural), \(distance.phrase)"
            }
            return group.count == 1 ? sport : "\(group.count) \(lower) sessions"
        }
        let joined: String
        switch phrases.count {
        case 0: joined = ""
        case 1: joined = phrases[0]
        default: joined = phrases.dropLast().joined(separator: ", ") + " and " + phrases[phrases.count - 1]
        }
        return joined.prefix(1).uppercased() + joined.dropFirst()
    }

    /// 4.25 miles, written as a phrase ("4.25 miles") and as an adjective ("4.25-mile").
    static func distanceText(meters: Double, context: TodayCopyContext = .current) -> (value: Double, phrase: String, adjective: String) {
        let value = context.usesMiles ? meters / 1609.344 : meters / 1000
        let text = context.number(value, fractionDigits: 0...2)
        let noun = context.usesMiles ? "mile" : "km"
        let plural = context.usesMiles ? (text == "1" ? "mile" : "miles") : "km"
        return (value, "\(text) \(plural)", "\(text)-\(noun)")
    }

    /// "6.1 hours": one decimal at most, "1 hour" for exactly one.
    static func hoursText(_ hours: Double, context: TodayCopyContext = .current) -> String {
        let text = context.number(hours, fractionDigits: 0...1)
        return text == "1" ? "1 hour" : "\(text) hours"
    }

    // MARK: Overnight rows

    static func sleepRow(_ facts: TodayFacts, context: TodayCopyContext = .current) -> Row {
        guard let hours = facts.sleepHours else {
            return Row(id: "sleep", figure: .value("—"), label: "Sleep", note: "Not recorded yet")
        }
        let note = facts.sleepNeedHours.map { "Against a need of \(context.number($0, fractionDigits: 1...1)) h" }
            ?? "Last night"
        return Row(id: "sleep", figure: .value(context.number(hours, fractionDigits: 1...1), unit: "h"),
                   label: "Sleep", note: note)
    }

    static func hrvRow(_ facts: TodayFacts, context: TodayCopyContext = .current) -> Row {
        vitalRow(id: "hrv", label: "Heart rate variability", unit: "ms", value: facts.hrv,
                 change: facts.hrvChange, average: facts.hrvAverage, context: context)
    }

    static func rhrRow(_ facts: TodayFacts, context: TodayCopyContext = .current) -> Row {
        vitalRow(id: "rhr", label: "Resting heart rate", unit: "bpm", value: facts.rhr,
                 change: facts.rhrChange, average: facts.rhrAverage, context: context)
    }

    private static func vitalRow(id: String, label: String, unit: String, value: Double?, change: Double?,
                                 average: Double?, context: TodayCopyContext) -> Row {
        guard let value else {
            return Row(id: id, figure: .value("—"), label: label, note: "No reading yet")
        }
        var sentences: [String] = []
        if let change {
            let amount = Int(abs(change).rounded())
            if change == 0 { sentences.append("Same as yesterday.") }
            else if amount == 0 { sentences.append("Barely changed.") }
            else { sentences.append("\(change > 0 ? "Up" : "Down") \(context.number(Double(amount))).") }
        }
        if let average { sentences.append("Your average is \(context.number(average.rounded())).") }
        return Row(id: id, figure: .value(context.number(value.rounded()), unit: unit), label: label,
                   note: sentences.isEmpty ? nil : sentences.joined(separator: " "))
    }

    // MARK: Day rows

    /// The strain of the day before, with a "Hardest day since …" note when that is true.
    static func strainRow(_ facts: TodayFacts, now: Date = Date(), context: TodayCopyContext = .current) -> Row {
        if let past = facts.past {
            return Row(id: "strain", figure: .value(facts.strain.map { context.number($0, fractionDigits: 1...1) } ?? "—"),
                       label: "Strain", note: facts.strain == nil ? "Not recorded" : workoutCount(past.workoutCount))
        }
        guard facts.hasBrief else {
            let figure = facts.strain.map { context.number($0, fractionDigits: 1...1) } ?? "—"
            return Row(id: "strain", figure: .value(figure), label: "Latest strain", note: nil)
        }
        let label = facts.strainDay.map { "Strain on \(context.weekday($0))" } ?? "Yesterday’s strain"
        guard let strain = facts.strain else {
            return Row(id: "strain", figure: .value("—"), label: label, note: "Not recorded")
        }
        return Row(id: "strain", figure: .value(context.number(strain, fractionDigits: 1...1)), label: label,
                   note: hardestNote(facts, now: now, context: context))
    }

    /// Only a day that stands out earns a note: yesterday's strain must have
    /// been unmatched for at least two weeks.
    static func hardestNote(_ facts: TodayFacts, now: Date = Date(), context: TodayCopyContext = .current,
                            short: Bool = false) -> String? {
        let hardest = short ? "Most" : "Hardest day"
        switch facts.hardest {
        case .unknown: return nil
        case .record: return "\(hardest) on record"
        case .since(let date):
            let days = context.calendar.dateComponents([.day], from: date, to: facts.strainDay ?? now).day ?? 0
            guard days >= 14 else { return nil }
            let sameYear = context.calendar.component(.year, from: date) == context.calendar.component(.year, from: now)
            // The short form stays one line in a narrow cell: month and year, not a full date.
            let when = sameYear ? context.monthDay(date) : (short ? context.monthYear(date) : context.monthDayYear(date))
            return "\(hardest) since \(when)"
        }
    }

    /// "No workouts", "1 workout", "2 workouts": a past day's strain note.
    static func workoutCount(_ count: Int) -> String {
        count == 0 ? "No workouts" : count == 1 ? "1 workout" : "\(count) workouts"
    }

    /// "1,445 Saturday": the day before's steps, and which day that was.
    static func previousStepsNote(_ past: TodayFacts.Past, context: TodayCopyContext = .current) -> String? {
        guard let steps = past.previousSteps else { return nil }
        let figure = context.number(steps)
        return past.previousDay.map { "\(figure) \(context.weekday($0))" } ?? figure
    }

    /// Review with Coach, on a past day: asks about that day.
    static func pastDayPrompt(_ day: CalendarDay, today: CalendarDay, locale: Locale = .current) -> String {
        "Review \(DayTitle.fullDate(day, today: today, locale: locale)) with me: my recovery, sleep, strain and workouts that day. What stands out?"
    }

    static func stepsRow(_ facts: TodayFacts, context: TodayCopyContext = .current) -> Row {
        if let past = facts.past {
            return Row(id: "steps", figure: .value(facts.stepsToday.map { context.number($0) } ?? "—"),
                       label: "Steps", note: previousStepsNote(past, context: context))
        }
        guard facts.hasBrief else {
            let figure = facts.stepsToday.map { context.number($0) } ?? "—"
            return Row(id: "steps", figure: .value(figure), label: "Steps", note: nil)
        }
        let figure = facts.stepsToday.map { context.number($0) } ?? "—"
        let note = facts.stepsYesterday.map { "\(context.number($0)) yesterday" }
        return Row(id: "steps", figure: .value(figure), label: "Steps so far today", note: note)
    }

    // MARK: Grid cells (the folded page)

    static func sleepCell(_ facts: TodayFacts, context: TodayCopyContext = .current) -> Cell {
        let figure = sleepRow(facts, context: context).figure
        guard facts.sleepHours != nil else { return Cell(id: "sleep", figure: .value("—"), label: "Sleep", note: "Not recorded") }
        let note = facts.sleepNeedHours.map { "Need \(context.number($0, fractionDigits: 1...1)) h" } ?? "Last night"
        return Cell(id: "sleep", figure: figure, label: "Sleep", note: note)
    }

    static func hrvCell(_ facts: TodayFacts, context: TodayCopyContext = .current) -> Cell {
        vitalCell(id: "hrv", label: "HRV", unit: "ms", value: facts.hrv, change: facts.hrvChange,
                  average: facts.hrvAverage, context: context)
    }

    static func rhrCell(_ facts: TodayFacts, context: TodayCopyContext = .current) -> Cell {
        vitalCell(id: "rhr", label: "Resting HR", unit: "bpm", value: facts.rhr, change: facts.rhrChange,
                  average: facts.rhrAverage, context: context)
    }

    private static func vitalCell(id: String, label: String, unit: String, value: Double?, change: Double?,
                                  average: Double?, context: TodayCopyContext) -> Cell {
        guard let value else { return Cell(id: id, figure: .value("—"), label: label, note: "No reading") }
        var note: String?
        if let change, abs(change).rounded() >= 1 {
            note = "\(change > 0 ? "Up" : "Down") \(context.number(abs(change).rounded()))"
        } else if let average {
            note = "Avg \(context.number(average.rounded()))"
        }
        return Cell(id: id, figure: .value(context.number(value.rounded()), unit: unit), label: label, note: note)
    }

    static func strainCell(_ facts: TodayFacts, now: Date = Date(), context: TodayCopyContext = .current) -> Cell {
        let figure = strainRow(facts, now: now, context: context).figure
        if facts.past != nil {
            let row = strainRow(facts, now: now, context: context)
            return Cell(id: "strain", figure: figure, label: "Strain", note: row.note)
        }
        guard facts.hasBrief else { return Cell(id: "strain", figure: figure, label: "Strain", note: nil) }
        guard facts.strain != nil else {
            return Cell(id: "strain", figure: .value("—"), label: "Strain",
                        note: facts.strainDay.map(context.weekday) ?? "Yesterday")
        }
        let note = hardestNote(facts, now: now, context: context, short: true)
            ?? facts.strainDay.map(context.weekday) ?? "Yesterday"
        return Cell(id: "strain", figure: figure, label: "Strain", note: note)
    }

    static func stepsCell(_ facts: TodayFacts, context: TodayCopyContext = .current) -> Cell {
        let row = stepsRow(facts, context: context)
        return Cell(id: "steps", figure: row.figure, label: "Steps", note: row.note)
    }

    // MARK: Workout rows

    static func workoutRow(_ workout: StrainPayload.TodayWorkout, context: TodayCopyContext = .current) -> (row: Row, hard: Bool) {
        var figure: MarginRow.Figure = .value("—")
        var parts: [String] = []
        if let time = TrendsFormat.timeOfDay(workout.startTimeIso) { parts.append(time) }
        if let meters = workout.distanceM, meters > 0 {
            let distance = distanceText(meters: meters, context: context)
            figure = .value(context.number(distance.value, fractionDigits: 0...2), unit: context.usesMiles ? "mi" : "km")
            if let d = workout.durationSec { parts.append(TrendsFormat.hoursMinutes(seconds: d)) }
        } else if let d = workout.durationSec, d > 0 {
            let minutes = d / 60
            figure = minutes < 100
                ? .value(context.number(minutes.rounded()), unit: "min")
                : .value(context.number(minutes / 60, fractionDigits: 0...1), unit: "h")
        }
        if let hr = workout.avgHr { parts.append("\(context.number(hr.rounded())) bpm") }
        let row = Row(id: workout.id, figure: figure, label: TrendsFormat.sport(workout.sport),
                      note: parts.isEmpty ? nil : parts.joined(separator: " · "))
        return (row, (workout.strain ?? 0) >= 10)
    }

    // MARK: Landform labels

    static func averageLabel(_ average: Double?, context: TodayCopyContext = .current) -> String? {
        average.map { "Average \(context.number($0.rounded()))" }
    }

    /// "Nov 8": the first day of the 30-day window ending `now`.
    static func landformStart(now: Date, context: TodayCopyContext = .current) -> String {
        let start = context.calendar.date(byAdding: .day, value: -29, to: now) ?? now
        return context.monthDay(start)
    }

    /// "Today", or the weekday of the latest reading when today's hasn't arrived.
    static func landformEnd(_ facts: TodayFacts, context: TodayCopyContext = .current) -> String {
        guard facts.isFallback, let date = facts.scoreDate else { return "Today" }
        return context.weekday(date)
    }
}

extension TodayFacts {
    /// Builds the facts from the dashboard payload.
    /// A `yyyy-MM-dd` day key as midnight in the calendar's own zone, so the
    /// day reads the same in every formatter that shares that calendar.
    private static func day(_ key: String, calendar: Calendar) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = calendar.timeZone
        f.dateFormat = "yyyy-MM-dd"
        return f.date(from: key)
    }

    init(payload: DashboardPayload, now: Date = Date(), calendar: Calendar = .current) {
        func tile(_ key: KPITile.Key) -> KPITile? { payload.kpi.first { $0.key == key } }
        /// A change only when the server compared with yesterday.
        func change(_ tile: KPITile?) -> Double? {
            guard let delta = tile?.delta, KPIDeltaText(delta).context == "vs yesterday" else { return nil }
            return TodayFormat.signedAmount(of: delta.label)
        }
        score = payload.recoveryHero.score
        scoreNote = payload.recoveryHero.scoreNote
        scoreDate = payload.dataDate.flatMap { Self.day($0, calendar: calendar) }
        isFallback = payload.isFallback
        recoveryAverage = RecoveryHeroView.thirtyDayAverage(payload.recoveryTrend, now: now, calendar: calendar)
        sleepHours = tile(.sleep)?.value
        hrv = payload.recoveryHero.hrvMs
        hrvChange = change(tile(.hrv))
        rhr = payload.recoveryHero.rhrBpm
        rhrChange = change(tile(.rhr))
        strain = tile(.strain)?.value
        stepsToday = tile(.steps)?.value

        guard let brief = payload.brief else { return }
        hasBrief = true
        sleepNeedHours = brief.sleepNeedHours
        hrvAverage = brief.hrvAvg30d
        rhrAverage = brief.rhrAvg30d
        stepsToday = brief.stepsToday
        if let y = brief.yesterday {
            yesterday = Self.day(y.date, calendar: calendar)
            strainDay = yesterday
            strain = y.strain
            stepsYesterday = y.steps
            yesterdayWorkouts = y.workouts.map { Workout(sport: $0.sport, distanceM: $0.distanceM, durationSec: $0.durationSec) }
            if y.hardestOnRecord { hardest = .record }
            else if let since = y.hardestSince.flatMap { Self.day($0, calendar: calendar) } { hardest = .since(since) }
        } else {
            strain = nil
        }
    }

    /// The facts for a day before today, from `GET /api/ios/day`: that
    /// morning's recovery against the 30 days ending then, the night before it,
    /// and the whole day's strain, steps and workouts. Never a fallback.
    init(day payload: DayPayload, calendar: Calendar = .current) {
        let date = Self.day(payload.date, calendar: calendar)
        /// A change only against the day before, and only when both days have a reading.
        func change(_ now: Double?, _ before: Double?) -> Double? {
            guard let now, let before else { return nil }
            return now - before
        }
        score = payload.recovery?.score
        scoreDate = date
        isFallback = false
        scoreNote = payload.recovery?.scoreNote
        recoveryAverage = payload.averages?.recovery30d
        sleepHours = payload.sleep?.hours
        sleepNeedHours = payload.sleep?.needHours
        hrv = payload.recovery?.hrvMs
        hrvChange = change(payload.recovery?.hrvMs, payload.previous?.hrvMs)
        hrvAverage = payload.averages?.hrv30d
        rhr = payload.recovery?.rhrBpm
        rhrChange = change(payload.recovery?.rhrBpm, payload.previous?.rhrBpm)
        rhrAverage = payload.averages?.rhr30d
        strain = payload.strain?.value
        strainDay = date
        if payload.strain?.hardestOnRecord == true { hardest = .record }
        else if let since = payload.strain?.hardestSince.flatMap({ Self.day($0, calendar: calendar) }) { hardest = .since(since) }
        hasBrief = true
        stepsToday = payload.steps
        past = Past(workoutCount: payload.workouts.count, previousSteps: payload.previous?.steps,
                    previousDay: payload.previous?.date.flatMap { Self.day($0, calendar: calendar) }
                        ?? date.flatMap { calendar.date(byAdding: .day, value: -1, to: $0) })
    }
}
