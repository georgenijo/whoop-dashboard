import Foundation

/// Pure formatting for the Health Report, ported from the web
/// `HealthReportView` / `healthReport.ts` helpers so both clients print the
/// same strings.
enum HealthReportFormat {
    /// Exactly JS `Number.prototype.toFixed`: round the double's exact
    /// decimal value half away from zero. `8.35` is stored as 8.3499…, so web
    /// prints "8.3" and so must we; `7.25` is exact, so both print "7.3".
    /// Neither `%.1f` (half-to-even) nor scaling first (8.35 × 10 = 83.5)
    /// agrees with the web in every case.
    static func fixed(_ value: Double, _ decimals: Int) -> String {
        guard value.isFinite else { return String(value) }
        let d = max(0, min(decimals, 20))
        // libc printf prints the double's exact binary value to this many
        // digits. (Foundation's `String(format:locale:)` stops at 17
        // significant digits, which turns 8.3499… back into 8.35.) Swift
        // processes run in the "C" locale, so the separator is always ".".
        var buffer = [CChar](repeating: 0, count: 400)
        _ = withVaList([abs(value)]) { vsnprintf(&buffer, buffer.count, "%.60f", $0) }
        let exact = String(cString: buffer)
        let parts = exact.split(separator: ".", maxSplits: 1)
        let intPart = String(parts[0])
        let frac = parts.count > 1 ? Array(parts[1]) : []
        var digits = Array(intPart + String(frac.prefix(d)))
        if d < frac.count, let next = frac[d].wholeNumberValue, next >= 5 {
            var i = digits.count - 1
            while i >= 0 {
                if digits[i] == "9" { digits[i] = "0"; i -= 1 } else {
                    digits[i] = Character(String(digits[i].wholeNumberValue! + 1)); break
                }
            }
            if i < 0 { digits.insert("1", at: 0) }
        }
        let whole = String(digits.dropLast(d))
        let fraction = String(digits.suffix(d))
        let body = d == 0 ? whole : "\(whole).\(fraction)"
        return value < 0 ? "-\(body)" : body
    }

    /// "60%", "36.5°C", "52 ms", "12.4" (unitless strain).
    static func withUnit(_ value: Double, unit: String, decimals: Int) -> String {
        let n = fixed(value, decimals)
        if unit.isEmpty { return n }
        return unit == "%" || unit == "°C" ? "\(n)\(unit)" : "\(n) \(unit)"
    }

    static func withUnit(_ value: Double, metric: HealthReportPayload.Metric) -> String {
        withUnit(value, unit: metric.unit, decimals: metric.decimals)
    }

    private static let utc = TimeZone(identifier: "UTC")!

    private static func formatter(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = utc
        f.dateFormat = format
        return f
    }

    private static let parser = formatter("yyyy-MM-dd")
    private static let shortDay = formatter("EEE, MMM d")
    private static let longDay = formatter("EEE, MMM d, yyyy")

    /// "Fri, Nov 27" (or "Fri, Nov 27, 2026") from `YYYY-MM-DD`, at UTC so the
    /// device zone can't shift the day. Unparseable keys pass through.
    static func date(_ key: String, withYear: Bool = false) -> String {
        guard let d = parser.date(from: key) else { return key }
        return (withYear ? longDay : shortDay).string(from: d)
    }

    static func range(start: String, end: String) -> String {
        "\(date(start, withYear: true)) – \(date(end, withYear: true))"
    }

    /// "1 h 05 m" / "45 m" from seconds.
    static func duration(seconds: Double) -> String {
        let mins = Int((seconds / 60).rounded())
        let h = mins / 60
        let m = mins % 60
        return h > 0 ? "\(h) h \(String(format: "%02d", m)) m" : "\(m) m"
    }

    /// "+0.5°C" / "−0.5°C" (true minus sign, as on web).
    static func signedCelsius(_ value: Double) -> String {
        "\(value >= 0 ? "+" : "−")\(fixed(abs(value), 1))°C"
    }

    static func title(days: Int) -> String { "Health summary · last \(days) days" }

    static func coverage(_ c: HealthReportPayload.Coverage) -> [String] {
        [
            "\(c.recoveryDays)/\(c.days) days scored recovery",
            "\(c.sleepNights)/\(c.days) nights of sleep",
            "\(c.strainDays)/\(c.days) days of strain",
        ]
    }

    static func notable(_ day: HealthReportPayload.NotableDay?, render: (Double) -> String) -> String {
        guard let day else { return "—" }
        return "\(render(day.value)) · \(date(day.date))"
    }

    static func recoveryValue(_ v: Double) -> String { "\(fixed(v, 0))%" }
    static func sleepValue(_ v: Double) -> String { "\(fixed(v, 1)) h" }

    static func skinDeviation(_ day: HealthReportPayload.NotableDay) -> String {
        "Largest skin-temperature deviation from this period’s average: \(signedCelsius(day.value)) on \(date(day.date))."
    }

    static let footnote = "Summarized from Whoop data. Averages cover days with a recorded value only. Sleep duration is time asleep (light + deep + REM) for the main sleep, excluding naps. This is not medical advice."

    static let emptyMessage = "No Whoop data was recorded in this period."

    /// Plain-text version of the whole report for the Share sheet — the iOS
    /// stand-in for the web page's "Print / Save as PDF".
    static func shareText(_ p: HealthReportPayload) -> String {
        var lines: [String] = [title(days: p.days), range(start: p.start, end: p.end), ""]
        lines.append("Data coverage: " + coverage(p.coverage).joined(separator: " · "))
        lines.append("")
        if p.empty {
            lines.append(emptyMessage)
        } else {
            lines.append("DAILY METRICS (average · min · max · days)")
            for m in p.visibleMetrics {
                if let s = m.stat {
                    lines.append("\(m.label): \(withUnit(s.avg, metric: m)) · min \(withUnit(s.min, metric: m)) (\(date(s.minDate))) · max \(withUnit(s.max, metric: m)) (\(date(s.maxDate))) · \(s.n) days")
                } else {
                    lines.append("\(m.label): No data")
                }
            }
            if let dev = p.skinTempMaxDeviation { lines.append(skinDeviation(dev)) }
            lines.append("")
            lines.append("WORKOUTS")
            lines.append("Workouts: \(p.workouts.count)")
            lines.append("Total time: \(duration(seconds: p.workouts.totalSec))")
            lines.append("")
            lines.append("NOTABLE DAYS")
            lines.append("Best recovery: \(notable(p.notable.bestRecovery, render: recoveryValue))")
            lines.append("Worst recovery: \(notable(p.notable.worstRecovery, render: recoveryValue))")
            lines.append("Longest sleep: \(notable(p.notable.longestSleep, render: sleepValue))")
        }
        lines.append("")
        lines.append(footnote)
        return lines.joined(separator: "\n")
    }
}
