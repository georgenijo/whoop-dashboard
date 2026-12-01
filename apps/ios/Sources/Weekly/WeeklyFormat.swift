import Foundation

/// Display strings for the Weekly Review, matching the web page
/// (`components/weekly/WeeklyReviewView.tsx`) character for character so both
/// clients read the same.
enum WeeklyFormat {
    typealias Metric = WeeklyPayload.Metric

    /// "Tue, Nov 25" from a `yyyy-MM-dd` key. Formatted from the calendar date
    /// itself (UTC, fixed locale) like the web `formatDay`, not from a clock.
    static func day(_ key: String) -> String {
        guard let date = keyParser.date(from: key) else { return key }
        return dayFormatter.string(from: date)
    }

    /// "Mon, Nov 24 – Sun, Nov 30".
    static func range(_ window: WeeklyPayload.Window) -> String {
        "\(day(window.start)) – \(day(window.end))"
    }

    /// A metric value in its unit: "7h 05m", "62%", "54 ms", "12.4".
    static func value(_ metric: Metric, _ value: Double?) -> String {
        guard let value else { return "—" }
        if metric.key == "sleepHours" {
            let totalMin = Int((value * 60).rounded())
            return "\(totalMin / 60)h \(pad2(totalMin % 60))m"
        }
        let n = fixed(value, metric.decimals)
        if metric.unit.isEmpty { return n }
        return metric.unit == "%" ? "\(n)%" : "\(n) \(metric.unit)"
    }

    /// "▲ +4 pts", "▼ −12 min", "no real change", or "—" with no comparison.
    static func delta(_ metric: Metric) -> String {
        guard let delta = metric.delta, let direction = metric.direction else { return "—" }
        if direction == .flat { return "no real change" }
        let sign = delta > 0 ? "+" : "−"
        let abs = Swift.abs(delta)
        let body: String
        if metric.key == "sleepHours" {
            body = "\(Int((abs * 60).rounded())) min"
        } else {
            let unit = metric.unit == "%" ? " pts" : (metric.unit.isEmpty ? "" : " \(metric.unit)")
            body = fixed(abs, metric.decimals) + unit
        }
        return "\(direction == .up ? "▲" : "▼") \(sign)\(body)"
    }

    /// "1h 05m" or "45m".
    static func minutes(_ min: Double) -> String {
        let m = Int(min.rounded())
        let h = m / 60
        return h > 0 ? "\(h)h \(pad2(m % 60))m" : "\(m)m"
    }

    /// "±42 min".
    static func spread(_ min: Double) -> String {
        "±\(Int(min.rounded())) min"
    }

    /// "74% · Fri, Nov 27".
    static func recoveryDay(_ day: WeeklyPayload.DayValue?) -> String {
        guard let day else { return "—" }
        return "\(Int(day.value.rounded()))% · \(self.day(day.date))"
    }

    /// The "not comparable" banner text, same wording as the web page.
    static func notComparable(_ p: WeeklyPayload) -> String {
        "Not enough data to compare weeks — a comparison needs at least \(p.minScoredDays) scored days in each week (this week: \(p.currentScoredDays), last week: \(p.previousScoredDays)). Showing this week only."
    }

    /// Plain-text copy of the review for the Share sheet (the web page's
    /// Print button, adapted to iPhone).
    static func shareText(_ p: WeeklyPayload) -> String {
        var lines = ["Weekly review", range(p.current) + (p.comparable ? " · vs \(range(p.previous))" : "")]
        if p.empty {
            lines.append("")
            lines.append("Not enough data: no scored recovery, sleep, strain or workouts in the last 7 days.")
            return lines.joined(separator: "\n")
        }
        if !p.highlights.isEmpty {
            lines.append("")
            lines.append("Highlights")
            lines += p.highlights.map { "• \($0)" }
        }
        if !p.comparable {
            lines.append("")
            lines.append(notComparable(p))
        }
        lines.append("")
        lines.append("Daily averages")
        for m in p.metrics {
            var line = "\(m.label): \(value(m, m.current))"
            if m.currentN > 0 { line += " · \(m.currentN)d" }
            if p.comparable { line += " (last week \(value(m, m.previous)), \(delta(m)))" }
            lines.append(line)
        }
        lines.append("")
        lines.append("Best recovery: \(recoveryDay(p.bestRecovery))")
        lines.append("Worst recovery: \(recoveryDay(p.worstRecovery))")
        lines.append("Nights under 7 h: \(p.sleepNights > 0 ? "\(p.shortNights) of \(p.sleepNights)" : "—")")
        lines.append("Bedtime spread: \(p.consistency.map { spread($0.bedtimeStdMin) } ?? "—")")
        lines.append("Wake spread: \(p.consistency.map { spread($0.wakeStdMin) } ?? "—")")
        lines.append("Workouts: \(p.workouts.count)")
        lines.append("Total time: \(p.workouts.count > 0 ? minutes(p.workouts.totalMin) : "—")")
        lines.append("Zone 2: \(p.workouts.zone2Min.map(minutes) ?? "—")")
        return lines.joined(separator: "\n")
    }

    // MARK: Helpers

    /// JS `Number.prototype.toFixed`: rounds the double's exact binary value
    /// (so 12.35, stored as 12.3499…, gives "12.3" as on the web), exact ties
    /// go up, no locale grouping.
    static func fixed(_ value: Double, _ decimals: Int) -> String {
        // The server sends 0 or 1; clamp so a bad payload can't outrun the
        // 60-digit expansion below.
        let d = min(max(0, decimals), 20)
        guard value.isFinite else { return String(value) }
        // Unlocalized `String(format:)` is printf, which prints the exact
        // decimal expansion of the double with a "." separator. (Passing a
        // `locale:` switches to Foundation formatting, which rounds at ~17
        // significant digits and would turn 12.3499… back into 12.35.)
        let exact = String(format: "%.60f", Swift.abs(value))
        let parts = exact.split(separator: ".", maxSplits: 1)
        var digits = Array(parts[0]) + Array(parts.count > 1 ? parts[1].prefix(d) : "")
        let next = parts.count > 1 ? parts[1].dropFirst(d).first : nil
        if let next, next >= "5" {
            var i = digits.count - 1
            while i >= 0 {
                if digits[i] == "9" { digits[i] = "0"; i -= 1; continue }
                digits[i] = Character(String(digits[i].wholeNumberValue! + 1))
                break
            }
            if i < 0 { digits.insert("1", at: 0) }
        }
        let intCount = digits.count - d
        var out = String(digits[..<intCount])
        if d > 0 { out += "." + String(digits[intCount...]) }
        return (value < 0 ? "-" : "") + out
    }

    private static func pad2(_ n: Int) -> String {
        n < 10 ? "0\(n)" : "\(n)"
    }

    private static let utc = TimeZone(identifier: "UTC")!

    private static let keyParser: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = utc
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = utc
        f.dateFormat = "EEE, MMM d"
        return f
    }()
}
