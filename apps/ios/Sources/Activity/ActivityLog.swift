import Foundation

/// A calendar date as the backend writes it ("2026-12-07"), with no time zone.
/// Names come from a fixed Gregorian calendar at noon UTC, so a date reads the
/// same on every device and in every zone.
struct CalendarDay: Equatable, Hashable, Comparable {
    let year: Int
    let month: Int
    let day: Int

    init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    init?(key: String) {
        let parts = key.prefix(10).split(separator: "-")
        guard parts.count == 3, let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]),
              (1...12).contains(m), (1...31).contains(d) else { return nil }
        self.init(year: y, month: m, day: d)
    }

    static func < (a: CalendarDay, b: CalendarDay) -> Bool {
        (a.year, a.month, a.day) < (b.year, b.month, b.day)
    }

    private static let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    var date: Date {
        Self.calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12)) ?? Date(timeIntervalSince1970: 0)
    }

    var key: String { String(format: "%04d-%02d-%02d", year, month, day) }

    /// 1 for Monday ... 7 for Sunday.
    var isoWeekday: Int {
        let w = Self.calendar.component(.weekday, from: date) // 1 = Sunday
        return w == 1 ? 7 : w - 1
    }

    func adding(days: Int) -> CalendarDay {
        let moved = Self.calendar.date(byAdding: .day, value: days, to: date) ?? date
        let c = Self.calendar.dateComponents([.year, .month, .day], from: moved)
        return CalendarDay(year: c.year ?? year, month: c.month ?? month, day: c.day ?? day)
    }

    /// The Monday of this day's calendar week.
    var weekStart: CalendarDay { adding(days: -(isoWeekday - 1)) }

    func format(_ template: String, locale: Locale) -> String {
        let f = DateFormatter()
        f.locale = locale
        f.calendar = Self.calendar
        f.timeZone = Self.calendar.timeZone
        f.setLocalizedDateFormatFromTemplate(template)
        return f.string(from: date)
    }

    func weekdayShort(_ locale: Locale) -> String { format("EEE", locale: locale) }
    func weekdayLong(_ locale: Locale) -> String { format("EEEE", locale: locale) }
    func monthDay(_ locale: Locale) -> String { format("MMMd", locale: locale) }
    func monthDayLong(_ locale: Locale) -> String { format("MMMMd", locale: locale) }
    func weekdayMonthDay(_ locale: Locale) -> String { format("EEEEMMMMd", locale: locale) }
    func dayNumber(_ locale: Locale) -> String { format("d", locale: locale) }

    /// "November 23 to 29", or "November 30 to December 6" across a month;
    /// `abbreviated` gives "Nov 23 to 29" and "Nov 30 to Dec 6", for a note
    /// that must stay on one line.
    static func weekRange(start: CalendarDay, end: CalendarDay, locale: Locale, abbreviated: Bool = false) -> String {
        let first = abbreviated ? start.monthDay(locale) : start.monthDayLong(locale)
        if start.month == end.month && start.year == end.year {
            return "\(first) to \(end.dayNumber(locale))"
        }
        return "\(first) to \(abbreviated ? end.monthDay(locale) : end.monthDayLong(locale))"
    }
}

/// What the Activity log is filtered to: the lens words under the title.
enum ActivityLens: CaseIterable, Hashable {
    case all, runs, walks, other

    var title: String {
        switch self {
        case .all: return "All sessions"
        case .runs: return "Runs"
        case .walks: return "Walks"
        case .other: return "Other"
        }
    }

    func includes(_ sport: ActivitySport) -> Bool {
        switch self {
        case .all: return true
        case .runs: return sport == .run
        case .walks: return sport == .walk
        case .other: return sport == .other
        }
    }
}

enum ActivitySport: Equatable {
    case run, walk, other

    init(_ raw: String?) {
        let s = (raw ?? "").lowercased()
        if s.contains("run") { self = .run }
        else if s.contains("walk") { self = .walk }
        else { self = .other }
    }
}

