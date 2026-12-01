import Foundation

/// String formatting for the Day detail screen. Mirrors the web view
/// (components/day/DayDetailView.tsx) so both clients read the same.
enum DayDetailFormat {
    static let dash = "—"

    /// Milliseconds → "7h 05m" / "42m" (the web `formatHm`).
    static func hm(ms: Double) -> String {
        let total = max(0, Int((ms / 60_000).rounded()))
        let h = total / 60
        let m = total % 60
        return h > 0 ? String(format: "%dh %02dm", h, m) : "\(m)m"
    }

    static func hm(ms: Double?) -> String {
        ms.map { hm(ms: $0) } ?? dash
    }

    /// `value` with `digits` decimals plus `unit`, or a dash when missing.
    static func fixed(_ value: Double?, digits: Int = 0, unit: String = "") -> String {
        guard let value, value.isFinite else { return dash }
        return String(format: "%.\(digits)f", value) + unit
    }

    /// "Saturday, Nov 28, 2026". Calendar dates are formatted in UTC so the
    /// day can never shift with the device's timezone.
    static func long(_ key: String, locale: Locale = .current) -> String {
        format(key, locale: locale) { $0.weekday(.wide).month(.abbreviated).day().year() }
    }

    /// "Sat, Nov 28, 2026" for the picker and nav buttons.
    static func short(_ key: String, locale: Locale = .current) -> String {
        format(key, locale: locale) { $0.weekday(.abbreviated).month(.abbreviated).day().year() }
    }

    /// "Sat, Nov 28" for the navigation bar title.
    static func title(_ key: String, locale: Locale = .current) -> String {
        format(key, locale: locale) { $0.weekday(.abbreviated).month(.abbreviated).day() }
    }

    static func naps(_ naps: DayDetailPayload.Naps) -> String {
        naps.count == 1 ? "1 nap" : "\(naps.count) naps"
    }

    /// "11:02 PM → 6:41 AM · 8h 03m in bed", either half optional.
    static func sleepWindow(_ sleep: DayDetailPayload.Sleep) -> String? {
        var parts: [String] = []
        if let bed = sleep.bedtime, let wake = sleep.wake { parts.append("\(bed) → \(wake)") }
        if let inBed = sleep.inBedMs { parts.append("\(hm(ms: inBed)) in bed") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// "32m · strain 9.1 · 142 bpm avg · 410 kcal · 5.02 km".
    static func workoutLine(_ w: DayDetailPayload.Workout) -> String {
        var parts = [w.durationSec.map { hm(ms: $0 * 1000) } ?? dash, "strain \(fixed(w.strain, digits: 1))"]
        if let avg = w.avgHr { parts.append("\(Int(avg.rounded())) bpm avg") }
        if let kcal = w.kcal { parts.append("\(Int(kcal.rounded())) kcal") }
        if let km = w.distanceKm { parts.append(String(format: "%.2f km", km)) }
        return parts.joined(separator: " · ")
    }

    static func kcal(_ value: Double?) -> String {
        guard let value else { return dash }
        return "\(Int(value.rounded()).formatted(.number.grouping(.automatic))) kcal"
    }

    private static func format(_ key: String, locale: Locale,
                               _ style: (Date.FormatStyle) -> Date.FormatStyle) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3,
              let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
        else { return key }
        let base = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
        return date.formatted(style(base))
    }
}
