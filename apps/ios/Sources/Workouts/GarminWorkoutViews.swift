import SwiftUI
import Charts
import MapKit

// Garmin sections of the workout detail screen. Each is hidden when its data is
// absent, so a workout without a linked Garmin activity renders exactly as
// before. Map: MapKit (Apple's own tiles, no third-party tile source or new
// dependency). The route is the athlete's own GPS track: it is drawn here only
// and never logged.

extension WorkoutSourceKind {
    var color: Color {
        switch self {
        case .whoop: return Theme.Palette.brandStrain
        case .healthkit: return Theme.Palette.info
        case .garmin: return Theme.Palette.sleepDeep
        }
    }
}

/// Small origin chip ("Whoop", "Apple Health", "Garmin"), for list rows.
struct WorkoutSourceChip: View {
    let kind: WorkoutSourceKind

    var body: some View {
        HStack(spacing: 4) {
            Circle().fill(kind.color).frame(width: 5, height: 5)
            Text(kind.label)
                .font(Theme.FontStyle.sans(10, weight: .semibold))
                .foregroundStyle(Theme.Palette.fg1)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(kind.color.opacity(0.12), in: Capsule())
        .overlay(Capsule().strokeBorder(kind.color.opacity(0.3), lineWidth: 1))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(kind.label)
    }
}

private struct GarminCardHeader: View {
    let title: String
    var subtitle: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(Theme.FontStyle.sans(10, weight: .semibold))
                .tracking(0.7)
                .foregroundStyle(Theme.Palette.fg2)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            if let subtitle {
                Text(subtitle)
                    .font(Theme.FontStyle.mono(10))
                    .foregroundStyle(Theme.Palette.fg3)
            }
        }
    }
}

// MARK: - Route map

struct GarminRouteSection: View {
    let route: GarminWorkout.Route

    var body: some View {
        if let frame = GarminFormat.routeFrame(route) {
            let coords = GarminFormat.validPoints(route).map {
                CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon)
            }
            let region = MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: frame.centerLat, longitude: frame.centerLon),
                span: MKCoordinateSpan(latitudeDelta: frame.spanLat, longitudeDelta: frame.spanLon)
            )
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                GarminCardHeader(title: "ROUTE", subtitle: "Garmin GPS · Apple Maps")
                Map(initialPosition: .region(region), interactionModes: []) {
                    MapPolyline(coordinates: coords)
                        .stroke(Theme.Palette.strain, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                    if let start = coords.first {
                        Annotation("Start", coordinate: start, anchor: .center) {
                            Circle().fill(Theme.Palette.recovery).frame(width: 12, height: 12)
                                .overlay(Circle().strokeBorder(.white, lineWidth: 2))
                        }
                    }
                    if let end = coords.last {
                        Annotation("Finish", coordinate: end, anchor: .center) {
                            Circle().fill(Theme.Palette.brandStrain).frame(width: 12, height: 12)
                                .overlay(Circle().strokeBorder(.white, lineWidth: 2))
                        }
                    }
                }
                .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll))
                .frame(height: 220)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Route map")
            }
            .glassCard(padding: Theme.Spacing.md)
        }
    }
}

// MARK: - Pace / elevation / cadence / stride

struct GarminChartsSection: View {
    let series: GarminWorkout.Series

    var body: some View {
        let charts = GarminFormat.Channel.allCases.compactMap { GarminFormat.chart(series, $0) }
        if !charts.isEmpty {
            VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                GarminCardHeader(title: "PACE & FORM", subtitle: "Garmin")
                ForEach(charts, id: \.channel) { chart in
                    GarminChannelChart(chart: chart)
                }
            }
            .glassCard(padding: Theme.Spacing.md)
        }
    }
}

private struct GarminChannelChart: View {
    let chart: GarminFormat.ChannelChart