/// The Activity log as plain text and numbers: the hero, the rows of the
/// hero week, the week headings of history and the landform's data. Built by
/// `ActivityLogBuilder`; the view only lays it out.
struct ActivityLogModel: Equatable {
    struct Hero: Equatable {
        var figure: String
        var unit: String?
        /// The first clause, semibold.
        var lead: String
        var rest: String?
        var quiet: String?
    }

    struct Row: Equatable, Identifiable {
        enum Kind: Equatable { case run, other, quiet }
        var id: String
        /// The session's own number, in the margin: its distance when it has
        /// one ("5.20" in `figureUnit` "mi"), else its duration ("1.2" "h").
        /// Nil on rows that are not sessions.
        var figure: String?
        var figureUnit: String?
        /// The calendar day the row belongs to ("2026-12-06"), so a day's rows
        /// are kept together when a page is split into columns.
        var day: String?
        /// The sport ("Run", "Soccer", "Two walks").
        var label: String
        /// Set in `ink2`, after `label`, in running's colour ("Longest run yet").
        var labelSuffix: String?
        var note: String?
        var kind: Kind
        /// Strain 10 and up: the label is bold.
        var hard: Bool
        /// The session a tap opens; nil for rows that are not sessions.
        var openId: String?
        /// A run row's label takes running's colour. The Runs lens turns it
        /// off: there every row is a run, so only "Longest run yet" is coloured.
        var accentsLabel = true
    }

    struct Heading: Equatable {
        var title: String
        /// Semibold clause, then plain words, then a quiet line.
        var lead: String?
        var rest: String?
        var quiet: String?
        /// The heading mentions the week's recovery, so tapping it opens Recovery history.
        var opensRecovery = false
    }

    struct Week: Equatable, Identifiable {
        var id: String
        var heading: Heading
        var rows: [Row]
    }

    struct Landform: Equatable {
        var samples: [LandformShape.Sample]
        var days: Int
        var average: Double?
        var averageLabel: String?
        var startLabel: String
        var endLabel: String
        /// What a finger on the ground reads, week by week.
        var readings = LandformReadings(days: 0, readings: [])
        /// The newest week is still in progress: the ridge ramps to it.
        var partialLast = false
    }

    var hero: Hero
    var heroRows: [Row]
    var history: [Week]
    var landform: Landform?
    /// True when the hero is last week because this one has nothing yet.
    var heroIsPastWeek: Bool
}

enum ActivityLogBuilder {
    struct Context {
        var units: ActivityUnits
        var locale: Locale = Locale(identifier: "en_US")
    }

    /// Hard sessions: strain 10 and up.
    static let hardStrain = 10.0

    // MARK: Build

