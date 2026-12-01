import SwiftUI

/// Formatting and presentation rules for the Training Load screen, kept out of
/// the views so they are unit-tested. Mirrors `TrainingLoadView.tsx` on web.
enum TrainingLoadLogic {
    /// Chart y-axis ceiling; ratios above it are drawn at the top edge.
    static let chartMaxRatio = 2.0

    /// `TRAINING_LOAD` off on the server: the route 404s, so the entry hides.
    static func isFeatureOff(_ error: Error) -> Bool {
        if case APIError.serverError(404) = error { return true }
        return false
    }

    static func describe(_ error: Error) -> String {
        isFeatureOff(error) ? "Training load isn't available right now." : TrendsLoadError.describe(error)
    }

    static func ratio(_ value: Double?) -> String {
        guard let value else { return "—" }
        return String(format: "%.2f", value)
    }

    static func strain(_ value: Double?) -> String {
        guard let value else { return "—" }
        return String(format: "%.1f", value)
    }

    static func zoneLabel(_ zone: String?) -> String? {
        switch zone {
        case "undertrained": return "Undertrained"
        case "sweet-spot": return "Sweet spot"
        case "caution": return "Caution"
        case "high": return "High"
        default: return nil
        }
    }

    static func statusLabel(_ point: TrainingLoadPayload.Point) -> String {
        switch point.status {
        case "ok": return zoneLabel(point.zone) ?? "—"
        case "building": return "Building baseline"
        case "sparse": return "Not enough data"
        case "zero-baseline": return "No baseline load"
        default: return "No data"
        }
    }

    static func zoneColor(_ zone: String?) -> Color {
        switch zone {
        case "undertrained": return Theme.Palette.info
        case "sweet-spot": return Theme.Palette.recovery
        case "caution": return Theme.Palette.warning
        case "high": return Theme.Palette.danger
        default: return Theme.Palette.fg3
        }
    }

    static func statusColor(_ point: TrainingLoadPayload.Point) -> Color {
        point.status == "ok" ? zoneColor(point.zone) : Theme.Palette.fg3
    }

    /// "Sweet spot 0.8–1.3", "High > 1.5".
    static func zoneRange(_ band: TrainingLoadPayload.ZoneBand) -> String {
        let lo = String(format: "%.1f", band.min)
        guard let max = band.max else { return "\(band.label) > \(lo)" }
        return "\(band.label) \(lo)–\(String(format: "%.1f", max))"
    }

    /// Ratio as plotted: clamped to 0...chartMaxRatio.
    static func plotted(_ ratio: Double) -> Double {
        Swift.min(Swift.max(ratio, 0), chartMaxRatio)
    }

    /// Band edges clipped to the chart, or nil when a band sits entirely above it.
    static func plottedBand(_ band: TrainingLoadPayload.ZoneBand) -> ClosedRange<Double>? {
        let lo = plotted(band.min)
        let hi = plotted(band.max ?? chartMaxRatio)
        return hi > lo ? lo ... hi : nil
    }

    static func daysWithData(_ days: Int, of window: Int) -> String {
        "\(days)/\(window) days with data"
    }

    static func hasLine(_ series: [TrainingLoadPayload.Point]) -> Bool {
        series.contains { $0.ratio != nil }
    }

    static func emptyChartSubtitle(chronicDays: Int, remaining: Int) -> String {
        "The ratio needs \(chronicDays) days of strain history" + (remaining > 0 ? " — \(remaining) to go" : "")
    }

    struct LinePoint: Identifiable, Equatable {
        let date: String
        let ratio: Double
        /// Run index: the line breaks (new segment) wherever the ratio is nil.
        let segment: Int
        var id: String { date }
    }

    /// Plotted points grouped into unbroken runs, like the web `ratioPath`.
    static func linePoints(_ series: [TrainingLoadPayload.Point]) -> [LinePoint] {
        var out: [LinePoint] = []
        var segment = 0
        var pen = false
        for p in series {
            guard let r = p.ratio else {
                if pen { segment += 1 }
                pen = false
                continue
            }
            out.append(LinePoint(date: p.date, ratio: plotted(r), segment: segment))
            pen = true
        }
        return out
    }

    /// The series as hub-chart points (ratio as `raw`, unclamped so the
    /// headline and VoiceOver read the real value; the chart's y-domain caps it).
    static func trendPoints(_ series: [TrainingLoadPayload.Point]) -> [TrendPoint] {
        series.map { TrendPoint(date: $0.date, raw: $0.ratio, ma7: nil, ma30: nil) }
    }

    /// Axis ticks at the same indices as the web chart (0, 21, 42, 63, last).
    static func axisDates(_ series: [TrainingLoadPayload.Point]) -> [String] {
        guard !series.isEmpty else { return [] }
        var seen = Set<Int>()
        return [0, 21, 42, 63, series.count - 1]
            .filter { $0 < series.count && seen.insert($0).inserted }
            .map { series[$0].date }
    }

    /// "Today" for the last tick, "Nov 28" otherwise.
    static func axisLabel(_ key: String, today: String) -> String {
        key == today ? "Today" : shortDate(key)
    }

    /// "Nov 28" for a `YYYY-MM-DD` key.
    static func shortDate(_ key: String) -> String {
        guard let date = ChartDate.parse(key) else { return key }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }
}
