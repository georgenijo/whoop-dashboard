import Foundation

/// The six things Metric history can show. One template: the average is the
/// figure, the days are the landform, best and lowest days and related vitals
/// are rows.
enum MetricKind: String, Hashable, CaseIterable {
    case recovery, sleep, strain, steps, hrv, rhr

    /// What a failed load could not show, as it reads after "load".
    var historySubject: String { "your \(title.lowercased()) history" }

    var title: String {
        switch self {
        case .recovery: return "Recovery"
        case .sleep: return "Sleep"
        case .strain: return "Strain"
        case .steps: return "Steps"
        case .hrv: return "Heart rate variability"
        case .rhr: return "Resting heart rate"
        }
    }

    /// Labels of the highest and lowest day.
    var topLabel: String {
        switch self {
        case .recovery: return "Best day"
        case .sleep: return "Longest night"
        case .strain: return "Hardest day"
        case .steps: return "Most steps"
        case .hrv, .rhr: return "Highest day"
        }
    }

    var bottomLabel: String {
        switch self {
        case .recovery, .hrv, .rhr: return "Lowest day"
        case .sleep: return "Shortest night"
        case .strain: return "Easiest day"
        case .steps: return "Fewest steps"
        }
    }

    /// The question Coach opens with from this page.
    var coachPrompt: String {
        switch self {
        case .recovery: return "What has been moving my recovery lately, and what should I do about it?"
        case .sleep: return "How has my sleep been lately, and what would help?"
        case .strain: return "How has my strain looked lately, and am I balancing it with recovery?"
        case .steps: return "How have my steps been trending lately?"
        case .hrv: return "What is my heart rate variability trend telling me?"
        case .rhr: return "What is my resting heart rate trend telling me?"
        }
    }
}

/// The two windows the lens offers.
enum MetricWindow: CaseIterable, Hashable {
    case d30, d90

    var days: Int { self == .d30 ? 30 : 90 }
    var title: String { self == .d30 ? "30 days" : "90 days" }
    var range: DateRange { self == .d30 ? .d30 : .d90 }
}

/// One daily reading.
struct MetricPoint: Equatable {
    var day: CalendarDay
    var value: Double
}

/// A series with how to write its values.
struct MetricSeries: Equatable {
    var points: [MetricPoint]
    var unit: String?
    var decimals: Int = 0
    /// Stored as hours but written "6 h 30 min"-style.
    var isDuration = false

    init(points: [MetricPoint], unit: String?, decimals: Int = 0, isDuration: Bool = false) {
        self.points = points
        self.unit = unit
        self.decimals = decimals
        self.isDuration = isDuration
    }

    /// Points from a payload's trend, dropping days with no reading.
    init(trend: [TrendPoint], unit: String?, decimals: Int = 0) {
        self.init(points: trend.compactMap { p in
            guard let raw = p.raw, raw.isFinite, let day = CalendarDay(key: p.date) else { return nil }
            return MetricPoint(day: day, value: raw)
        }, unit: unit, decimals: decimals)
    }

    var average: Double? {
        points.isEmpty ? nil : points.reduce(0) { $0 + $1.value } / Double(points.count)
    }
}

struct MetricHistoryModel: Equatable {
    struct Hero: Equatable {
        var figure: String
        var unit: String?
        var lead: String
        var rest: String?
    }

    struct Row: Equatable, Identifiable {
        var id: String
        var figure: String
        var unit: String?
        var label: String
        var note: String?
    }

    var hero: Hero
    var rows: [Row]
    /// The second group (vitals, then the series' own streak and coverage),
    /// set apart by a gap in landscape and in its own column in portrait. Filled
    /// to the length of `rows` where the data allows, so the columns balance.
    var vitals: [Row]
    var samples: [LandformShape.Sample]
    /// What a finger on the ground reads, day by day.
    var readings: LandformReadings
    var days: Int
    var average: Double?
    var averageLabel: String?
    var startLabel: String
    var endLabel: String
    var fill: Landform.Fill
}

enum MetricHistoryBuilder {
    struct Related {
        var label: String
        var series: MetricSeries
    }

