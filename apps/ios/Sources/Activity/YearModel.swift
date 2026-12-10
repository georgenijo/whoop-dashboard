import Foundation

/// The Year page as plain values: sessions this year, records with their
/// dates, and weekly sessions as ground with a month ruler.
struct YearModel: Equatable {
    struct Hero: Equatable {
        var figure: String
        var lead: String
        var rest: String?
        var quiet: String?
    }

    struct Row: Equatable, Identifiable {
        var id: String
        var figure: String
        var unit: String?
        var label: String
        var note: String?
    }

    struct MonthMark: Equatable {
        /// "J", "F"...
        var letter: String
        /// Position along the ground in weeks from its first sample (fractional).
        var weekPosition: Double
    }

    var hero: Hero
    /// The year's training records, with their dates.
    var records: [Row]
    /// The year's consistency, from its weeks: weeks with training, the
    /// longest unbroken run of them, and the best week by recovery. Year-scoped
    /// only, and left empty unless every week since January 1 is loaded, so a
    /// count is never of a partial year. (Daily vitals bests are left off: no
    /// always-on endpoint has them for the whole year.)
    var consistency: [Row] = []
    var samples: [LandformShape.Sample]
    var weeks: Int
    var average: Double?
    var averageLabel: String?
    var months: [MonthMark]
    /// The newest week is still in progress: the ground ramps to it.
    var partialLast = false
}

enum YearBuilder {
    static func build(year: ActivityPayload.Year, records: ActivityPayload.Records, weeks: [ActivityPayload.Week],
                      statsRecords: [StatsPayload.Record], units: ActivityUnits,
                      today: CalendarDay, locale: Locale = Locale(identifier: "en_US")) -> YearModel {
        // Hero.
        let hours = Int((year.durationSec / 3600).rounded())
        var rest = "\(hours) \(hours == 1 ? "hour" : "hours")"
        if year.runDistanceM > 0 {
            let distance = units.distanceText(meters: year.runDistanceM, fractionDigits: 1)
            rest += " and \(distance) \(units.usesMiles ? "miles" : "km") of running."
        } else { rest += "." }
        let hero = YearModel.Hero(figure: String(year.sessions), lead: "Sessions in \(year.year).", rest: rest,
                                  quiet: sportsSentence(year.sports, total: year.sessions))

        // Records.
        var rows: [YearModel.Row] = []
        if let longest = records.longestRun {
            rows.append(.init(id: "longest-run", figure: units.distanceText(meters: longest.distanceM), unit: units.distanceLabel,
                              label: "Longest run", note: CalendarDay(key: longest.date)?.weekdayMonthDay(locale)))
        }
        if let week = records.biggestRunWeek, let start = CalendarDay(key: week.start) {
            rows.append(.init(id: "biggest-week", figure: units.distanceText(meters: week.distanceM, fractionDigits: 1),
                              unit: units.distanceLabel, label: "Biggest running week",
                              note: CalendarDay.weekRange(start: start, end: start.adding(days: 6), locale: locale, abbreviated: true)))
        }
        if let strain = statsRecords.first(where: { $0.key == "highest_strain" }), strain.valueDisplay != "—" {
            rows.append(.init(id: "hardest", figure: strain.valueDisplay, unit: nil, label: "Hardest day, by strain",
                              note: strain.meta))
        }

        // Ground: sessions per week, oldest first, from the week that holds January 1.
        let jan1 = CalendarDay(year: year.year, month: 1, day: 1)
        let firstMonday = jan1.weekStart
        let inYear = weeks.filter { w in CalendarDay(key: w.start).map { $0 >= firstMonday } ?? false }
            .sorted { $0.start < $1.start }
        // The week in progress is not a week's worth of sessions yet. Drawn at
        // its count so far it dropped the ridge off a cliff at the year's
        // newest edge, so the ground and its average are the finished weeks:
        // the ridge ends on the last whole week, at the trend.
        let ground = inYear.filter { !$0.isCurrent }.count >= LandformShape.minimumSamples
            ? inYear.filter { !$0.isCurrent } : inYear
        let samples = ground.enumerated().map { LandformShape.Sample(day: $0.offset, value: Double($0.element.totals.sessions)) }
        let finished = inYear.filter { !$0.isCurrent }.map { Double($0.totals.sessions) }
        let average = finished.isEmpty ? nil : finished.reduce(0, +) / Double(finished.count)

        let consistency = consistencyRows(inYear, year: year.year, firstMonday: firstMonday, today: today, locale: locale)

        var months: [YearModel.MonthMark] = []
        if let first = inYear.first.flatMap({ CalendarDay(key: $0.start) }) {
            for m in 1...12 {
                let day = CalendarDay(year: year.year, month: m, day: 1)
                guard day <= today else { break }
                let offset = day.date.timeIntervalSince(first.date) / 86_400 / 7
                months.append(.init(letter: String(day.format("MMM", locale: locale).prefix(1)), weekPosition: offset))
            }
        }
        return YearModel(hero: hero, records: rows, consistency: consistency, samples: samples, weeks: ground.count,
                         average: average, averageLabel: average.map { "Average \(Int($0.rounded())) a week" },
                         months: months, partialLast: ground.last?.isCurrent ?? false)
    }

