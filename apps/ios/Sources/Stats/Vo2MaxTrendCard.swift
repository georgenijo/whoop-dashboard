import SwiftUI
import Charts

/// Pure shaping for the Garmin VO2 max card (mirrors web `Vo2MaxTrendCard`).
enum Vo2MaxFormat {
    struct Summary: Equatable {
        /// Headline sport: running when present, else the first alphabetically.
        let sport: String
        let latest: StatsPayload.Vo2Row
        /// Latest minus first of the headline sport; nil with a single reading.
        let delta: Double?
    }

    /// Sports in display order: running first (the headline), then A-Z.
    static func sports(_ rows: [StatsPayload.Vo2Row]) -> [String] {
        Array(Set(rows.map(\.sport))).sorted { a, b in
            if a == "running" { return b != "running" }
            if b == "running" { return false }
            return a < b
        }
    }

    static func summary(_ rows: [StatsPayload.Vo2Row]) -> Summary? {
        guard let head = sports(rows).first else { return nil }
        let headRows = rows.filter { $0.sport == head }
        guard let first = headRows.first, let latest = headRows.last else { return nil }
        return Summary(sport: head, latest: latest,
                       delta: headRows.count > 1 ? latest.vo2max - first.vo2max : nil)
    }

    static func sportLabel(_ sport: String) -> String {
        switch sport {
        case "running": return "Running"
        case "cycling": return "Cycling"
        default: return sport.capitalized
        }
    }

    /// y domain padded by a point each side, with the span rounded up to a
    /// multiple of 4 so ticks land on whole numbers.
    static func yDomain(_ rows: [StatsPayload.Vo2Row]) -> ClosedRange<Double> {
        let values = rows.map(\.vo2max)
        guard let minV = values.min(), let maxV = values.max() else { return 0...1 }
        let lo = (minV - 1).rounded(.down)
        let span = ((maxV + 1).rounded(.up) - lo)
        let hi = lo + (span / 4).rounded(.up) * 4
        return lo...max(hi, lo + 4)
    }

    static func value(_ v: Double) -> String { String(format: "%.1f", v) }

    /// "+1.2 over range" / "−0.4 over range" (real minus sign).
    static func deltaText(_ delta: Double) -> String {
        "\(delta >= 0 ? "+" : "−")\(value(abs(delta))) over range"
    }

    static func dayLabel(_ iso: String) -> String {
        guard let d = ChartDate.parse(iso) else { return iso }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "MMM d"
        return f.string(from: d)
    }
}

struct Vo2MaxTrendCard: View {
    let rows: [StatsPayload.Vo2Row]
    let rangeLabel: String
    var embedded = false

    private func color(_ sport: String) -> Color {
        sport == "cycling" ? Theme.Palette.strain : Theme.Palette.respiration
    }

    /// Rows with a parsed date, for plotting on a real time axis.
    private var plotted: [(row: StatsPayload.Vo2Row, date: Date)] {
        rows.compactMap { r in ChartDate.parse(r.date).map { (r, $0) } }
    }

    var body: some View {
        if let summary = Vo2MaxFormat.summary(rows) {
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    CardLabel("Garmin VO2 max (est.)")
                    Spacer(minLength: 0)
                }
                HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.sm) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(Vo2MaxFormat.value(summary.latest.vo2max))
                            .font(Theme.FontStyle.mono(30, weight: .medium))
                            .foregroundStyle(Theme.Palette.fg0)
                        Text("ml/kg/min")
                            .font(Theme.FontStyle.mono(13))
                            .foregroundStyle(Theme.Palette.fg2)
                    }
                    Spacer(minLength: 0)
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(Vo2MaxFormat.dayLabel(summary.latest.date))
                            .font(Theme.FontStyle.mono(11, weight: .medium))
                            .foregroundStyle(Theme.Palette.fg2)
                        if let delta = summary.delta {
                            Text(Vo2MaxFormat.deltaText(delta))
                                .font(Theme.FontStyle.mono(11))
                                .foregroundStyle(Theme.Palette.fg3)
                        }
                    }
                }
                Text("\(rangeLabel) · \(Vo2MaxFormat.sportLabel(summary.sport))")
                    .font(Theme.FontStyle.sans(13))
                    .foregroundStyle(Theme.Palette.fg3)

                chart

                Text("Garmin's estimate, derived from outdoor runs. It changes in small steps after qualifying sessions and is not a lab test.")
                    .font(Theme.FontStyle.sans(13))
                    .foregroundStyle(Theme.Palette.fg3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .cardChrome(embedded: embedded, padding: Theme.Spacing.lg)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Garmin VO2 max estimate")
            .accessibilityValue(
                "\(Vo2MaxFormat.value(summary.latest.vo2max)) millilitres per kilogram per minute, "
                + Vo2MaxFormat.dayLabel(summary.latest.date)
                + (summary.delta.map { ", " + Vo2MaxFormat.deltaText($0) } ?? "")
            )
        }
    }

    private var chart: some View {
        Chart {
            ForEach(plotted, id: \.row.id) { p in
                LineMark(x: .value("Date", p.date), y: .value("VO2 max", p.row.vo2max),
                         series: .value("Sport", p.row.sport))
                    .foregroundStyle(color(p.row.sport))
                    .lineStyle(StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                    .interpolationMethod(.monotone)
                if plotted.count < 40 {
                    PointMark(x: .value("Date", p.date), y: .value("VO2 max", p.row.vo2max))
                        .symbolSize(18)
                        .foregroundStyle(color(p.row.sport))
                }
            }
        }
        .chartYScale(domain: Vo2MaxFormat.yDomain(rows))
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisValueLabel(format: .dateTime.month(.abbreviated).day())
                    .foregroundStyle(Theme.Palette.fg3)
                    .font(Theme.FontStyle.mono(11))
                AxisGridLine().foregroundStyle(Theme.Palette.borderSubtle)
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 5)) { _ in
                AxisValueLabel().foregroundStyle(Theme.Palette.fg3).font(Theme.FontStyle.mono(11))
                AxisGridLine().foregroundStyle(Theme.Palette.borderSubtle)
            }
        }
        .chartLegend(.hidden)
        .frame(height: 150)
    }
}