    /// - Parameters:
    ///   - today: the device's calendar day; the window ends on it.
    static func build(kind: MetricKind, window: MetricWindow, series: MetricSeries, related: [Related],
                      today: CalendarDay, locale: Locale = Locale(identifier: "en_US")) -> MetricHistoryModel? {
        let days = window.days
        let inWindow = series.points.filter { daysAgo($0.day, from: today).map { (0..<days).contains($0) } ?? false }
        guard let average = (MetricSeries(points: inWindow, unit: nil)).average,
              let latest = inWindow.max(by: { $0.day < $1.day }),
              let top = inWindow.max(by: { $0.value < $1.value }),
              let bottom = inWindow.min(by: { $0.value < $1.value }) else { return nil }

        func figure(_ value: Double) -> (String, String?) {
            if series.isDuration {
                let minutes = Int((value * 60).rounded())
                return minutes >= 60 ? (String(format: "%.1f", Double(minutes) / 60), "h") : (String(minutes), "min")
            }
            let text = LocalizedNumberFormatterCache.string(
                from: value, minDigits: series.decimals, maxDigits: series.decimals, grouping: true, locale: locale)
            return (text, series.unit)
        }
        func words(_ value: Double) -> String {
            if series.isDuration { return ActivityWords.duration(seconds: value * 3600) }
            let (text, unit) = figure(value)
            // A percentage reads as a bare number in a sentence: "Today\u{2019}s 52 is 3 points below it".
            return unit == "%" ? text : (unit.map { "\(text) \($0)" } ?? text)
        }

        // The hero: the average, and how the latest days compare with it.
        let (avgFigure, avgUnit) = figure(average)
        var rest: String?
        if window == .d30 {
            let diff = latest.value - average
            let isToday = latest.day == today
            let subject = isToday ? "Today\u{2019}s \(words(latest.value))" : "The latest, \(words(latest.value)),"
            rest = comparison(subject: subject, diff: diff, series: series, locale: locale, verb: isToday ? "is" : "is")
        } else {
            let recent = inWindow.filter { (daysAgo($0.day, from: today) ?? 99) < 30 }
            if recent.count >= 5, let recentAvg = MetricSeries(points: recent, unit: nil).average {
                let diff = recentAvg - average
                rest = abs(diff) < 0.5 * pow(10, -Double(series.decimals))
                    ? "The last 30 days matched it."
                    : "The last 30 days ran \(spell(abs(diff), series: series, locale: locale)) \(diff < 0 ? "lower" : "higher")."
            }
        }
        if kind == .recovery { rest = ([RecoveryZone(score: average).bandName + "."] + [rest].compactMap { $0 }).joined(separator: " ") }

        // Best and lowest days.
        var rows: [MetricHistoryModel.Row] = []
        let (topFigure, topUnit) = figure(top.value)
        rows.append(.init(id: "top", figure: topFigure, unit: topUnit, label: kind.topLabel,
                          note: top.day.weekdayMonthDay(locale)))
        let (lowFigure, lowUnit) = figure(bottom.value)
        rows.append(.init(id: "bottom", figure: lowFigure, unit: lowUnit, label: kind.bottomLabel,
                          note: bottom.day.weekdayMonthDay(locale)))
        if kind == .recovery {
            let high = inWindow.filter { $0.value >= 67 }.count
            let low = inWindow.filter { $0.value <= 33 }.count
            let moderate = inWindow.count - high - low
            rows.append(.init(id: "high", figure: String(high), unit: nil, label: "High days, 67 and up",
                              note: "\(moderate) moderate, \(low) low"))
        }

        // The last seven days against the window, computed from the series.
        let step = 0.5 * pow(10, -Double(series.decimals))
        let recentWeek = inWindow.filter { (daysAgo($0.day, from: today) ?? 99) < 7 }
        var lastWeek: MetricHistoryModel.Row?
        if recentWeek.count >= 3, let weekAvg = MetricSeries(points: recentWeek, unit: nil).average {
            let (f, u) = figure(weekAvg)
            let diff = weekAvg - average
            let note = abs(diff) < step
                ? "On the \(days)-day average"
                : "\(spell(abs(diff), series: series, locale: locale)) \(diff < 0 ? "below" : "above") average"
            lastWeek = .init(id: "last7", figure: f, unit: u, label: "Last 7 days", note: note)
        }
        // Recovery's third row is its high days; every other kind's is the last week.
        if kind != .recovery, let lastWeek { rows.append(lastWeek) }

        // Related vitals: the window's average, and today's reading.
        var vitals: [MetricHistoryModel.Row] = related.compactMap { item in
            let pts = item.series.points.filter { daysAgo($0.day, from: today).map { (0..<days).contains($0) } ?? false }
            guard let avg = MetricSeries(points: pts, unit: nil).average,
                  let last = pts.max(by: { $0.day < $1.day }) else { return nil }
            let text = { (v: Double) -> String in
                v.formatted(.number.precision(.fractionLength(item.series.decimals)).locale(locale))
            }
            let note = last.day == today ? "Average. Today is \(text(last.value))." : "Average. Latest \(text(last.value))."
            return .init(id: item.label, figure: text(avg), unit: item.series.unit, label: item.label, note: note)
        }

        // Fill the vitals column to the rows' length with what the series
        // itself says, so the two columns balance: the last week (for
        // recovery), the longest streak, and how many days have a reading.
        var fillers: [MetricHistoryModel.Row] = []
        if kind == .recovery, let lastWeek { fillers.append(lastWeek) }
        let meets: (Double) -> Bool = kind == .recovery ? { $0 >= 67 } : { $0 > average }
        if let run = longestStreak(inWindow, where: meets), run.count >= 2,
           let first = run.first, let last = run.last {
            fillers.append(.init(id: "streak", figure: String(run.count), unit: "days",
                                 label: kind == .recovery ? "Longest green streak" : "Streak above average",
                                 note: CalendarDay.weekRange(start: first.day, end: last.day, locale: locale, abbreviated: true)))
        }
        fillers.append(.init(id: "logged", figure: String(inWindow.count), unit: "of \(days)",
                             label: kind == .sleep ? "Nights recorded" : "Days recorded",
                             note: inWindow.count == days ? "Every day has a reading" : "Days with a reading"))
        for filler in fillers where vitals.count < rows.count { vitals.append(filler) }

        let samples = inWindow.compactMap { p -> LandformShape.Sample? in
            daysAgo(p.day, from: today).map { LandformShape.Sample(day: days - 1 - $0, value: p.value) }
        }
        let start = today.adding(days: -(days - 1))
        let readings = LandformReadings(days: days, readings: samples.map { sample in
            let (text, unit) = figure(sample.value)
            return .init(unit: sample.day, figure: text, unitText: unit,
                         title: start.adding(days: sample.day).format("EEEMMMd", locale: locale))
        })
        return MetricHistoryModel(
            hero: .init(figure: avgFigure, unit: avgUnit, lead: "Your \(days)-day average.", rest: rest),
            rows: rows, vitals: vitals, samples: samples, readings: readings, days: days, average: average,
            averageLabel: "Average \(figure(average).0)", startLabel: start.monthDay(locale),
            endLabel: latest.day == today ? "Today" : latest.day.weekdayLong(locale),
            fill: kind == .recovery ? .init(recoveryScore: latest.value) : .ground)
    }

