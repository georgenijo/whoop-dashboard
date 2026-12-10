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
    /// Show the plain ground instead of MapKit (snapshots and tests).
    var usesMap = true
    /// The title sits on the plate: the map fades out under this rectangle
    /// (plate coordinates), so its labels never run through the words.
    var titleClear: CGRect?
    /// The map fades into the ground over this many points at the top.
    var topFade: CGFloat = 0

    static let rulerHeight: CGFloat = 56
    static let elevationBand: CGFloat = 22
    /// Between the foot of the heart-rate chart and the elevation band.
    static let chartToEdge: CGFloat = 36
    /// Between the map area's foot and the top of the heart-rate chart.
    static let routeGap: CGFloat = 12
    /// Folded, the route stands this far under the plate's top, and this far
    /// (plus `routeGap`) above the heart-rate chart: the plate is cut to the
    /// route's own height, so no grey is left above or below it and the whole
    /// chart is on the first screen.
    static let foldedRouteTop: CGFloat = 24
    static let foldedRouteBottom: CGFloat = 16

    /// The folded plate's height for a route that stands `routeFit` tall:
    /// the route and its margins, the chart, the elevation band and the ruler.
    static func foldedPlateHeight(routeFit: CGFloat, heartRateHeight: CGFloat = 95) -> CGFloat {
        foldedRouteTop + routeFit + foldedRouteBottom + routeGap + heartRateHeight + chartToEdge + elevationBand
            + rulerHeight
    }
    /// The map dissolves into the plate over this many points at the bottom
    /// (eased, with a progressive blur), so it never ends on an edge. It is
    /// capped at `maxFadeShare` of the map's height, and the Maps logo and
    /// Legal sit just above it. Portrait uses less, so the logo clears the
    /// title block above it.
    var bottomFade: CGFloat = 150
    /// The most of the map's height the bottom fade may take.
    static let maxFadeShare: CGFloat = 0.4

    /// The fade's length on a map `height` tall.
    func bottomFade(forMapHeight height: CGFloat) -> CGFloat {
        min(bottomFade, max(height, 1) * Self.maxFadeShare)
    }

    /// Opacity of a smooth fade `t` of the way along it (0 at its start, 1 at
    /// its end): smoothstep, so it has no visible start or end. A linear ramp
    /// shows as a band.
    static func eased(_ t: CGFloat) -> CGFloat {
        let c = min(max(t, 0), 1)
        return c * c * (3 - 2 * c)
    }

    /// Gradient stops for a fade from opaque to clear (or clear to opaque, `rising`) over `from ... to`
    /// (fractions of the height), eased.
    static func fadeOutStops(from start: CGFloat, to end: CGFloat, steps: Int = 12, rising: Bool = false) -> [Gradient.Stop] {
        (0...steps).map { i in
            let t = CGFloat(i) / CGFloat(steps)
            return .init(color: .black.opacity(Double(rising ? eased(t) : 1 - eased(t))), location: start + (end - start) * t)
        }
    }
    /// The route's casing and line, in points.
    static let routeCasing: CGFloat = 8
    static let routeLine: CGFloat = 4.5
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
            let chartBottom = edgeBase - RoutePlateLayout.elevationBand - RoutePlateLayout.chartToEdge
            let chartTop = chartBottom - layout.heartRateHeight
            ZStack(alignment: .topLeading) {
                Theme.Palette.plate
                if model.hasRoute {
                    routeLayer(size: size, routeBottom: chartTop - RoutePlateLayout.routeGap)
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
        #if DEBUG
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
            UIProbe.shared.record("plate", String(format: "x=%.1f w=%.1f", frame.minX, frame.width))
        }
        #endif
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
                    // The map and its wash fade into the ground; the route is
                    // drawn above both, in its own colours.
                    let fade = layout.bottomFade(forMapHeight: area.height)
                    ZStack(alignment: .topLeading) {
                        MapUnder(projection: projection, textLeading: layout.textLeading, bottomFade: fade)
                            .frame(width: area.width, height: area.height)
                        // The map softens as it dissolves: a material, eased in
                        // over the fade, blurs what lies under it.
                        Rectangle().fill(.thinMaterial)
                            .frame(width: area.width, height: area.height)
                            .mask { blurRamp(size: area, fade: fade) }
                        Theme.Palette.plate.opacity(0.3).frame(width: area.width, height: area.height)
                    }
                    .mask { fadeMask(size: area) }
                }
                RouteOverlay(model: model, projection: projection, layout: layout)
                    .frame(width: area.width, height: area.height)
            }
            .frame(width: area.width, height: area.height)
            .clipped()
            // The map keeps running under the charts: lines first, plate on top.
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    /// Clear until the bottom fade begins, then eased up to full: where the
    /// material over the map (its blur) comes in.
    private func blurRamp(size: CGSize, fade: CGFloat) -> some View {
        let h = max(size.height, 1)
        let start = 1 - fade / h
        return Rectangle().fill(LinearGradient(
            stops: [.init(color: .clear, location: 0)] + RoutePlateLayout.fadeOutStops(from: start, to: 1, rising: true),
            startPoint: .top, endPoint: .bottom))
    }

    /// Opaque in the middle, clear at the bottom (and at the top, and under the title).
    private func fadeMask(size: CGSize) -> some View {
        let h = max(size.height, 1)
        let top = min(layout.topFade / h, RoutePlateLayout.maxFadeShare)
        let bottom = layout.bottomFade(forMapHeight: h) / h
        // Eased both ways: smoothstep stops, never a straight ramp.
        let topStops: [Gradient.Stop] = top > 0
            ? RoutePlateLayout.fadeOutStops(from: 0, to: top).reversed().map {
                .init(color: $0.color, location: top - $0.location)
            }
            : [.init(color: .black, location: 0)]
        return Rectangle()
            .fill(LinearGradient(
                stops: topStops + RoutePlateLayout.fadeOutStops(from: 1 - bottom, to: 1),
                startPoint: .top, endPoint: .bottom))
            .overlay(alignment: .topLeading) {
                if let r = layout.titleClear {
                    Rectangle().fill(Color.black)
                        .frame(width: r.width, height: r.height)
                        .blur(radius: 18)
                        .offset(x: r.minX, y: r.minY)
                        .blendMode(.destinationOut)
                }
            }
            .compositingGroup()
    }
}

