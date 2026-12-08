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
    var records: [Row]
    /// Vitals bests, set apart under the records.
    var vitals: [Row]
    var samples: [LandformShape.Sample]
    var weeks: Int
    var average: Double?
    var averageLabel: String?
    var months: [MonthMark]
}

enum YearBuilder {
    /// Best days from the recovery history, written for the vitals rows.
    struct Vitals: Equatable {
        var bestRecovery: MetricPoint?
        var highestHrv: MetricPoint?
        var lowestRhr: MetricPoint?
    }

    static func build(year: ActivityPayload.Year, records: ActivityPayload.Records, weeks: [ActivityPayload.Week],
                      statsRecords: [StatsPayload.Record], vitals: Vitals?, units: ActivityUnits,
                      today: CalendarDay, locale: Locale = Locale(identifier: "en_US")) -> YearModel {
        // Hero.
        let hours = Int((year.durationSec / 3600).rounded())
        var rest = "\(hours) \(hours == 1 ? "hour" : "hours")"
        if year.runDistanceM > 0 {
            rest += ", and \(units.distanceWithUnit(meters: year.runDistanceM, fractionDigits: 1).replacingOccurrences(of: " mi", with: units.usesMiles ? " miles" : " km")) of running."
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
                              note: CalendarDay.weekRange(start: start, end: start.adding(days: 6), locale: locale)))
        }
        if let strain = statsRecords.first(where: { $0.key == "highest_strain" }), strain.valueDisplay != "—" {
            rows.append(.init(id: "hardest", figure: strain.valueDisplay, unit: nil, label: "Hardest day, by strain",
                              note: strain.meta))
        }

        var vitalRows: [YearModel.Row] = []
        if let v = vitals {
            if let p = v.bestRecovery {
                vitalRows.append(.init(id: "best-recovery", figure: String(Int(p.value.rounded())), unit: "%",
                                       label: "Best recovery, 90 days", note: p.day.weekdayMonthDay(locale)))
            }
            if let p = v.highestHrv {
                vitalRows.append(.init(id: "top-hrv", figure: String(Int(p.value.rounded())), unit: "ms",
                                       label: "Highest heart rate variability, 90 days", note: p.day.weekdayMonthDay(locale)))
            }
            if let p = v.lowestRhr {
                vitalRows.append(.init(id: "low-rhr", figure: String(Int(p.value.rounded())), unit: "bpm",
                                       label: "Lowest resting heart rate, 90 days", note: p.day.weekdayMonthDay(locale)))
            }
        }

        // Ground: sessions per week, oldest first, from the week that holds January 1.
        let jan1 = CalendarDay(year: year.year, month: 1, day: 1)
        let firstMonday = jan1.weekStart
        let inYear = weeks.filter { w in CalendarDay(key: w.start).map { $0 >= firstMonday } ?? false }
            .sorted { $0.start < $1.start }
        let samples = inYear.enumerated().map { LandformShape.Sample(day: $0.offset, value: Double($0.element.totals.sessions)) }
        // The week in progress would drag the ridge down; average the finished ones.
        let finished = inYear.filter { !$0.isCurrent }.map { Double($0.totals.sessions) }
        let average = finished.isEmpty ? nil : finished.reduce(0, +) / Double(finished.count)

        var months: [YearModel.MonthMark] = []
        if let first = inYear.first.flatMap({ CalendarDay(key: $0.start) }) {
            for m in 1...12 {
                let day = CalendarDay(year: year.year, month: m, day: 1)
                guard day <= today else { break }
                let offset = day.date.timeIntervalSince(first.date) / 86_400 / 7
                months.append(.init(letter: String(day.format("MMM", locale: locale).prefix(1)), weekPosition: offset))
            }
        }
        return YearModel(hero: hero, records: rows, vitals: vitalRows, samples: samples, weeks: inYear.count,
                         average: average, averageLabel: average.map { "Average \(Int($0.rounded())) a week" },
                         months: months)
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
            case .other: return "\(s.sessions) \(TrendsFormat.sport(s.sport).lowercased()) \(s.sessions == 1 ? "session" : "sessions")"
            }
        }
        let others = total - top.reduce(0) { $0 + $1.sessions }
        if others > 0 { return parts.joined(separator: ", ") + " and \(others) \(others == 1 ? "other" : "others")." }
        if parts.count == 1 { return parts[0] + "." }
        return parts.dropLast().joined(separator: ", ") + " and " + parts[parts.count - 1] + "."
    }
}
