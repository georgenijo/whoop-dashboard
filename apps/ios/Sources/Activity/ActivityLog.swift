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
/// `steps` is not a session filter: it shows everyday walking, day by day,
/// from the step count (walks are rarely recorded as sessions).
enum ActivityLens: CaseIterable, Hashable {
    case all, runs, steps, other

    var title: String {
        switch self {
        case .all: return "All sessions"
        case .runs: return "Runs"
        case .steps: return "Steps"
        case .other: return "Other"
        }
    }

    /// Recorded walks fall under Other now that walking has its own lens.
    func includes(_ sport: ActivitySport) -> Bool {
        switch self {
        case .all: return true
        case .runs: return sport == .run
        case .steps: return false
        case .other: return sport != .run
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
    /// The week's figure and the short lines under it: "Last week", then a
    /// quiet "5 sessions · 6h 35m". What the page has to add is said here, in
    /// words, never as a tag or a row of its own: that the week is the
    /// biggest of the year, or, last of all, that this week has nothing yet.
    struct Hero: Equatable {
        var figure: String
        var unit: String?
        /// "Last week", "This week", "Week of Nov 23".
        var lead: String
        /// Plain words after the lead, on its line, about the hero's own
        /// week: "No runs yet."
        var rest: String?
        /// "5 sessions · 6h 35m", in `ink2`.
        var quiet: String?
        /// A quiet line: "Your biggest running week this year."
        var note: String?
        /// The last quiet line, about another week than the hero's: "Nothing
        /// yet this week." under last week's figure. It follows the counts,
        /// which are last week's: between the lead and the counts it read as
        /// if the counts were this week's.
        var after: String?

        /// The caption's first line as it reads: the lead closes with a
        /// period only when words follow it.
        var firstLine: String { rest.map { "\(lead). \($0)" } ?? lead }
    }

    struct Row: Equatable, Identifiable {
        enum Kind: Equatable { case run, other, quiet }
        var id: String
        /// "6" with `weekday` "Sun": the stacked date block; nil on a day's later rows.
        var day: String?
        var dayNumber: String?
        var weekday: String?
        /// "Run, 5.20 mi", or "6.80 mi" in the Runs lens: every run row reads the same.
        var label: String
        /// The second line in `ink2`: "1h 28m", "2 runs · 50m" in the Runs
        /// lens, or "1h 11m · your longest run yet".
        var note: String?
        /// Quiet, right-aligned at the trailing edge: "strain 18.3".
        var strain: String?
        var kind: Kind
        /// Strain 10 and up: the label is bold.
        var hard: Bool
        /// The session a tap opens; nil for rows that are not sessions.
        var openId: String?
        /// A run row's label takes running's colour. The Runs lens turns it
        /// off: there every row is a run.
        var accentsLabel = true
    }

    struct Heading: Equatable {
        /// "November 23 to 29".
        var title: String
        /// One quiet line: "4 sessions · 8.7 mi · recovery 58%".
        var summary: String?
        /// The history a tap on the heading opens: Recovery when the summary
        /// quotes the week's recovery, Steps on the Steps lens.
        var opens: MetricKind?

        var opensRecovery: Bool { opens == .recovery }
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

    /// The hero's last line on the year's biggest running week.
    static let bestWeekNote = "Your biggest running week this year."
    /// What a run row's note adds on the longest run yet.
    static let longestNote = "your longest run yet"

    // MARK: Build

    /// - Parameters:
    ///   - weeks: every page loaded so far, newest first.
    ///   - runDistanceByWeek: the server's 12-week series, oldest first.
    ///   - stepsByWeek: the same 12 weeks' mean daily steps, for the Steps lens.
    static func build(weeks: [ActivityPayload.Week], runDistanceByWeek: [ActivityPayload.WeekDistance],
                      stepsByWeek: [ActivityPayload.WeekSteps] = [], records: ActivityPayload.Records, year: ActivityPayload.Year, today: String,
                      lens: ActivityLens, context: Context) -> ActivityLogModel {
        let todayDay = CalendarDay(key: today) ?? CalendarDay(year: 1970, month: 1, day: 1)
        if lens == .steps {
            return StepsLogBuilder.build(weeks: weeks, stepsByWeek: stepsByWeek, today: todayDay, context: context)
        }

        // The hero is this week, or last week when this one has nothing yet.
        let newest = weeks.first
        let heroIndex: Int = {
            guard let newest, newest.sessions.isEmpty, weeks.count > 1 else { return 0 }
            return 1
        }()
        let hero = weeks.indices.contains(heroIndex) ? weeks[heroIndex] : nil
        let heroIsCurrent = hero?.start == todayDay.weekStart.key

        let sessions = (hero?.sessions ?? []).filter { lens.includes(ActivitySport($0.sport)) }
        var heroModel = heroText(week: hero, sessions: sessions, lens: lens, records: records, today: todayDay,
                                 context: context)
        // An empty week is said under the figure, where it reads as the
        // week's own state: as a row it sat between last week's heading and
        // last week's sessions and read as a caption for them.
        if hero != nil {
            let words = emptyWords(lens: lens, heroIsPastWeek: heroIndex == 1, heroIsCurrent: heroIsCurrent,
                                   isEmpty: sessions.isEmpty)
            // Words about this week under last week's figure go last.
            if heroIndex == 1, !sessions.isEmpty || lens == .all { heroModel.after = words } else { heroModel.rest = words }
        }
        let rows = rowsFor(sessions: sessions, records: records, lens: lens, context: context)

        let past = weeks.enumerated().filter { $0.offset > heroIndex }.map(\.element)
        let history: [ActivityLogModel.Week] = past.compactMap { week in
            let filtered = week.sessions.filter { lens.includes(ActivitySport($0.sport)) }
            if lens != .all, filtered.isEmpty { return nil }
            var rows = rowsFor(sessions: filtered, records: records, lens: lens, context: context)
            if filtered.isEmpty {
                rows = [.init(id: "empty-\(week.start)", label: "No sessions",
                              note: nil, kind: .quiet, hard: false, openId: nil)]
            }
            return .init(id: week.start, heading: weekHeading(week, filtered: filtered, lens: lens, context: context),
                         rows: rows)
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

    /// What the hero says about a week with nothing in it. The hero shows last
    /// week while this one is empty ("Nothing yet this week."); a lens with
    /// nothing in the hero's own week says so ("No runs yet.").
    static func emptyWords(lens: ActivityLens, heroIsPastWeek: Bool, heroIsCurrent: Bool, isEmpty: Bool) -> String? {
        if heroIsPastWeek, !isEmpty || lens == .all { return "Nothing yet this week." }
        guard isEmpty else { return nil }
        let yet = heroIsCurrent ? " yet" : ""
        switch lens {
        case .runs: return "No runs\(yet)."
        case .other: return "No other sessions\(yet)."
        case .all, .steps: return "Nothing\(yet)."
        }
    }

    /// The hero's first line: "This week", "Last week", or "Week of Nov 23".
    static func heroLead(weekStart: String?, today: CalendarDay, locale: Locale) -> String {
        guard let weekStart, let start = CalendarDay(key: weekStart) else { return "This week" }
        if start == today.weekStart { return "This week" }
        if start == today.weekStart.adding(days: -7) { return "Last week" }
        return "Week of \(start.monthDay(locale))"
    }

    /// The hero: the week's running distance when there is running (or the
    /// Runs lens), its training time otherwise; a short lead; one quiet line
    /// of counts; and, on the year's biggest running week, a line saying so.
    static func heroText(week: ActivityPayload.Week?, sessions: [ActivityPayload.Session], lens: ActivityLens,
                         records: ActivityPayload.Records, today: CalendarDay,
                         context: Context) -> ActivityLogModel.Hero {
        let units = context.units
        guard let week else {
            return .init(figure: "0", unit: "min", lead: "Nothing logged yet", quiet: nil)
        }
        let lead = heroLead(weekStart: week.start, today: today, locale: context.locale)
        let runs = sessions.filter { ActivitySport($0.sport) == .run }
        let runMeters = lens == .all ? week.totals.runDistanceM : runs.reduce(0) { $0 + ($1.distanceM ?? 0) }
        let duration = lens == .all ? week.totals.durationSec : sessions.reduce(0) { $0 + $1.durationSec }
        let count = lens == .all ? week.totals.sessions : sessions.count
        let showsRun = lens == .runs || (lens == .all && runMeters > 0)
        let isRecord = records.biggestRunWeek?.start == week.start && runMeters > 0

        let noun: (String, String)
        switch lens {
        case .runs: noun = ("run", "runs")
        default: noun = ("session", "sessions")
        }
        let counted = ActivityWords.count(count, noun.0, noun.1)

        if showsRun {
            let quiet = count > 0 ? "\(counted) · \(ActivityWords.compactDuration(seconds: duration))" : nil
            return .init(figure: units.distanceText(meters: runMeters, fractionDigits: 1), unit: units.distanceLabel,
                         lead: lead, quiet: quiet, note: isRecord ? bestWeekNote : nil)
        }
        // The figure is the training time, so the quiet line is only the count.
        let (figure, unit) = durationFigure(duration)
        return .init(figure: figure, unit: unit, lead: lead, quiet: count > 0 ? counted : nil)
    }

    /// A duration as a hero figure: "6.6 h", or "38 min" under an hour.
    static func durationFigure(_ seconds: Double) -> (String, String) {
        if seconds < 3600 { return (String(Int((seconds / 60).rounded())), "min") }
        return (String(format: "%.1f", seconds / 3600), "h")
    }

    // MARK: Week headings

    /// "November 23 to 29", and one quiet line: "4 sessions · 8.7 mi · recovery 58%".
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
        // A week of one run is that run: its total is written as the run's
        // own row under it is ("4.13 mi"), not rounded a second way ("4.1 mi").
        let counted = lens == .all ? week.sessions : filtered
        let oneRun = counted.filter { ActivitySport($0.sport) == .run && ($0.distanceM ?? 0) > 0 }.count == 1
        let distance = units.distanceWithUnit(meters: runMeters, fractionDigits: oneRun ? 2 : 1)
        let time = ActivityWords.compactDuration(seconds: duration)

        var parts: [String] = []
        var opensRecovery = false
        switch lens {
        case .runs:
            parts = [ActivityWords.count(count, "run", "runs"), distance]
        case .steps:
            break
        case .other:
            parts = [ActivityWords.count(count, "session", "sessions"), time]
        case .all:
            if count > 0 {
                parts.append(ActivityWords.count(count, "session", "sessions"))
                parts.append(runMeters > 0 ? distance : time)
            }
            if let r = week.recoveryAvg {
                parts.append("recovery \(Int(r.rounded()))%")
                opensRecovery = true
            }
        }
        return .init(title: title, summary: parts.isEmpty ? nil : parts.joined(separator: " · "),
                     opens: opensRecovery ? .recovery : nil)
    }

    // MARK: Rows

    /// One row per sport per day. The first row carries the date, and all
    /// rows keep the day key so portrait columns can split at day boundaries.
    static func rowsFor(sessions: [ActivityPayload.Session], records: ActivityPayload.Records, lens: ActivityLens,
                        context: Context) -> [ActivityLogModel.Row] {
        var order: [String] = []
        var byDay: [String: [ActivityPayload.Session]] = [:]
        for session in sessions {
            if byDay[session.date] == nil { order.append(session.date) }
            byDay[session.date, default: []].append(session)
        }
        var rows: [ActivityLogModel.Row] = []
        for dayKey in order {
            let day = CalendarDay(key: dayKey)
            for (index, group) in collapse(byDay[dayKey] ?? []).enumerated() {
                var row = row(for: group, records: records, lens: lens, units: context.units)
                row.day = dayKey
                if index == 0 {
                    row.dayNumber = day?.dayNumber(context.locale)
                    row.weekday = day?.weekdayShort(context.locale)
                }
                rows.append(row)
            }
        }
        return rows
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
        let time = ActivityWords.compactDuration(seconds: duration)
        let strain = maxStrain.map {
            group.count > 1 ? "strain up to \(String(format: "%.1f", $0))" : "strain \(String(format: "%.1f", $0))"
        }
        let name = sport == .walk ? "Walk" : TrendsFormat.sport(first.sport)
        let isLongest = group.count == 1 && records.longestRun?.workoutId == first.id
        // The longest session of the group opens, so "Two runs" lands on the main one.
        let opens = group.max { ($0.distanceM ?? 0, $0.durationSec) < ($1.distanceM ?? 0, $1.durationSec) } ?? first

        let accents = sport != .run || lens != .runs
        var label = group.count > 1
            ? "\(ActivityWords.capitalizedNumber(group.count)) \(sport == .run ? "runs" : plural(name, sport: sport))"
            : (sport == .run ? "Run" : name)
        var note = time
        if meters > 0 {
            let distance = units.distanceWithUnit(meters: meters)
            if sport == .run, lens == .runs {
                label = distance
                if group.count > 1 { note = "\(ActivityWords.count(group.count, "run", "runs")) · \(time)" }
            } else {
                label += ", \(distance)"
            }
        }
        if sport == .run, isLongest { note += " · \(longestNote)" }
        return .init(id: opens.id + (group.count > 1 ? "+\(group.count)" : ""), dayNumber: nil, weekday: nil,
                     label: label, note: note, strain: strain,
                     kind: sport == .run ? .run : .other, hard: hard, openId: opens.id, accentsLabel: accents)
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
