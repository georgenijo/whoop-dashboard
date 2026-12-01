import SwiftUI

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
        return toFixed(value, digits) + unit
    }

    /// JS `Number.prototype.toFixed`: decide on the stored double's exact
    /// decimal expansion, rounding a true tie away from zero. 14.25 is
    /// exactly representable → "14.3"; 13.95 and 10.35 are stored just
    /// below the tie → "13.9", "10.3". A negative value keeps its sign even
    /// when it rounds to zero (-0.04 → "-0.0"), as in JS.
    static func toFixed(_ value: Double, _ digits: Int) -> String {
        // `%.60f` prints the exact binary value: any double of display
        // magnitude has a terminating expansion well within 60 places.
        let text = String(format: "%.60f", abs(value))
        let pieces = text.split(separator: ".", maxSplits: 1)
        let fraction = pieces.count > 1 ? Array(pieces[1]) : []
        var kept = Array(pieces[0]) + fraction.prefix(digits)
        let integerCount = pieces[0].count
        if let next = fraction.dropFirst(digits).first, next >= "5" {
            var i = kept.count - 1
            while i >= 0 {
                if kept[i] == "9" { kept[i] = "0"; i -= 1; continue }
                kept[i] = Character(String(kept[i].wholeNumberValue! + 1))
                break
            }
            if i < 0 { kept.insert("1", at: 0) }
        }
        let carried = kept.count - (integerCount + digits)
        let integer = String(kept.prefix(integerCount + carried))
        let decimals = String(kept.suffix(digits))
        let body = digits > 0 ? "\(integer).\(decimals)" : integer
        return value < 0 ? "-" + body : body
    }

    /// Shift a `YYYY-MM-DD` key by whole calendar days (UTC math, DST-proof,
    /// the web `addDays`). nil for a malformed key.
    static func addDays(_ key: String, _ days: Int) -> String? {
        let calendar = utcCalendar
        guard let date = parse(key, calendar: calendar),
              let shifted = calendar.date(byAdding: .day, value: days, to: date)
        else { return nil }
        let c = calendar.dateComponents([.year, .month, .day], from: shifted)
        guard let y = c.year, let m = c.month, let d = c.day else { return nil }
        return String(format: "%04d-%02d-%02d", y, m, d)
    }

    /// The day after `key`, or nil when that would be after `today`.
    static func nextDay(after key: String, today: String) -> String? {
        guard key < today else { return nil }
        return addDays(key, 1)
    }

    static func color(_ band: DayDetailPayload.Band) -> Color {
        switch band {
        case .green: return Theme.Palette.zoneGreen
        case .yellow: return Theme.Palette.zoneYellow
        case .red: return Theme.Palette.zoneRed
        }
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
        let calendar = utcCalendar
        guard let date = parse(key, calendar: calendar) else { return key }
        let base = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
        return date.formatted(style(base))
    }

    private static var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    /// Strict `YYYY-MM-DD`: rejects overflow like Feb 30 via a round trip.
    private static func parse(_ key: String, calendar: Calendar) -> Date? {
        let parts = key.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2 else { return nil }
        let nums = parts.compactMap { Int($0) }
        guard nums.count == 3,
              let date = calendar.date(from: DateComponents(year: nums[0], month: nums[1], day: nums[2]))
        else { return nil }
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        guard c.year == nums[0], c.month == nums[1], c.day == nums[2] else { return nil }
        return date
    }
}