    /// The longest run of consecutive calendar days whose value `meets`, oldest
    /// first; nil when no day does.
    static func longestStreak(_ points: [MetricPoint], where meets: (Double) -> Bool) -> [MetricPoint]? {
        var best: [MetricPoint] = []
        var current: [MetricPoint] = []
        for point in points.sorted(by: { $0.day < $1.day }) {
            guard meets(point.value) else { current = []; continue }
            if let previous = current.last, previous.day.adding(days: 1) != point.day { current = [] }
            current.append(point)
            if current.count > best.count { best = current }
        }
        return best.isEmpty ? nil : best
    }

    static func daysAgo(_ day: CalendarDay, from today: CalendarDay) -> Int? {
        let seconds = today.date.timeIntervalSince(day.date)
        guard seconds.isFinite else { return nil }
        return Int((seconds / 86_400).rounded())
    }

    /// "12 points", "1,200 steps", "35 min".
    private static func spell(_ value: Double, series: MetricSeries, locale: Locale) -> String {
        if series.isDuration {
            let minutes = Int((value * 60).rounded())
            return minutes >= 60 ? ActivityWords.duration(seconds: value * 3600) : "\(minutes) min"
        }
        let text = value.formatted(.number.precision(.fractionLength(series.decimals)).grouping(.automatic).locale(locale))
        switch series.unit {
        case "%": return "\(text) points"
        case nil: return text
        case let unit?: return "\(text) \(unit)"
        }
    }

    private static func comparison(subject: String, diff: Double, series: MetricSeries, locale: Locale,
                                   verb: String) -> String? {
        let step = 0.5 * pow(10, -Double(series.decimals))
        if abs(diff) < step { return "\(subject) is on it." }
        return "\(subject) \(verb) \(spell(abs(diff), series: series, locale: locale)) \(diff < 0 ? "below" : "above") it."
    }
}