    /// - Parameters:
    ///   - weeks: every page loaded so far, newest first.
    ///   - runDistanceByWeek: the server's 12-week series, oldest first.
    static func build(weeks: [ActivityPayload.Week], runDistanceByWeek: [ActivityPayload.WeekDistance],
                      records: ActivityPayload.Records, year: ActivityPayload.Year, today: String,
                      lens: ActivityLens, context: Context) -> ActivityLogModel {
        let locale = context.locale
        let todayDay = CalendarDay(key: today) ?? CalendarDay(year: 1970, month: 1, day: 1)

        // The hero is this week, or last week when this one has nothing yet.
        let newest = weeks.first
        let heroIndex: Int = {
            guard let newest, newest.sessions.isEmpty, weeks.count > 1 else { return 0 }
            return 1
        }()
        let hero = weeks.indices.contains(heroIndex) ? weeks[heroIndex] : nil
        let heroIsCurrent = hero?.start == todayDay.weekStart.key
        let when = whenPhrase(weekStart: hero?.start, today: todayDay, locale: locale)

        let sessions = (hero?.sessions ?? []).filter { lens.includes(ActivitySport($0.sport)) }
        let heroModel = heroText(week: hero, sessions: sessions, lens: lens, isCurrent: heroIsCurrent, when: when,
                                 records: records, year: year, today: todayDay, context: context)

        var rows = rowsFor(sessions: sessions, records: records, lens: lens, context: context, week: hero)
        if heroIndex == 1, lens == .all {
            rows.insert(.init(id: "nothing-yet", figure: nil, figureUnit: nil, day: nil, label: "Nothing yet this week",
                              note: nil, kind: .quiet, hard: false, openId: nil), at: 0)
        } else if hero != nil, sessions.isEmpty {
            rows.append(.init(id: "empty", figure: nil, figureUnit: nil, day: nil,
                              label: heroIsCurrent ? "Nothing yet this week" : "Nothing this week", note: nil,
                              kind: .quiet, hard: false, openId: nil))
        }

        let past = weeks.enumerated().filter { $0.offset > heroIndex }.map(\.element)
        let history: [ActivityLogModel.Week] = past.compactMap { week in
            let filtered = week.sessions.filter { lens.includes(ActivitySport($0.sport)) }
            if lens != .all, filtered.isEmpty { return nil }
            var rows = rowsFor(sessions: filtered, records: records, lens: lens, context: context, week: week)
            if filtered.isEmpty {
                rows = [.init(id: "empty-\(week.start)", figure: nil, figureUnit: nil, day: nil, label: "No sessions",
                              note: nil, kind: .quiet, hard: false, openId: nil)]
            }
            var heading = weekHeading(week, filtered: filtered, lens: lens, context: context)
            heading.opensRecovery = week.recoveryAvg != nil && heading.quiet?.contains("Recovery averaged") == true
            return .init(id: week.start, heading: heading, rows: rows)
        }

        return ActivityLogModel(
            hero: heroModel, heroRows: rows, history: history,
            landform: lens == .all || lens == .runs
                ? landform(series: runDistanceByWeek, records: records, heroStart: hero?.start,
                           heroIsCurrent: heroIsCurrent, currentStart: todayDay.weekStart.key, context: context)
                : nil,
            heroIsPastWeek: heroIndex == 1)
    }

    // MARK: Hero

    /// "this week", "last week", or "the week of November 23".
    static func whenPhrase(weekStart: String?, today: CalendarDay, locale: Locale) -> String {
        guard let weekStart, let start = CalendarDay(key: weekStart) else { return "this week" }
        if start == today.weekStart { return "this week" }
        if start == today.weekStart.adding(days: -7) { return "last week" }
        return "the week of \(start.monthDayLong(locale))"
    }