// MARK: - Map

/// MapKit under the route: muted, flat, no points of interest, and not
/// interactive. It carries no route of its own: the line is drawn above the
/// map and its wash, so its colours are the zone colours exactly.
struct MapUnder: View {
    let projection: RouteProjection
    /// The text edge the Maps attribution is inset to.
    let textLeading: CGFloat
    /// The attribution sits above the plate's bottom fade.
    let bottomFade: CGFloat
    /// Where MapKit puts the attribution by default, from the leading edge.
    static let attributionMargin: CGFloat = 11
    /// The Maps logo and "Legal" together, as MapKit draws them, with a
    /// little air: what a route drawn above the map must not cover.
    static let attributionSize = CGSize(width: 92, height: 24)
    /// The attribution's foot stands this far above the map's safe area.
    static let attributionLift: CGFloat = 3

    /// Where the attribution sits on a map `height` tall whose attribution is
    /// inset to `textLeading` and raised above a `bottomFade`.
    static func attributionFrame(textLeading: CGFloat, bottomFade: CGFloat, height: CGFloat) -> CGRect {
        CGRect(x: textLeading - Theme.Spacing.xxs,
               y: height - bottomFade - attributionLift - attributionSize.height,
               width: attributionSize.width, height: attributionSize.height)
    }

    /// The safe-area padding that moves the attribution onto the text edge and
    /// above the fade.
    var insets: EdgeInsets {
        EdgeInsets(top: 0, leading: max(0, textLeading - Self.attributionMargin),
                   bottom: bottomFade, trailing: 0)
    }

    /// MapKit fits a region into the map's safe area, so padding the attribution
    /// in also moves the camera. The region is the one that, fitted into the
    /// padded rectangle, puts every coordinate exactly where `projection` (which
    /// fits the whole plate) puts it, so the route above the map lines up.
    static func region(for projection: RouteProjection, insets: EdgeInsets) -> MKCoordinateRegion {
        let size = projection.viewport
        let width = size.width - insets.leading - insets.trailing
        let height = size.height - insets.top - insets.bottom
        let cx = insets.leading + width / 2, cy = insets.top + height / 2
        let perDegree = projection.pointsPerDegree
        let longitudePerPoint = 1 / (perDegree * max(projection.cosLat, 1e-6))
        return MKCoordinateRegion(
            center: CLLocationCoordinate2D(
                latitude: projection.centerLat - Double(cy - size.height / 2) / perDegree,
                longitude: projection.centerLon + Double(cx - size.width / 2) * longitudePerPoint),
            span: MKCoordinateSpan(latitudeDelta: Double(height) / perDegree,
                                   longitudeDelta: Double(width) * longitudePerPoint))
    }