    private var channel: GarminFormat.Channel { chart.channel }
    private var isPace: Bool { channel == .pace }
    private var color: Color {
        switch channel {
        case .pace: return Theme.Palette.hrv
        case .elevation: return Theme.Palette.recovery
        case .cadence: return Theme.Palette.respiration
        case .stride: return Theme.Palette.ai
        }
    }

    /// Pace is plotted negated so faster (smaller) sits on top without a
    /// reversed scale; axis labels undo the sign.
    private func plotted(_ v: Double) -> Double { isPace ? -v : v }

    private var yDomain: ClosedRange<Double> {
        isPace
            ? plotted(chart.domain.upperBound)...plotted(chart.domain.lowerBound)
            : chart.domain
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(channel.title)
                    .font(Theme.FontStyle.sans(12, weight: .medium))
                    .foregroundStyle(Theme.Palette.fg1)
                Spacer()
                Text("avg \(channel.format(chart.average)) \(channel.unit)")
                    .font(Theme.FontStyle.mono(10.5))
                    .foregroundStyle(Theme.Palette.fg3)
            }
            Chart {
                ForEach(chart.points) { p in
                    LineMark(x: .value("Time", p.t), y: .value(channel.title, plotted(p.value)),
                             series: .value("Segment", p.segment))
                        .foregroundStyle(color)
                        .lineStyle(StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
                }
            }
            .chartYScale(domain: yDomain)
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 5)) { value in
                    if let secs = value.as(Double.self) {
                        AxisValueLabel { Text(GarminFormat.elapsedAxis(secs)) }
                            .foregroundStyle(Theme.Palette.fg3)
                            .font(Theme.FontStyle.mono(9.5))
                    }
                    AxisGridLine().foregroundStyle(Theme.Palette.borderSubtle)
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                    if let v = value.as(Double.self) {
                        AxisValueLabel { Text(channel.format(plotted(v))) }
                            .foregroundStyle(Theme.Palette.fg3)
                            .font(Theme.FontStyle.mono(9.5))
                    }
                    AxisGridLine().foregroundStyle(Theme.Palette.borderSubtle)
                }
            }
            .frame(height: 110)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(channel.title) chart")
        .accessibilityValue("average \(channel.format(chart.average)) \(channel.unit)")
    }
}

// MARK: - Splits

struct GarminSplitsSection: View {
    let laps: [GarminWorkout.Lap]

    var body: some View {
        let rows = GarminFormat.splitRows(laps)
        if !rows.isEmpty {
            let hasCadence = rows.contains { $0.cadence != "—" }
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                GarminCardHeader(title: "SPLITS", subtitle: "Garmin · \(rows.count) \(rows.count == 1 ? "lap" : "laps")")
                Grid(alignment: .trailing, horizontalSpacing: 10, verticalSpacing: 7) {
                    GridRow {
                        header("Lap", leading: true)
                        header("km")
                        header("Time")
                        header("Pace")
                        header("HR")
                        header("Elev")
                        if hasCadence { header("Cad") }
                    }
                    Divider().gridCellUnsizedAxes(.horizontal)
                    ForEach(rows) { r in
                        GridRow {
                            cell("\(r.lap)", leading: true, fastest: r.isFastest)
                            cell(r.distance, fastest: r.isFastest)
                            cell(r.time, fastest: r.isFastest)
                            cell(r.pace, fastest: r.isFastest)
                            cell(r.hr, fastest: r.isFastest)
                            cell(r.elevation, fastest: r.isFastest)
                            if hasCadence { cell(r.cadence, fastest: r.isFastest) }
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                Text("Fastest lap highlighted. Pace per km.")
                    .font(Theme.FontStyle.mono(9.5))
                    .foregroundStyle(Theme.Palette.fg3)
            }
            .glassCard(padding: Theme.Spacing.md)
        }
    }

    private func header(_ text: String, leading: Bool = false) -> some View {
        Text(text)
            .font(Theme.FontStyle.sans(9, weight: .semibold))
            .foregroundStyle(Theme.Palette.fg3)
            .frame(maxWidth: .infinity, alignment: leading ? .leading : .trailing)
    }

    private func cell(_ text: String, leading: Bool = false, fastest: Bool) -> some View {
        Text(text)
            .font(Theme.FontStyle.mono(11, weight: fastest ? .semibold : .regular))
            .foregroundStyle(fastest ? Theme.Palette.recovery : Theme.Palette.fg1)
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity, alignment: leading ? .leading : .trailing)
    }
}

// MARK: - Run metrics

struct GarminRunMetricsSection: View {
    let extras: GarminWorkout.Extras?
    let session: GarminWorkout.Session?