    static func heroText(week: ActivityPayload.Week?, sessions: [ActivityPayload.Session], lens: ActivityLens,
                         isCurrent: Bool, when: String, records: ActivityPayload.Records,
                         year: ActivityPayload.Year, today: CalendarDay, context: Context) -> ActivityLogModel.Hero {
        let units = context.units
        guard let week else {
            return .init(figure: "0", unit: "min", lead: "Nothing logged yet.", rest: nil, quiet: nil)
        }
        let runs = sessions.filter { ActivitySport($0.sport) == .run }
        let runMeters = lens == .all ? week.totals.runDistanceM : runs.reduce(0) { $0 + ($1.distanceM ?? 0) }
        let duration = lens == .all ? week.totals.durationSec : sessions.reduce(0) { $0 + $1.durationSec }
        let count = lens == .all ? week.totals.sessions : sessions.count
        let showsRun = lens == .runs || (lens == .all && runMeters > 0)
        let isRecord = records.biggestRunWeek?.start == week.start && runMeters > 0
        let soFar = isCurrent ? " so far" : ""

        if showsRun {
            var rest: String?
            let runsPhrase = "\(ActivityWords.capitalizedNumber(runs.count)) \(runs.count == 1 ? "run" : "runs")"
            if isRecord {
                let record = isCurrent && runs.first?.date == today.key
                    ? "Today\u{2019}s \(units.distanceWithUnit(meters: runs.first?.distanceM ?? runMeters)) made it your biggest running week this year."
                    : "Your biggest running week this year."
                rest = lens == .runs && !record.hasPrefix("Today")
                    ? "\(runsPhrase), and your biggest running week this year." : record
            } else if lens == .runs {
                rest = runs.isEmpty ? nil : "\(runsPhrase)."
            }
            let quiet: String
            if lens == .runs {
                let yearRuns = year.sports.filter { ActivitySport($0.sport) == .run }.reduce(0) { $0 + $1.sessions }
                quiet = yearRuns > 0
                    ? "\(units.distanceWithUnit(meters: year.runDistanceM, fractionDigits: 1)) in \(yearRuns) \(yearRuns == 1 ? "run" : "runs") so far in \(year.year)."
                    : "No runs yet in \(year.year)."
            } else {
                quiet = totalsSentence(count: count, duration: duration, soFar: soFar, recovery: week.recoveryAvg)
            }
            return .init(figure: units.distanceText(meters: runMeters, fractionDigits: 1), unit: units.distanceLabel,
                         lead: "Run \(when).", rest: rest, quiet: quiet)
        }

        let lead: String
        switch lens {
        case .walks: lead = "Walking \(when)."
        case .other: lead = "Other training \(when)."
        default: lead = "Training \(when)."
        }
        let (figure, unit) = durationFigure(duration)
        let quiet: String? = sessions.isEmpty
            ? nil
            : totalsSentence(count: count, duration: duration, soFar: soFar, recovery: lens == .all ? week.recoveryAvg : nil,
                             noun: lens == .walks ? ("walk", "walks") : nil)
        return .init(figure: figure, unit: unit, lead: lead, rest: nil, quiet: quiet)
    }

    /// "Five sessions in 6 h 34 min so far. Recovery averaged 67%."
    static func totalsSentence(count: Int, duration: Double, soFar: String, recovery: Double?,
                               noun: (String, String)? = nil) -> String {
        let (one, many) = noun ?? ("session", "sessions")
        var text = "\(ActivityWords.capitalizedNumber(count)) \(count == 1 ? one : many) in \(ActivityWords.duration(seconds: duration))\(soFar)."
        if let recovery { text += " Recovery averaged \(Int(recovery.rounded()))%." }
        return text
    }

    /// A duration as a hero figure: "6.6 h", or "38 min" under an hour.
    static func durationFigure(_ seconds: Double) -> (String, String) {
        if seconds < 3600 { return (String(Int((seconds / 60).rounded())), "min") }
        return (String(format: "%.1f", seconds / 3600), "h")
    }

    // MARK: Week headings

    static func weekHeading(_ week: ActivityPayload.Week, filtered: [ActivityPayload.Session], lens: ActivityLens,
                            context: Context) -> ActivityLogModel.Heading {
        let locale = context.locale
        let units = context.units
        let title = (CalendarDay(key: week.start).flatMap { s in
            CalendarDay(key: week.end).map { CalendarDay.weekRange(start: s, end: $0, locale: locale) }
        }) ?? week.start
        let count = lens == .all ? week.totals.sessions : filtered.count
        let duration = lens == .all ? week.totals.durationSec : filtered.reduce(0) { $0 + $1.durationSec }
        let runMeters = lens == .all ? week.totals.runDistanceM : filtered.reduce(0) { $0 + ($1.distanceM ?? 0) }

        var vitals: [String] = []
        if let r = week.recoveryAvg { vitals.append("Recovery averaged \(Int(r.rounded()))%") }
        if let s = week.sleepAvgHours { vitals.append("sleep \(String(format: "%.1f", s)) h") }
        let quietVitals = vitals.isEmpty ? nil : vitals.joined(separator: ", ") + "."

        switch lens {
        case .runs:
            let n = filtered.count
            return .init(title: title, lead: nil, rest: nil,
                         quiet: "\(units.distanceWithUnit(meters: runMeters, fractionDigits: 1)) in \(ActivityWords.number(n)) \(n == 1 ? "run" : "runs")")
        case .walks:
            return .init(title: title,
                         lead: "\(ActivityWords.capitalizedNumber(count)) \(count == 1 ? "walk" : "walks") in \(ActivityWords.duration(seconds: duration)).",
                         rest: nil, quiet: nil)
        case .other:
            return .init(title: title,
                         lead: "\(ActivityWords.capitalizedNumber(count)) \(count == 1 ? "session" : "sessions") in \(ActivityWords.duration(seconds: duration)).",
                         rest: nil, quiet: nil)
        case .all:
            if count == 0 { return .init(title: title, lead: nil, rest: nil, quiet: quietVitals) }
            let sessionsText = "\(ActivityWords.capitalizedNumber(count)) \(count == 1 ? "session" : "sessions") in \(ActivityWords.duration(seconds: duration))"
            if runMeters > 0 {
                return .init(title: title, lead: sessionsText + ",",
                             rest: " \(units.distanceWithUnit(meters: runMeters, fractionDigits: 1)) of running.",
                             quiet: quietVitals)
            }
            return .init(title: title, lead: sessionsText + ".", rest: nil, quiet: quietVitals)
        }
    }