    /// Weeks with training, the longest unbroken run of them, and the best
    /// week by average recovery. `weeks` are the year's, oldest first; nothing
    /// is counted unless they start with the week holding January 1.
    static func consistencyRows(_ weeks: [ActivityPayload.Week], year: Int, firstMonday: CalendarDay,
                                today: CalendarDay, locale: Locale) -> [YearModel.Row] {
        guard let first = weeks.first, first.start == firstMonday.key else { return [] }
        // The page is the year's, so a range is told inside the year and up
        // to today: the week holding January 1 starts in December, and a week
        // still in progress ends on a Sunday that has not come. A streak that
        // is still running read "Dec 29 to Dec 13" on December 10.
        let yearStart = CalendarDay(year: year, month: 1, day: 1)
        let yearEnd = CalendarDay(year: year, month: 12, day: 31)
        func range(_ a: ActivityPayload.Week, _ b: ActivityPayload.Week) -> String? {
            guard let first = CalendarDay(key: a.start), let last = CalendarDay(key: b.end) else { return nil }
            let start = max(first, yearStart)
            let end = max(start, min(last, yearEnd, today.year == year ? today : yearEnd))
            return CalendarDay.weekRange(start: start, end: end, locale: locale, abbreviated: true)
        }
        var rows: [YearModel.Row] = []

        // Count calendar weeks, not entries, in case the feed skips an empty one.
        let lastStart = weeks.last.flatMap { CalendarDay(key: $0.start) } ?? firstMonday
        let total = max(weeks.count, Int((lastStart.date.timeIntervalSince(firstMonday.date) / 86_400 / 7).rounded()) + 1)
        let active = weeks.filter { $0.totals.sessions > 0 }.count
        if active > 0 {
            rows.append(.init(id: "active-weeks", figure: String(active), unit: "of \(total)",
                              label: "Weeks with training", note: today.year == year ? "So far this year" : "In \(year)"))
        }

        // The longest unbroken run of weeks with a session.
        var best: ArraySlice<ActivityPayload.Week> = []
        var start = 0
        for (i, week) in weeks.enumerated() {
            if week.totals.sessions == 0 { start = i + 1; continue }
            // A gap in the feed breaks the run too.
            if i > start, let previous = CalendarDay(key: weeks[i - 1].start), let this = CalendarDay(key: week.start),
               previous.adding(days: 7) != this { start = i }
            if i + 1 - start > best.count { best = weeks[start...i] }
        }
        if best.count >= 2, let a = best.first, let b = best.last {
            rows.append(.init(id: "streak", figure: String(best.count), unit: "wk", label: "Longest streak",
                              note: range(a, b)))
        }

        if let top = weeks.filter({ $0.recoveryAvg != nil }).max(by: { ($0.recoveryAvg ?? 0) < ($1.recoveryAvg ?? 0) }),
           let recovery = top.recoveryAvg {
            rows.append(.init(id: "best-recovery", figure: String(Int(recovery.rounded())), unit: "%",
                              label: "Best recovery week", note: range(top, top)))
        }
        return rows
    }

    /// "129 walks, 39 weightlifting sessions, 34 soccer sessions, 22 runs and 37 others."
    static func sportsSentence(_ sports: [ActivityPayload.SportCount], total: Int) -> String? {
        let top = Array(sports.filter { $0.sessions > 0 }.prefix(4))
        guard !top.isEmpty else { return nil }
        let parts = top.map { s -> String in
            let kind = ActivitySport(s.sport)
            switch kind {
            case .run: return "\(s.sessions) \(s.sessions == 1 ? "run" : "runs")"
            case .walk: return "\(s.sessions) \(s.sessions == 1 ? "walk" : "walks")"
            case .other: return "\(s.sessions) \(TrendsFormat.sportInSentence(s.sport)) \(s.sessions == 1 ? "session" : "sessions")"
            }
        }
        let others = total - top.reduce(0) { $0 + $1.sessions }
        if others > 0 { return parts.joined(separator: ", ") + " and \(others) \(others == 1 ? "other" : "others")." }
        if parts.count == 1 { return parts[0] + "." }
        return parts.dropLast().joined(separator: ", ") + " and " + parts[parts.count - 1] + "."
    }
}