    private let columns = [
        GridItem(.flexible(), spacing: Theme.Spacing.sm, alignment: .topLeading),
        GridItem(.flexible(), spacing: Theme.Spacing.sm, alignment: .topLeading),
    ]

    var body: some View {
        let items = GarminFormat.metricItems(extras: extras, session: session)
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                GarminCardHeader(title: "RUN METRICS", subtitle: "Garmin")
                // Cells with a long message take the full row; the rest pair up.
                let wide = items.filter(\.wide)
                let narrow = items.filter { !$0.wide }
                VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                    ForEach(wide) { metric($0) }
                    LazyVGrid(columns: columns, alignment: .leading, spacing: Theme.Spacing.md) {
                        ForEach(narrow) { metric($0) }
                    }
                }
            }
            .glassCard(padding: Theme.Spacing.md)
        }
    }

    private func metric(_ item: GarminFormat.MetricItem) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(item.label.uppercased())
                .font(Theme.FontStyle.sans(9, weight: .semibold))
                .tracking(0.4)
                .foregroundStyle(Theme.Palette.fg3)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(item.value)
                    .font(Theme.FontStyle.display(18, weight: .medium))
                    .foregroundStyle(Theme.Palette.fg0)
                    .monospacedDigit()
                if let unit = item.unit {
                    Text(unit)
                        .font(Theme.FontStyle.mono(10))
                        .foregroundStyle(Theme.Palette.fg3)
                }
            }
            if let sub = item.sub {
                Text(sub)
                    .font(Theme.FontStyle.mono(9))
                    .foregroundStyle(Theme.Palette.fg3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Garmin HR zones

struct GarminZonesSection: View {
    let seconds: [Double]

    var body: some View {
        if GarminFormat.hasZones(seconds) {
            let zones = seconds.prefix(5).map { max(0, $0) }
            let total = zones.reduce(0, +)
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                GarminCardHeader(title: "HR ZONES", subtitle: "from Garmin · \(GarminFormat.clock(total)) in zones")

                GeometryReader { geo in
                    HStack(spacing: 0) {
                        ForEach(0..<5, id: \.self) { i in
                            Rectangle()
                                .fill(WD.zoneColors[i + 1])
                                .frame(width: geo.size.width * zones[i] / total)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Theme.Palette.borderSubtle, lineWidth: 1))
                }
                .frame(height: 14)

                VStack(spacing: 6) {
                    ForEach(0..<5, id: \.self) { i in
                        HStack(spacing: 8) {
                            RoundedRectangle(cornerRadius: 2)
                                .fill(WD.zoneColors[i + 1])
                                .frame(width: 8, height: 8)
                            Text("Z\(i + 1)")
                                .font(Theme.FontStyle.mono(10.5, weight: .medium))
                                .foregroundStyle(Theme.Palette.fg1)
                            Spacer()
                            Text(GarminFormat.clock(zones[i]))
                                .font(Theme.FontStyle.mono(10.5))
                                .foregroundStyle(Theme.Palette.fg2)
                            Text("\(Int((zones[i] / total * 100).rounded()))%")
                                .font(Theme.FontStyle.mono(10.5, weight: .medium))
                                .foregroundStyle(Theme.Palette.fg3)
                                .fixedSize()
                                .frame(minWidth: 38, alignment: .trailing)
                        }
                    }
                }
            }
            .glassCard(padding: Theme.Spacing.md)
        }
    }
}