    // MARK: Rows

    /// One row per sport per day, each with its own number in the margin and
    /// its day at the start of the note. `sessions` arrive newest first, and so
    /// do the rows. `week` is the span the rows sit under: a day inside it is
    /// named by its weekday ("Sunday"); one outside it needs the date too.
    static func rowsFor(sessions: [ActivityPayload.Session], records: ActivityPayload.Records, lens: ActivityLens,
                        context: Context, week: ActivityPayload.Week? = nil) -> [ActivityLogModel.Row] {
        var order: [String] = []
        var byDay: [String: [ActivityPayload.Session]] = [:]
        for session in sessions {
            if byDay[session.date] == nil { order.append(session.date) }
            byDay[session.date, default: []].append(session)
        }
        let span = week.flatMap { w in CalendarDay(key: w.start).flatMap { s in CalendarDay(key: w.end).map { (s, $0) } } }
        var rows: [ActivityLogModel.Row] = []
        for dayKey in order {
            let day = CalendarDay(key: dayKey)
            let dayName = day.map { dayName($0, span: span, locale: context.locale) }
            for group in collapse(byDay[dayKey] ?? []) {
                var row = row(for: group, records: records, lens: lens, units: context.units)
                row.day = dayKey
                if let dayName { row.note = [dayName, row.note].compactMap { $0 }.joined(separator: ", ") }
                rows.append(row)
            }
        }
        return rows
    }

    /// "Sunday" inside the week the rows sit under; "Sun, Dec 6" outside it,
    /// where the weekday alone could be any of several days.
    static func dayName(_ day: CalendarDay, span: (CalendarDay, CalendarDay)?, locale: Locale) -> String {
        if let span, day < span.0 || day > span.1 {
            return "\(day.weekdayShort(locale)), \(day.monthDay(locale))"
        }
        return day.weekdayLong(locale)
    }

    /// Several sessions of one sport on one day become one group, in order of
    /// first appearance.
    static func collapse(_ day: [ActivityPayload.Session]) -> [[ActivityPayload.Session]] {
        var order: [String] = []
        var groups: [String: [ActivityPayload.Session]] = [:]
        for session in day {
            let key = session.sport.lowercased()
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(session)
        }
        return order.compactMap { groups[$0] }
    }