    var body: some View {
        let region = Self.region(for: projection, insets: insets)
        Map(position: .constant(.region(region)), interactionModes: []) {}
        .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll, showsTraffic: false))
        .mapControlVisibility(.hidden)
        // The Maps logo and Legal sit on the text edge, above the fade.
        .safeAreaPadding(insets)
        .allowsHitTesting(false)
    }
}

/// The route's line, beads, numbers and the start and end marks, placed by the
/// same projection that framed the map. Drawn above the map and its wash.
private struct RouteOverlay: View {
    let model: RunDetailModel
    let projection: RouteProjection
    let layout: RoutePlateLayout

    var body: some View {
        let projected = model.route.map(projection.project)
        ZStack(alignment: .topLeading) {
            Canvas { context, size in
                let style = { (width: CGFloat) in StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round) }
                if layout.usesMap {
                    // Apple's attribution stays legible: where the route
                    // crosses the Maps logo and Legal, the line passes under
                    // them, as a road passes under its label.
                    let attribution = MapUnder.attributionFrame(
                        textLeading: layout.textLeading, bottomFade: layout.bottomFade(forMapHeight: size.height),
                        height: size.height)
                    var around = Path(CGRect(origin: .zero, size: size))
                    around.addRoundedRect(in: attribution, cornerSize: CGSize(width: 6, height: 6))
                    context.clip(to: around, style: FillStyle(eoFill: true))
                }
                func path(_ segment: RouteSegment) -> Path {
                    var path = Path()
                    for (i, p) in segment.points.enumerated() {
                        let point = projection.project(p)
                        if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
                    }
                    return path
                }
                for segment in model.segments {
                    context.stroke(path(segment), with: .color(Theme.Palette.canvas),
                                   style: style(RoutePlateLayout.routeCasing))
                }
                for segment in model.segments {
                    context.stroke(path(segment), with: .color(HeartRateZones.color(segment.zone)),
                                   style: style(RoutePlateLayout.routeLine))
                }
            }
            ForEach(model.beads, id: \.index) { bead in
                let at = projection.project(bead.point)
                Circle().fill(Theme.Palette.canvas).frame(width: 7, height: 7).position(at)
                Text("\(bead.index)")
                    .typeRole(.chartLabel)
                    .foregroundStyle(Theme.Palette.ink2)
                    .position(Self.numeral(for: at, route: projected, leading: layout.textLeading,
                                           trailing: layout.textTrailing))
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

    /// How far a mile's number sits from its bead, along the route's normal.
    static let numeralOffset: CGFloat = 15

    /// The number sits 15 pt from its bead along the path's normal, on the
    /// side with more room (farther from the rest of the route), and never
    /// outside the text edges.
    static func numeral(for bead: CGPoint, route: [CGPoint], leading: CGFloat, trailing: CGFloat) -> CGPoint {
        guard route.count >= 2, let index = route.indices.min(by: { distance(route[$0], bead) < distance(route[$1], bead) })
        else { return bead }
        let a = route[max(0, index - 5)], b = route[min(route.count - 1, index + 5)]
        let length = max(distance(a, b), 0.001)
        let normal = CGPoint(x: -(b.y - a.y) / length, y: (b.x - a.x) / length)
        let candidates = [CGPoint(x: bead.x + normal.x * numeralOffset, y: bead.y + normal.y * numeralOffset),
                          CGPoint(x: bead.x - normal.x * numeralOffset, y: bead.y - normal.y * numeralOffset)]
        // Room: the distance to the nearest part of the route that is not this stretch.
        let others = route.filter { distance($0, bead) > numeralOffset * 1.6 }
        func room(_ p: CGPoint) -> CGFloat { others.map { distance($0, p) }.min() ?? .infinity }
        let best = room(candidates[0]) >= room(candidates[1]) ? candidates[0] : candidates[1]
        return CGPoint(x: min(max(best.x, leading + 6), trailing - 6), y: max(best.y, 10))
    }

    private static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        ((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y)).squareRoot()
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

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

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
                    // Beside the dotted rule, in whichever span the line
                    // stays out of, as the ground of a session with no route
                    // places it: never drawn through the line.
                    let spot = HeartRateGround.labelSpot(
                        size: LandformShape.chartLabelSize(label, dynamicTypeSize), line: samples.map(point),
                        ruleY: y(avg), textLeading: layout.textLeading, textTrailing: layout.textTrailing,
                        limits: top - 24 ... bottom + 24)
                    Text(label)
                        .typeRole(.chartLabel)
                        .foregroundStyle(Theme.Palette.ink2)
                        .lineLimit(1)
                        .fixedSize()
                        .frame(width: spot.width, alignment: spot.trailing ? .trailing : .leading)
                        .offset(x: spot.trailing ? layout.textTrailing - spot.width : layout.textLeading, y: spot.y)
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
    /// The first mile carries its unit ("13:31 /mi") when it is at least this wide.
    static let unitThreshold: CGFloat = 62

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
                let narrow = (edges.first ?? 1) * width < Self.unitThreshold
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

// MARK: - A session with no route

/// The landform of a session with no route: the heart-rate curve filled with
/// `ground`, a band along the bottom of the left page. The line keeps its
/// zone colours; the average is the dotted rule, and its label reads on
/// either the ground or the canvas.
///
/// The curve runs between the text edges and bleeds flat to both sides of
/// the frame.
struct HeartRateGround: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let model: RunDetailModel
    let textLeading: CGFloat
    let textTrailing: CGFloat
    let size: CGSize

    /// The ground is at least this thick at the lowest heart rate.
    static let floor: CGFloat = 58
    /// This ground's own floor: taller where a bottom bar covers its foot.
    var floor: CGFloat = HeartRateGround.floor
    /// How wide the trailing end eases down to its foot, where the frame
    /// stops at the fold band (`LandformShape.addTrailingEnd`).
    var trailingEase: CGFloat = 0

    /// The extent of y the line covers between two x, with the line's
    /// segments followed across the ends of the span, not only its samples:
    /// a line can cross a label between two readings. Nil when the line does
    /// not reach the span.
    static func lineExtent(_ line: [CGPoint], from x0: CGFloat, to x1: CGFloat) -> ClosedRange<CGFloat>? {
        var low = CGFloat.infinity, high = -CGFloat.infinity
        func take(_ y: CGFloat) { low = min(low, y); high = max(high, y) }
        for point in line where point.x >= x0 && point.x <= x1 { take(point.y) }
        for (a, b) in zip(line, line.dropFirst()) where b.x > a.x {
            for edge in [x0, x1] where edge > a.x && edge < b.x {
                take(a.y + (b.y - a.y) * (edge - a.x) / (b.x - a.x))
            }
        }
        return low <= high ? low ... high : nil
    }

    /// Where the average's label goes. First the four places beside the
    /// dotted line (above or below it, at the left or right text edge),
    /// whichever the heart-rate line stays out of. When the line runs through
    /// all four, the label moves off the rule to the nearest band the line
    /// leaves free at either edge: above its highest point there, or below its
    /// lowest, inside `limits` (the ground's frame).
    /// `size` is the label as drawn (`LandformShape.chartLabelSize`), so the
    /// corners it is tried in grow with the text size.
    static func labelSpot(size: CGSize, line: [CGPoint], ruleY: CGFloat, textLeading: CGFloat,
                          textTrailing: CGFloat, limits: ClosedRange<CGFloat>? = nil)
        -> (width: CGFloat, trailing: Bool, y: CGFloat) {
        let width = min(size.width, textTrailing - textLeading), height = size.height
        let above = ruleY - height - Theme.Spacing.xxs, below = ruleY + Theme.Spacing.xxs
        func extent(trailing: Bool) -> ClosedRange<CGFloat>? {
            let x0 = trailing ? textTrailing - width : textLeading
            return lineExtent(line, from: x0 - 6, to: x0 + width + 6)
        }
        func isClear(_ y: CGFloat, _ extent: ClosedRange<CGFloat>?) -> Bool {
            guard let extent else { return true }
            return extent.upperBound < y - 4 || extent.lowerBound > y + height + 4
        }
        let extents = [false: extent(trailing: false), true: extent(trailing: true)]
        for (trailing, y) in [(false, above), (true, above), (false, below), (true, below)]
        where isClear(y, extents[trailing] ?? nil) {
            return (width, trailing, y)
        }
        // Off the rule: clear of the line by 6 pt, and never back onto the rule.
        var best: (trailing: Bool, y: CGFloat, distance: CGFloat)?
        for trailing in [false, true] {
            guard let extent = extents[trailing] ?? nil else { continue }
            let options = [(min(above, extent.lowerBound - height - 6), above),
                           (max(below, extent.upperBound + 6), below)]
            for (y, home) in options where limits.map({ y >= $0.lowerBound && y + height <= $0.upperBound }) ?? true {
                let distance = abs(y - home)
                if best.map({ distance < $0.distance }) ?? true { best = (trailing, y, distance) }
            }
        }
        if let best { return (width, best.trailing, best.y) }
        return (width, false, above)
    }

    var body: some View {
        let samples = model.profile.heartRate
        ZStack(alignment: .topLeading) {
            if samples.count >= 2, let maxHr = model.maxHr {
                let values = samples.map(\.value) + (model.averageHr.map { [$0] } ?? [])
                let rawLow = values.min() ?? 0, rawHigh = max(values.max() ?? 1, rawLow + 1)
                let low = rawLow - (rawHigh - rawLow) * LandformShape.scalePaddingBelow
                let high = rawHigh + (rawHigh - rawLow) * LandformShape.scalePaddingAbove
                let band = size.height - 10
                let y: (Double) -> CGFloat = {
                    size.height - (floor + CGFloat(($0 - low) / (high - low)) * (band - floor))
                }
                let plotWidth = textTrailing - textLeading
                let point: (RunProfile.Sample) -> CGPoint = { CGPoint(x: textLeading + CGFloat($0.x) * plotWidth, y: y($0.value)) }
                let line = samples.map(point)
                let area = Path { p in
                    p.move(to: CGPoint(x: 0, y: size.height))
                    p.addLine(to: CGPoint(x: 0, y: line[0].y))
                    for point in line { p.addLine(to: point) }
                    LandformShape.addTrailingEnd(to: &p, from: line[line.count - 1], tail: size.width,
                                                 bottom: size.height, eases: trailingEase > 0)
                    p.closeSubpath()
                }
                area.fill(Theme.Palette.ground)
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
                    for (sample, p) in zip(samples, line) {
                        let next = HeartRateZones.zone(bpm: sample.value, maxHr: maxHr)
                        if next != zone { run.append(p); flush(); zone = next }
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
                    let spot = Self.labelSpot(size: LandformShape.chartLabelSize(label, dynamicTypeSize),
                                              line: line, ruleY: y(avg),
                                              textLeading: textLeading, textTrailing: textTrailing,
                                              limits: 0 ... size.height - 8)
                    Text(label)
                        .typeRole(.chartLabel)
                        .foregroundStyle(Theme.Palette.ink2)
                        .lineLimit(1)
                        .fixedSize()
                        .frame(width: spot.width, alignment: spot.trailing ? .trailing : .leading)
                        .offset(x: spot.trailing ? textTrailing - spot.width : textLeading, y: spot.y)
                }
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(model.averageHrLabel.map { "Heart rate. \($0)" } ?? "Heart rate")
    }
}

/// A sport's last 12 weeks as ground, with a dot on this session's week: the
/// left page of a session that has no heart-rate series.
struct WeekGroundView: View {
    let ground: RunDetailModel.WeekGround
    let pane: PaneGeometry
    let size: CGSize
    /// Where the text edges are inside the frame.
    let textLeading: CGFloat
    let textTrailing: CGFloat

    var body: some View {
        let layout = LandformShape.Layout(
            size: size, startX: -24, nowX: textTrailing - 7, band: size.height - 20, floor: 56,
            trailingEase: LandformShape.Layout.trailingEase(pane, frame: size, from: textTrailing - 7))
        let shape = LandformShape.make(samples: ground.samples, days: ground.days, average: nil, layout: layout,
                                       sigma: LandformShape.Sigma.weekly, partialLast: ground.partialLast)
        Landform(shape: shape, fill: ground.isRun ? .run : .ground, averageLabel: nil,
                 startLabel: ground.startLabel, endLabel: ground.endLabel,
                 leadingEdge: textLeading, trailingEdge: textTrailing,
                 mark: ground.markUnit.map { .init(unit: $0, days: ground.days) }, showsDot: ground.markUnit != nil)
    }
}
