import Foundation

/// `/api/ios/sleep/regularity` — the web `/sleep/regularity` page's numbers,
/// computed server-side by `lib/analytics/sleepRegularity.ts`.
struct SleepRegularityPayload: Decodable {
    let status: Status
    let windowDays: Int
    let windows: [Int]
    let minNights: Int
    let minSriPairs: Int
    let start: String
    let end: String
    let nights: [Night]
    let sri: Double?
    let matchPct: Double?
    let sriPairs: Int?
    let bedtime: Timing?
    let wake: Timing?
    let socialJetlag: SocialJetlag?
    let rating: Rating?
    let tip: String?

    enum Status: String, Decodable {
        case ok, insufficient
    }

    struct Night: Decodable, Hashable, Identifiable {
        /// Wake day.
        let date: String
        let bedDate: String
        /// Hours after 20:00 on the bed evening (0...24).
        let bedFromAnchor: Double
        /// Hours after 00:00 on the wake day (0...24).
        let wakeFromAnchor: Double
        let hours: Double
        /// Wake day is Saturday or Sunday.
        let weekend: Bool

        var id: String { date }

        enum CodingKeys: String, CodingKey {
            case date, hours, weekend
            case bedDate = "bed_date"
            case bedFromAnchor = "bed_from_anchor"
            case wakeFromAnchor = "wake_from_anchor"
        }
    }

    struct Timing: Decodable, Hashable {
        struct Extreme: Decodable, Hashable {
            let hour: Double
            let date: String
        }

        /// Clock hour 0...24.
        let median: Double
        let sdMin: Double
        let earliest: Extreme
        let latest: Extreme

        enum CodingKeys: String, CodingKey {
            case median, earliest, latest
            case sdMin = "sd_min"
        }
    }

    struct SocialJetlag: Decodable, Hashable {
        let minutes: Double
        let weekdayMid: Double
        let weekendMid: Double
        let weekdayNights: Int
        let weekendNights: Int

        enum CodingKeys: String, CodingKey {
            case minutes
            case weekdayMid = "weekday_mid"
            case weekendMid = "weekend_mid"
            case weekdayNights = "weekday_nights"
            case weekendNights = "weekend_nights"
        }
    }

    struct Rating: Decodable, Hashable {
        enum Tone: String, Decodable {
            case good, ok, warn, bad
        }

        enum Basis: String, Decodable {
            case sri, timing
        }

        let label: String
        let tone: Tone
        let basis: Basis
    }

    enum CodingKeys: String, CodingKey {
        case status, windows, start, end, nights, sri, bedtime, wake, rating, tip
        case windowDays = "window_days"
        case minNights = "min_nights"
        case minSriPairs = "min_sri_pairs"
        case matchPct = "match_pct"
        case sriPairs = "sri_pairs"
        case socialJetlag = "social_jetlag"
    }
}

/// Formatting and chart geometry shared by the screen and the Sleep entry
/// row. Mirrors the web view's helpers so both clients read the same.
enum SleepRegularityFormat {
    /// Window choices the web page offers.
    static let windows = [14, 30]
    static let defaultWindow = 30

    /// "11:05pm" — same as the web `formatClock`.
    static func clock(_ hour: Double) -> String {
        let wrapped = (hour.truncatingRemainder(dividingBy: 24) + 24).truncatingRemainder(dividingBy: 24)
        let totalMin = Int((wrapped * 60).rounded()) % (24 * 60)
        let hh = totalMin / 60
        let mm = totalMin % 60
        let period = hh >= 12 ? "pm" : "am"
        let h12 = hh % 12 == 0 ? 12 : hh % 12
        return "\(h12):\(String(format: "%02d", mm))\(period)"
    }

    /// "45 min", "1h", "1h 20m" — same as the web `formatMinutes` (absolute).
    static func minutes(_ value: Double) -> String {
        let m = Int(abs(value).rounded())
        if m < 60 { return "\(m) min" }
        let h = m / 60
        let r = m % 60
        return r == 0 ? "\(h)h" : "\(h)h \(r)m"
    }

