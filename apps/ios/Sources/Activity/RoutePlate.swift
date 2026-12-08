import MapKit
import SwiftUI

extension HeartRateZones {
    /// The zone's color, 1...5.
    static func color(_ zone: Int) -> Color {
        switch zone {
        case ...1: return Theme.Palette.zone1
        case 2: return Theme.Palette.zone2
        case 3: return Theme.Palette.zone3
        case 4: return Theme.Palette.zone4
        default: return Theme.Palette.zone5
        }
    }
}

/// How the plate is laid out for a pose.
struct RoutePlateLayout: Equatable {
    /// Where the route may go (clear of the title).
    var routeInsets: PlateInsets
    /// Text edges the charts and the ruler sit on.
    var textLeading: CGFloat
    var textTrailing: CGFloat
    /// Height of the heart-rate chart.
    var heartRateHeight: CGFloat = 95
    /// The "Average 146 bpm" label sits above the dotted line instead of below.
    var averageLabelAbove = false
    /// Show the plain ground instead of MapKit (snapshots and tests).
    var usesMap = true

    static let rulerHeight: CGFloat = 56
    static let elevationBand: CGFloat = 22
}

/// The hero of a run, left page: MapKit, muted, under the route; the route
/// coloured per segment by heart-rate zone with mile beads and start and end
/// marks; the heart-rate line below it against the average; the elevation as
/// the plate's lower edge; and the pace of each mile along the foot.
struct RoutePlate: View {
    let model: RunDetailModel
    let layout: RoutePlateLayout

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let edgeBase = size.height - RoutePlateLayout.rulerHeight
            let chartBottom = edgeBase - RoutePlateLayout.elevationBand - 36
            let chartTop = chartBottom - layout.heartRateHeight
            ZStack(alignment: .topLeading) {
                Theme.Palette.ground
                if model.hasRoute {
                    routeLayer(size: size, routeBottom: chartTop - 12)
                }
                HeartRateChart(model: model, layout: layout, size: size, top: chartTop, bottom: chartBottom)
                ElevationEdge(model: model, layout: layout, size: size, base: edgeBase)
                PaceRuler(model: model, layout: layout, size: size, top: edgeBase)
            }
            .frame(width: size.width, height: size.height)
            .clipped()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilitySummary)
    }

    private var accessibilitySummary: String {
        var parts = ["Route"]
        if let label = model.averageHrLabel { parts.append(label) }
        if let climb = model.climbLabel { parts.append(climb) }
        if !model.splitPaceLabels.isEmpty {
            parts.append("Splits " + model.splitPaceLabels.joined(separator: ", "))
        }
        return parts.joined(separator: ". ")
    }

    // MARK: Route

    @ViewBuilder
    private func routeLayer(size: CGSize, routeBottom: CGFloat) -> some View {
        let area = CGSize(width: size.width, height: max(1, routeBottom))
        if let projection = RouteProjection.fit(points: model.route, viewport: area, insets: layout.routeInsets) {
            ZStack(alignment: .topLeading) {
                if layout.usesMap {
                    MapUnder(projection: projection, segments: model.segments, route: model.route)
                        .frame(width: area.width, height: area.height)
                    Theme.Palette.ground.opacity(0.3).frame(width: area.width, height: area.height)
                }
                RouteOverlay(model: model, projection: projection, drawsLine: !layout.usesMap)
                    .frame(width: area.width, height: area.height)
            }
            .frame(width: area.width, height: area.height)
            .clipped()
            // The map keeps running under the charts: lines first, plate on top.
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }
}

// MARK: - Map

/// MapKit under the route: muted, flat, no points of interest, and not
/// interactive. The route's segments are drawn with `MapPolyline`, a white
/// casing under each so the line reads on any map.
private struct MapUnder: View {
    let projection: RouteProjection
    let segments: [RouteSegment]
    let route: [RoutePoint]

    var body: some View {
        let region = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: projection.centerLat, longitude: projection.centerLon),
            span: MKCoordinateSpan(latitudeDelta: projection.latitudeDelta, longitudeDelta: projection.longitudeDelta))
        Map(position: .constant(.region(region)), interactionModes: []) {
            ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                MapPolyline(coordinates: segment.points.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) })
                    .stroke(Theme.Palette.canvas, lineWidth: 8)
            }
            ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                MapPolyline(coordinates: segment.points.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) })
                    .stroke(HeartRateZones.color(segment.zone), lineWidth: 4.5)
            }
        }
        .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll, showsTraffic: false))
        .mapControlVisibility(.hidden)
        .allowsHitTesting(false)
    }
}

