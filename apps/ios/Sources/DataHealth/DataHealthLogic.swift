import Foundation

/// Pure wording/formatting for the Data health screen, matching the web
/// `DataHealthView` copy so both clients say the same thing.
enum DataHealthLogic {
    static let defaultWindow = 30
    static let groups = ["Recovery", "Sleep", "Strain"]

    // MARK: Errors

    static func isFeatureOff(_ error: Error) -> Bool {
        if case APIError.serverError(404) = error { return true }
        return false
    }

    static func describe(_ error: Error) -> String {
        isFeatureOff(error) ? "Data health isn't available right now." : TrendsLoadError.describe(error)
    }

    // MARK: Dates

    private static let isoDay: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private static let shortDay: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US")
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "MMM d"
        return f
    }()

    /// "2026-11-27" → "Nov 27". Calendar labels, so formatted in UTC (no shift).
    static func shortDate(_ key: String) -> String {
        guard let d = isoDay.date(from: key) else { return key }
        return shortDay.string(from: d)
    }

    static func gapRange(start: String, end: String) -> String {
        start == end ? shortDate(start) : "\(shortDate(start))–\(shortDate(end))"
    }

    /// Whole calendar days between two `yyyy-MM-dd` labels (b − a).
    static func daysBetween(_ a: String, _ b: String) -> Int? {
        guard let da = isoDay.date(from: a), let db = isoDay.date(from: b) else { return nil }
        return Int((db.timeIntervalSince(da) / 86_400).rounded())
    }

    /// An ISO instant in the user's zone, e.g. "Nov 27, 8:14 AM".
    static func instant(_ iso: String, tz: String) -> String {
        guard let date = parseInstant(iso) else { return iso }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US")
        f.timeZone = TimeZone(identifier: tz) ?? TimeZone(identifier: "UTC")
        f.dateFormat = "MMM d, h:mm a"
        return f.string(from: date)
    }

    static func parseInstant(_ iso: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = fractional.date(from: iso) { return d }
        return ISO8601DateFormatter().date(from: iso)
    }

    // MARK: Hero

    static func percent(_ pct: Int?) -> String {
        pct.map { "\($0)%" } ?? "—"
    }

    static func windowSubtitle(_ p: DataHealthPayload) -> String {
        "How complete your Whoop data is over the last \(p.window) days (\(shortDate(p.start))–\(shortDate(p.today)))"
    }

    /// Daily metrics that count towards gaps (optional sensors that never
    /// reported are left out, as on web).
    static func dailyMetrics(_ p: DataHealthPayload) -> [DataHealthPayload.Metric] {
        p.metrics.filter { !$0.isActivity && !$0.isNotRecorded }
    }

    static func totalMissing(_ p: DataHealthPayload) -> Int {
        dailyMetrics(p).reduce(0) { $0 + $1.missing }
    }

    static func gappy(_ p: DataHealthPayload) -> [DataHealthPayload.Metric] {
        dailyMetrics(p).filter { $0.missing > 0 }
    }

    static func hasAnyData(_ p: DataHealthPayload) -> Bool {
        p.metrics.contains { $0.present > 0 }
    }

    static func newestCaption(latest: String?, today: String) -> String {
        guard let latest, let days = daysBetween(latest, today) else { return "No Whoop data yet" }
        if days == 0 { return "Up to date (today)" }
        return "\(days) day\(days == 1 ? "" : "s") ago"
    }

    // MARK: Metric rows

    static func statusText(_ status: String) -> String {
        switch status {
        case "complete": return "Complete"
        case "good": return "Good"
        case "patchy": return "Patchy"
        case "poor": return "Sparse"
        case "none": return "No data"
        case "not-recorded": return "Not recorded"
        case "activity": return "Activity"
        default: return status
        }
    }

    static func metricSubtitle(_ m: DataHealthPayload.Metric) -> String {
        if m.isNotRecorded { return "Your device didn't report this metric in this window" }
        if m.isActivity { return "\(m.present) active day\(m.present == 1 ? "" : "s")" }
        if let gap = m.longestGap {
            return "Longest gap \(gap.days)d · \(gapRange(start: gap.start, end: gap.end))"
        }
        return m.present > 0 ? "No gaps" : "Nothing recorded yet"
    }

    static func metricValue(_ m: DataHealthPayload.Metric) -> String {
        if m.isActivity { return "\(m.present)/\(m.days.count)" }
        if m.isNotRecorded { return "—" }
        return percent(m.pct)
    }

    static func metricCaption(_ m: DataHealthPayload.Metric) -> String {
        if m.isActivity || m.isNotRecorded { return statusText(m.status) }
        return "\(m.present)/\(m.expected) days · \(statusText(m.status))"
    }

    static func stripAccessibilityLabel(_ m: DataHealthPayload.Metric) -> String {
        if m.isActivity { return "\(m.label): \(m.present) of \(m.days.count) days had a workout" }
        if m.isNotRecorded { return "\(m.label): not recorded" }
        return "\(m.label): \(m.present) of \(m.expected) days recorded"
    }

    static func missingDays(_ n: Int) -> String {
        "\(n) missing day\(n == 1 ? "" : "s")"
    }

    // MARK: Requirements

    static func requirementMeta(_ r: DataHealthPayload.Requirement) -> String {
        "\(r.have)/\(r.need) days · last \(r.lookbackDays)d · \(r.met ? "Ready" : "Needs more data")"
    }

    // MARK: Warnings

    static func moreWarningsNote(_ p: DataHealthPayload) -> String? {
        p.warningTotal > p.warnings.count ? "Showing the newest \(p.warnings.count) of \(p.warningTotal)." : nil
    }

    // MARK: Sync

    enum SyncTone: Equatable { case ok, bad, muted }

    static func syncBadge(_ s: DataHealthPayload.SyncSource) -> (text: String, tone: SyncTone) {
        if s.failing != nil { return ("Last attempt failed", .bad) }
        if s.lastOkAt != nil { return ("OK", .ok) }
        return ("Never succeeded", .muted)
    }

    static func syncDetail(_ s: DataHealthPayload.SyncSource, tz: String) -> String {
        var text = s.lastOkAt.map { "Last success \(instant($0, tz: tz))" } ?? "No successful sync yet"
        if let failing = s.failing, let at = s.lastErrorAt {
            text += " · failed \(instant(at, tz: tz)): \(failing)"
        }
        return text
    }

    static func emptySyncText(latest: String?) -> String {
        "No sync history recorded." + (latest.map { " Your newest data is from \(shortDate($0))." } ?? "")
    }

    static func footnote(tz: String) -> String {
        "A day counts as recorded when Whoop scored it. Days are your local calendar days (\(tz)). Nothing here changes your data — it only reads what is already synced."
    }

    // MARK: Hub entry

    static func hubCaption(_ p: DataHealthPayload) -> String {
        let missing = totalMissing(p)
        let newest = p.latestDataDate.map { "newest \(shortDate($0))" } ?? "no data yet"
        return "\(missing) missing metric-day\(missing == 1 ? "" : "s") · \(newest)"
    }
}