    /// "Nov 27" for a `yyyy-MM-dd` key.
    static func shortDate(_ key: String) -> String {
        guard let date = ChartDate.parse(key) else { return key }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }

    static func sri(_ value: Double?) -> String {
        guard let value else { return "—" }
        return "\(jsRound(value))"
    }

    /// JavaScript `Math.round`: ties go toward +∞ (-2.5 → -2), unlike
    /// Swift's `.rounded()` (-2.5 → -3), so both clients print the same SRI.
    static func jsRound(_ value: Double) -> Int {
        Int((value + 0.5).rounded(.down))
    }

    static func sriCaption(_ payload: SleepRegularityPayload) -> String {
        let pairs = payload.sriPairs ?? 0
        guard payload.sri != nil, let match = payload.matchPct else {
            return "Needs \(payload.minSriPairs) back-to-back nights (\(pairs) so far)"
        }
        return "\(jsRound(match))% same state 24h later · \(pairs) night pairs"
    }

    static func jetlagCaption(_ jetlag: SleepRegularityPayload.SocialJetlag?) -> String {
        guard let jetlag else { return "Needs both weekday and weekend nights" }
        return "Weekend mid-sleep \(clock(jetlag.weekendMid)) vs weekday \(clock(jetlag.weekdayMid))"
    }

    static func ratingCaption(_ basis: SleepRegularityPayload.Rating.Basis) -> String {
        basis == .sri ? "From SRI" : "From bed/wake variability"
    }

    static func insufficientMessage(_ payload: SleepRegularityPayload) -> String {
        "Regularity needs at least \(payload.minNights) recorded nights in the last \(payload.windowDays) days — \(payload.nights.count) so far."
    }

    static func windowCaption(_ payload: SleepRegularityPayload) -> String {
        "Last \(payload.windowDays) days · \(shortDate(payload.start)) – \(shortDate(payload.end)) · naps excluded"
    }

    // MARK: Chart geometry (y = clock time from 6pm down to 2pm next day)

    static let axisStartHour = 18.0
    static let axisSpanHours = 20.0
    /// 6pm, 10pm, 2am, 6am, 10am, 2pm.
    static let axisTicks: [Double] = [0, 4, 8, 12, 16, 20]

    /// Bed time as hours after 6pm on the bed evening.
    static func bedOffset(_ night: SleepRegularityPayload.Night) -> Double {
        night.bedFromAnchor + 2
    }

    /// A clock hour mapped onto the 6pm-based axis.
    static func axisOffset(clock: Double) -> Double {
        (clock - axisStartHour + 24).truncatingRemainder(dividingBy: 24)
    }

    /// 0...1 fraction down the plot, clamped like the web chart.
    static func yFraction(_ hoursAfterSix: Double) -> Double {
        min(max(hoursAfterSix, 0), axisSpanHours) / axisSpanHours
    }

    private static let utcDayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    /// Days between the window start and a night's wake date, counted on
    /// UTC midnights like the web chart. Local midnights are unsafe: in a
    /// zone whose DST change skips midnight (e.g. America/Santiago) the
    /// day key doesn't parse to a 24h-spaced instant and two nights collide.
    static func dayIndex(start: String, date: String) -> Int? {
        guard let s = utcDayFormatter.date(from: start), let d = utcDayFormatter.date(from: date) else { return nil }
        return Int((d.timeIntervalSince(s) / 86_400).rounded())
    }

    /// "Nov 27: 11:00pm → 7:00am (8.0h)" — one bar's readout.
    static func nightSummary(_ night: SleepRegularityPayload.Night) -> String {
        "\(shortDate(night.date)): \(clock(night.bedFromAnchor + 20)) → \(clock(night.wakeFromAnchor)) (\(String(format: "%.1f", night.hours))h)"
    }

    /// Axis tick label: "6pm", "10pm", "2am".
    static func tickLabel(_ hoursAfterSix: Double) -> String {
        clock(axisStartHour + hoursAfterSix).replacingOccurrences(of: ":00", with: "")
    }
}
