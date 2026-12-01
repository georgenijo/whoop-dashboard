import Foundation

/// Display rules matching the web `/year` page (`fmt`, `fmtHours`, `fmtInt`,
/// `shortDate`), so both clients print the same strings for the same review.
enum YearReviewFormat {
    static let dash = "—"
    private static let monthShort = ["Jan", "Feb", "Mar", "Apr", "May", "Jun",
                                     "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
    private static let posix = Locale(identifier: "en_US")

    /// `value` to `dp` places with `unit` appended, or an em dash.
    static func value(_ v: Double?, dp: Int = 0, unit: String = "") -> String {
        guard let v, v.isFinite else { return dash }
        return v.formatted(.number.precision(.fractionLength(dp)).rounded(rule: .toNearestOrAwayFromZero).grouping(.never).locale(posix)) + unit
    }

    /// "7h 05m" from fractional hours.
    static func hours(_ h: Double?) -> String {
        guard let h, h.isFinite else { return dash }
        let total = Int((h * 60).rounded())
        return "\(total / 60)h \(String(format: "%02d", total % 60))m"
    }

    /// Rounded, comma-grouped integer: 1234.6 -> "1,235".
    static func int(_ n: Double) -> String {
        n.rounded().formatted(.number.precision(.fractionLength(0)).locale(posix))
    }

    /// "Mar 4" from `yyyy-MM-dd` without going through a time zone.
    static func shortDate(_ date: String) -> String {
        let parts = date.split(separator: "-")
        guard parts.count == 3, let m = Int(parts[1]), let d = Int(parts[2]), (1...12).contains(m) else { return date }
        return "\(monthShort[m - 1]) \(d)"
    }

    static func shortDate(_ v: YearReviewPayload.Dated?) -> String? {
        v.map { shortDate($0.date) }
    }

    /// "Jan 1 – Nov 30, 2026 · so far · 365-day year"
    static func periodCaption(_ r: YearReviewPayload) -> String {
        "\(shortDate(r.start)) – \(shortDate(r.end)), \(String(r.year))"
            + (r.isCurrentYear ? " · so far" : "")
            + " · \(r.daysInYear)-day year"
    }

    /// "+6 pts Jan → Oct", or the web's fallback when there is no trend.
    static func consistencyTrend(_ t: YearReviewPayload.ConsistencyTrend?) -> String {
        guard let t else { return "not enough nights for a trend" }
        let sign = t.delta >= 0 ? "+" : "−"
        // JS Math.round (half toward +∞) on the signed delta, then abs — the
        // web's order, so −5.5 reads "−5 pts" on both clients.
        let pts = Int(abs(jsRound(t.delta)))
        return "\(sign)\(pts) pts \(t.from.label.prefix(3)) → \(t.to.label.prefix(3))"
    }

    /// JavaScript `Math.round`: nearest integer, halves toward +∞. Computed
    /// from the fractional part so `0.49999999999999994` stays 0 (adding 0.5
    /// first would round up in floating point).
    static func jsRound(_ v: Double) -> Double {
        let f = v.rounded(.down)
        return v - f >= 0.5 ? f + 1 : f
    }

    /// Recovery bar width as a fraction, clamped like the web (2…100%).
    static func barFraction(_ score: Double) -> Double {
        max(2, min(100, score)) / 100
    }

    /// The previous/next year the picker may move to, or nil at either end.
    static func previousYear(_ r: YearReviewPayload) -> Int? {
        r.year > r.minYear ? r.year - 1 : nil
    }

    static func nextYear(_ r: YearReviewPayload) -> Int? {
        r.year < r.currentYear ? r.year + 1 : nil
    }

    /// Every year the picker offers, newest first.
    static func selectableYears(_ r: YearReviewPayload) -> [Int] {
        guard r.currentYear >= r.minYear else { return [r.year] }
        return Array((r.minYear...r.currentYear).reversed())
    }

    /// Banner for a failed load while `shown` stays on screen.
    static func failureBanner(requested: Int?, shown: Int) -> String {
        guard let requested, requested != shown else { return "Refresh failed. Showing previously loaded readings." }
        return "Couldn't load \(String(requested)). Showing \(String(shown))."
    }

    /// One-line summary for the Trends hub entry.
    static func hubSummary(_ r: YearReviewPayload) -> String {
        guard r.hasData else { return "Nothing recorded in \(String(r.year)) yet" }
        var parts = ["\(String(r.year))\(r.isCurrentYear ? " so far" : "")",
                     "\(int(Double(r.daysScored))) days scored"]
        if let rec = r.averages.recovery { parts.append("\(value(rec, unit: "%")) avg recovery") }
        return parts.joined(separator: " · ")
    }
}