/// Beads, numbers and the start and end marks, placed by the same projection
/// that framed the map.
private struct RouteOverlay: View {
    let model: RunDetailModel
    let projection: RouteProjection
    /// Draw the coloured line too (the map-free plate used by snapshots).
    let drawsLine: Bool

    var body: some View {
        let center = centroid
        ZStack(alignment: .topLeading) {
            if drawsLine {
                Canvas { context, _ in
                    for segment in model.segments {
                        var path = Path()
                        for (i, p) in segment.points.enumerated() {
                            let point = projection.project(p)
                            if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
                        }
                        context.stroke(path, with: .color(Theme.Palette.canvas),
                                       style: StrokeStyle(lineWidth: 8, lineCap: .round, lineJoin: .round))
                    }
                    for segment in model.segments {
                        var path = Path()
                        for (i, p) in segment.points.enumerated() {
                            let point = projection.project(p)
                            if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
                        }
                        context.stroke(path, with: .color(HeartRateZones.color(segment.zone)),
                                       style: StrokeStyle(lineWidth: 4.5, lineCap: .round, lineJoin: .round))
                    }
                }
            }
            ForEach(model.beads, id: \.index) { bead in
                let at = projection.project(bead.point)
                Circle().fill(Theme.Palette.canvas).frame(width: 7, height: 7).position(at)
                Text("\(bead.index)")
                    .typeRole(.chartLabel)
                    .foregroundStyle(Theme.Palette.ink2)
                    .position(label(for: at, away: center))
            }
            if let start = model.route.first {
                Circle().fill(Theme.Palette.canvas).overlay(Circle().stroke(Theme.Palette.ink, lineWidth: 3))
                    .frame(width: 15, height: 15).position(projection.project(start))
            }
            if let end = model.route.last {
                Circle().fill(Theme.Palette.ink).overlay(Circle().stroke(Theme.Palette.canvas, lineWidth: 2.5))
                    .frame(width: 17, height: 17).position(projection.project(end))
            }
        }
        .allowsHitTesting(false)
    }

    private var centroid: CGPoint {
        guard !model.route.isEmpty else { return .zero }
        let pts = model.route.map(projection.project)
        return CGPoint(x: pts.map(\.x).reduce(0, +) / CGFloat(pts.count), y: pts.map(\.y).reduce(0, +) / CGFloat(pts.count))
    }

    /// The number sits beside its bead, pushed out away from the middle of the route.
    private func label(for bead: CGPoint, away center: CGPoint) -> CGPoint {
        let dx = bead.x - center.x, dy = bead.y - center.y
        let length = max(1, (dx * dx + dy * dy).squareRoot())
        return CGPoint(x: bead.x + dx / length * 17, y: bead.y + dy / length * 17)
    }
}

// MARK: - Heart rate

/// The heart-rate line, in zone colours, against the dotted average. The
/// plot runs between the text edges; the average rule bleeds across the plate.
struct HeartRateChart: View {
    let model: RunDetailModel
    let layout: RoutePlateLayout
    let size: CGSize
    let top: CGFloat
    let bottom: CGFloat

