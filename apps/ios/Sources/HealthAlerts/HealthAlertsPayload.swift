import Foundation

/// `GET /api/ios/health-alerts` — the result the web `/alerts` page renders,
/// computed server-side by `lib/analytics/healthAlerts.ts`. Off unless the
/// server has `HEALTH_ALERTS=1`; with it off the route 404s.
struct HealthAlertsPayload: Decodable, Equatable {
    let asOf: String?
    /// Non-info alerts, the same count the web sidebar badge shows.
    let badgeCount: Int
    let alerts: [Alert]
    let checks: [Check]

    enum CodingKeys: String, CodingKey {
        case asOf = "as_of"
        case badgeCount = "badge_count"
        case alerts, checks
    }

    struct Alert: Decodable, Equatable, Identifiable {
        let kind: String
        let severity: Severity
        let title: String
        let detail: String
        let since: String?
        let days: Int?
        let help: String
        let href: String

        var id: String { kind }
    }

    struct Check: Decodable, Equatable, Identifiable {
        let kind: String
        let label: String
        let status: Status

        var id: String { kind }
    }

    /// Unknown values decode to the calmest case so a newer server never
    /// breaks an older build.
    enum Severity: String, Decodable, Equatable {
        case act, watch, info

        init(from decoder: Decoder) throws {
            let raw = try decoder.singleValueContainer().decode(String.self)
            self = Severity(rawValue: raw) ?? .info
        }
    }

    enum Status: String, Decodable, Equatable {
        case flagged, clear, insufficient, covered

        init(from decoder: Decoder) throws {
            let raw = try decoder.singleValueContainer().decode(String.self)
            self = Status(rawValue: raw) ?? .insufficient
        }
    }
}

/// Copy and mapping shared by the hub entry card and the alerts screen. Kept
/// identical to `components/alerts/HealthAlertsView.tsx`.
enum HealthAlertsFormat {
    private static let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

    /// "Nov 24" from "2026-11-24", without touching any time zone.
    static func shortDate(_ key: String) -> String {
        let parts = key.split(separator: "-")
        guard parts.count == 3, let m = Int(parts[1]), let d = Int(parts[2]), (1...12).contains(m) else { return key }
        return "\(months[m - 1]) \(d)"
    }

    static func severityLabel(_ severity: HealthAlertsPayload.Severity) -> String {
        switch severity {
        case .act: return "Act"
        case .watch: return "Watch"
        case .info: return "Info"
        }
    }

    static func statusLabel(_ status: HealthAlertsPayload.Status) -> String {
        switch status {
        case .flagged: return "flagged"
        case .clear: return "clear"
        case .insufficient: return "not enough data"
        case .covered: return "in illness alert"
        }
    }

    /// "since Nov 24 · 3 days", "since Nov 24", "last 7 days", or nil.
    static func since(_ alert: HealthAlertsPayload.Alert) -> String? {
        if let since = alert.since, let days = alert.days {
            return days <= 1 ? "since \(shortDate(since))" : "since \(shortDate(since)) · \(days) days"
        }
        if let days = alert.days { return "last \(days) days" }
        return nil
    }

    /// Header line above the list.
    static func basis(asOf: String?) -> String {
        let lead = asOf.map { "Based on data through \(shortDate($0))" } ?? "No Whoop data yet"
        return "\(lead) · fixed rules against your own baselines · guidance, not medical advice"
    }

    /// "7 of 8 checks are within your usual range."
    static func clearSummary(_ checks: [HealthAlertsPayload.Check]) -> String {
        let clear = checks.filter { $0.status == .clear }.count
        return "\(clear) of \(checks.count) checks are within your usual range."
    }

    /// One-line summary for the Trends hub entry card.
    static func hubSummary(_ payload: HealthAlertsPayload) -> String {
        guard let top = payload.alerts.first else { return "Nothing to flag" }
        let n = payload.alerts.count
        return n == 1 ? top.title : "\(top.title) · +\(n - 1) more"
    }

    /// Which recovery series an alert's link points at.
    enum RecoveryFocus: Hashable { case score, hrv, rhr, spo2 }

    enum ChartTarget: Equatable {
        case recovery(RecoveryFocus)
        case sleep
        case settings
    }

    /// Where the web row's link goes, as an in-app destination.
    static func chartTarget(_ alert: HealthAlertsPayload.Alert) -> ChartTarget? {
        switch alert.href {
        case "/recovery":
            switch alert.kind {
            case "hrv_low": return .recovery(.hrv)
            case "rhr_high": return .recovery(.rhr)
            default: return .recovery(.score)
            }
        case "/sleep": return .sleep
        case "/settings": return .settings
        default: return nil
        }
    }

    /// Link text. "See the chart" only where the native destination actually
    /// shows this signal's chart (HRV, resting HR); iOS has no skin-temp or
    /// respiratory-rate chart, so the others name the screen instead.
    static func linkLabel(_ alert: HealthAlertsPayload.Alert) -> String? {
        switch chartTarget(alert) {
        case .recovery(.hrv), .recovery(.rhr): return "See the chart"
        case .recovery: return "Open Recovery"
        case .sleep: return "Open Sleep"
        case .settings: return "Open Settings"
        case nil: return nil
        }
    }
}