    static func row(for group: [ActivityPayload.Session], records: ActivityPayload.Records, lens: ActivityLens,
                    units: ActivityUnits) -> ActivityLogModel.Row {
        let first = group[0]
        let sport = ActivitySport(first.sport)
        let duration = group.reduce(0) { $0 + $1.durationSec }
        let meters = group.compactMap(\.distanceM).reduce(0, +)
        let maxStrain = group.compactMap(\.strain).max()
        let hard = (maxStrain ?? 0) >= hardStrain

        var noteParts = [ActivityWords.duration(seconds: duration)]
        if let maxStrain {
            noteParts.append(group.count > 1 ? "strain up to \(String(format: "%.1f", maxStrain))" : "strain \(String(format: "%.1f", maxStrain))")
        }
        let name = sport == .walk ? "Walk" : TrendsFormat.sport(first.sport)
        let isLongest = group.count == 1 && records.longestRun?.workoutId == first.id
        // The longest session of the group opens, so "Two runs" lands on the main one.
        let opens = group.max { ($0.distanceM ?? 0, $0.durationSec) < ($1.distanceM ?? 0, $1.durationSec) } ?? first

        // The margin holds the session's own number: its distance, else its time.
        let figure: String
        let figureUnit: String
        if meters > 0 {
            figure = units.distanceText(meters: meters)
            figureUnit = units.distanceLabel
        } else {
            (figure, figureUnit) = durationFigure(duration)
        }

        let label: String
        if sport == .run {
            label = group.count > 1 ? "\(ActivityWords.capitalizedNumber(group.count)) runs" : "Run"
        } else {
            label = group.count > 1 ? "\(ActivityWords.capitalizedNumber(group.count)) \(plural(name, sport: sport))" : name
        }
        return .init(id: opens.id + (group.count > 1 ? "+\(group.count)" : ""), figure: figure, figureUnit: figureUnit, day: nil,
                     label: label, labelSuffix: isLongest ? "Longest run yet" : nil, note: noteParts.joined(separator: ", "),
                     kind: sport == .run ? .run : .other, hard: hard, openId: opens.id,
                     // In the Runs lens every row is a run, so only the suffix is coloured.
                     accentsLabel: lens != .runs)
    }

    private static func plural(_ name: String, sport: ActivitySport) -> String {
        let lower = name.lowercased()
        if sport == .walk { return "walks" }
        if lower.hasSuffix("s") { return lower }
        return lower + "s"
    }

    // MARK: Landform

    static func landform(series: [ActivityPayload.WeekDistance], records: ActivityPayload.Records,
                         heroStart: String?, heroIsCurrent: Bool, currentStart: String,
                         context: Context) -> ActivityLogModel.Landform? {
        var series = series
        // This week has nothing yet: the ridge ends at last week, not at zero.
        if !heroIsCurrent, series.last?.start == currentStart { series.removeLast() }
        guard series.count >= LandformShape.minimumSamples, series.contains(where: { $0.distanceM > 0 }),
              let first = series.first?.start, let start = CalendarDay(key: first) else { return nil }
        let samples = series.enumerated().map { LandformShape.Sample(day: $0.offset, value: $0.element.distanceM) }

        var average: Double?
        var label: String?
        if let record = records.biggestRunWeek {
            if record.start == heroStart, let previous = record.previousBestM {
                average = previous
                label = "Previous best \(context.units.distanceWithUnit(meters: previous, fractionDigits: 1))"
            } else if record.start != heroStart {
                average = record.distanceM
                label = "Best week \(context.units.distanceWithUnit(meters: record.distanceM, fractionDigits: 1))"
            }
        }
        let readings = LandformReadings(days: series.count, readings: series.enumerated().map { index, week in
            let weekStart = start.adding(days: 7 * index)
            return .init(unit: index, figure: context.units.distanceText(meters: week.distanceM, fractionDigits: 1),
                         unitText: context.units.distanceLabel,
                         title: CalendarDay.weekRange(start: weekStart, end: weekStart.adding(days: 6),
                                                      locale: context.locale, abbreviated: true))
        })
        return .init(samples: samples, days: series.count, average: average, averageLabel: label,
                     startLabel: start.monthDay(context.locale), endLabel: heroIsCurrent ? "This week" : "Last week",
                     readings: readings, partialLast: heroIsCurrent && series.last?.start == currentStart)
    }
}