    var body: some View {
        let samples = model.profile.heartRate
        ZStack(alignment: .topLeading) {
            if samples.count >= 2, let maxHr = model.maxHr {
                let values = samples.map(\.value) + (model.averageHr.map { [$0] } ?? [])
                let low = values.min() ?? 0, high = max(values.max() ?? 1, low + 1)
                let plotWidth = layout.textTrailing - layout.textLeading
                let y: (Double) -> CGFloat = { bottom - CGFloat(($0 - low) / (high - low)) * (bottom - top) }
                let point: (RunProfile.Sample) -> CGPoint = {
                    CGPoint(x: layout.textLeading + CGFloat($0.x) * plotWidth, y: y($0.value))
                }
                Canvas { context, _ in
                    var run: [CGPoint] = []
                    var zone = HeartRateZones.zone(bpm: samples[0].value, maxHr: maxHr)
                    func flush() {
                        guard run.count >= 2 else { run = []; return }
                        var path = Path()
                        path.addLines(run)
                        context.stroke(path, with: .color(HeartRateZones.color(zone)),
                                       style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                        run = []
                    }
                    for sample in samples {
                        let next = HeartRateZones.zone(bpm: sample.value, maxHr: maxHr)
                        let p = point(sample)
                        if next != zone {
                            run.append(p)
                            flush()
                            zone = next
                        }
                        run.append(p)
                    }
                    flush()
                    if let avg = model.averageHr {
                        var rule = Path()
                        rule.move(to: CGPoint(x: 0, y: y(avg)))
                        rule.addLine(to: CGPoint(x: size.width, y: y(avg)))
                        context.stroke(rule, with: .color(Theme.Palette.ink3),
                                       style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [0.1, 6]))
                    }
                }
                if let label = model.averageHrLabel, let avg = model.averageHr {
                    Text(label)
                        .typeRole(.chartLabel)
                        .foregroundStyle(Theme.Palette.ink2)
                        .lineLimit(1)
                        .frame(width: plotWidth, alignment: layout.averageLabelAbove ? .leading : .trailing)
                        .offset(x: layout.textLeading, y: y(avg) + (layout.averageLabelAbove ? -26 : 8))
                }
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Elevation

/// The plate's lower edge: the elevation profile, canvas-coloured below, so
/// the ground ends in the shape of the hills the run climbed.
struct ElevationEdge: View {
    let model: RunDetailModel
    let layout: RoutePlateLayout
    let size: CGSize
    /// Y where the ground ends at the lowest point.
    let base: CGFloat

    var body: some View {
        let band = RoutePlateLayout.elevationBand
        let samples = model.profile.altitude
        ZStack(alignment: .topLeading) {
            Canvas { context, _ in
                var path = Path()
                path.move(to: CGPoint(x: 0, y: size.height))
                if samples.count >= 2 {
                    let lo = samples.map(\.value).min() ?? 0
                    let hi = max(samples.map(\.value).max() ?? 1, lo + 1)
                    let plotWidth = layout.textTrailing - layout.textLeading
                    path.addLine(to: CGPoint(x: 0, y: base - 2))
                    for s in samples {
                        let x = layout.textLeading + CGFloat(s.x) * plotWidth
                        path.addLine(to: CGPoint(x: x, y: base - 2 - CGFloat((s.value - lo) / (hi - lo)) * band))
                    }
                    path.addLine(to: CGPoint(x: size.width, y: base - 2))
                } else {
                    path.addLine(to: CGPoint(x: 0, y: base))
                    path.addLine(to: CGPoint(x: size.width, y: base))
                }
                path.addLine(to: CGPoint(x: size.width, y: size.height))
                path.closeSubpath()
                context.fill(path, with: .color(Theme.Palette.canvas))
            }
            if let climb = model.climbLabel {
                Text(climb)
                    .typeRole(.chartLabel)
                    .foregroundStyle(Theme.Palette.ink2)
                    .frame(width: layout.textTrailing - layout.textLeading, alignment: .trailing)
                    .offset(x: layout.textLeading, y: base - band - 28)
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Pace ruler

/// The pace of each mile, under the edge, between dotted ticks.
struct PaceRuler: View {
    let model: RunDetailModel
    let layout: RoutePlateLayout
    let size: CGSize
    let top: CGFloat

    var body: some View {
        let edges = model.splitEdges
        let width = layout.textTrailing - layout.textLeading
        ZStack(alignment: .topLeading) {
            if !edges.isEmpty {
                Canvas { context, _ in
                    for edge in edges {
                        let x = layout.textLeading + CGFloat(edge) * width
                        var tick = Path()
                        tick.move(to: CGPoint(x: x, y: top + 2))
                        tick.addLine(to: CGPoint(x: x, y: size.height))
                        context.stroke(tick, with: .color(Theme.Palette.ink3),
                                       style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [0.1, 5]))
                    }
                }
                let narrow = (edges.first ?? 1) * width < 90
                ForEach(Array(model.splitPaceLabels.enumerated()), id: \.offset) { i, label in
                    let from = i == 0 ? 0 : edges[i - 1]
                    let x = layout.textLeading + CGFloat(from) * width + (i == 0 ? 0 : 12)
                    Text(i == 0 && !narrow ? "\(label) \(model.paceUnit)" : label)
                        .typeRole(.chartLabel)
                        .foregroundStyle(Theme.Palette.ink2)
                        .lineLimit(1)
                        .fixedSize()
                        .offset(x: x, y: top + 18)
                }
            }
        }
        .allowsHitTesting(false)
    }
}
