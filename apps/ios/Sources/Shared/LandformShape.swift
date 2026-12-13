import CoreGraphics
import SwiftUI

/// The data shaping behind `Landform`: smoothing a series into a trend and
/// scaling it onto a pane. Pure, so it can be tested without a view.
///
/// The series is one value per *unit* (a day, or a week), indexed from the
/// oldest unit of the window (0) to the newest (`days - 1`), so a missing
/// reading leaves a gap in x that the trend bridges instead of squeezing the
/// days together.
///
/// A landform is a trend, never a chart of the raw readings: the readings go
/// through a Gaussian (reflected at both ends), the last few knots are pulled
/// toward the latest reading so the "now" dot sits on the true value, and a
/// Catmull-Rom curve runs through the knots.
struct LandformShape: Equatable {
    /// One reading on one day of the window.
    struct Sample: Equatable {
        /// 0 is the oldest day of the window, `days - 1` the newest.
        var day: Int
        var value: Double

        init(day: Int, value: Double) {
            self.day = day
            self.value = value
        }
    }

    /// Where the shape sits inside its frame.
    struct Layout: Equatable {
        /// Frame the shape is drawn in: from the leading edge of the pane to
        /// where it must stop (the fold band, or the trailing edge).
        var size: CGSize
        /// X of the oldest day. Negative, so the ridge bleeds off the leading edge.
        var startX: CGFloat
        /// X of the newest day: the "now" dot, a hair inside the trailing text edge.
        var nowX: CGFloat
        /// Thickness of ground at the top of the scale: 6% of the range above
        /// the highest point of the trend.
        var band: CGFloat
        /// Thickness of ground at the bottom of the scale: 12% of the range
        /// below the lowest point, so a low day is still a landform and never a line.
        var floor: CGFloat
        /// How far the labels along the ground's foot are raised from their
        /// usual place, to clear a bar over the pane's bottom edge.
        var labelLift: CGFloat = 0
        /// The top of the bar the labels were lifted clear of, down the frame;
        /// nil with no bar. The lift is the bar's height and the 8 pt kept
        /// above it, less the 29 pt the labels' foot stands at with no bar
        /// (`PaneGeometry.groundLift`).
        var barTop: CGFloat? {
            labelLift > 0 ? size.height - (labelLift + PaneGeometry.groundLabelFoot - PaneGeometry.groundBarClearance) : nil
        }
        /// The room between the last reading and where the frame stops short
        /// of the display's edge (the fold band on the inner display): there
        /// the ground's end is finished with a rounded shoulder. 0 where the
        /// ground runs off the display: there it is whole to the edge.
        var trailingEase: CGFloat = 0

        /// The spec's landform for a pane. It bleeds 24 pt off the leading
        /// edge and ends 7 pt inside the trailing text edge of the page it sits on
        /// (the left page in landscape). The ridge spans y 452…600 of 670 in
        /// landscape, 772…856 of 941 in portrait and 512…598 of 667 folded.
        ///
        /// A dense landscape pane's type is a step smaller and ends higher up
        /// the page, so its ground stands taller (ridge 373…557 of 669) and
        /// takes the room the type gave back. Under a bottom bar the whole
        /// ground is lifted with its labels (`PaneGeometry.groundLift`).
        static func pane(_ geometry: PaneGeometry, frame: CGSize) -> Layout {
            var band: CGFloat, floor: CGFloat
            switch geometry.pose {
            case .landscape: (band, floor) = geometry.density == .dense ? (296, 112) : (218, 70)
            case .portrait: (band, floor) = (169, 85)
            case .folded: (band, floor) = (155, 69)
            }
            // A bar over the pane's foot lifts the labels in every pose that
            // has one. One column lifts the whole ground with them. Portrait's
            // capsule sits just above the ridge, so there the ridge keeps its
            // top and the ground's foot rises under the labels instead: they
            // stay on the fill, above the bar.
            let lift = geometry.groundLift
            if geometry.pose == .portrait {
                if lift > 0 { floor = min(band - Self.portraitMinimumRelief, max(floor, Self.labelTop + lift + Theme.Spacing.xs)) }
            } else {
                band += lift
                floor += lift
            }
            let nowX = geometry.leftPage.upperBound - 7
            return Layout(size: frame, startX: -24, nowX: nowX, band: band, floor: floor,
                          labelLift: lift, trailingEase: Self.trailingEase(geometry, frame: frame, from: nowX))
        }

        /// A foot label's top is this far above the frame's bottom (`Landform.labelInset`).
        static let labelTop: CGFloat = 45
        /// The least a portrait ridge may rise over its foot under a bar.
        static let portraitMinimumRelief: CGFloat = 40

        /// The room a ground has to ease out in: from its last reading to
        /// where its frame stops, when that is the fold band of the inner
        /// display held landscape. Anywhere else the ground runs to the
        /// display's edge.
        static func trailingEase(_ geometry: PaneGeometry, frame: CGSize, from nowX: CGFloat) -> CGFloat {
            guard geometry.pose == .landscape, geometry.band != nil,
                  frame.width <= geometry.bleedTrailing + 0.5 else { return 0 }
            return max(0, frame.width - nowX)
        }
    }

    /// A smoothed segment between two knots, as a cubic Bézier.
    struct Segment: Equatable {
        var control1: CGPoint
        var control2: CGPoint
        var end: CGPoint
    }

    let layout: Layout
    /// The knots of the trend in drawing space, oldest first.
    let points: [CGPoint]
    /// Cubic segments from `points[i]` to `points[i + 1]`.
    let segments: [Segment]
    /// Y of the dotted average, when there is one.
    let averageY: CGFloat?
    /// The newest reading: where the dot goes.
    var nowPoint: CGPoint { points[points.count - 1] }

    /// A point on the ridge `unit` units from the oldest, of a window of `days`
    /// units: where a dot goes when it marks something other than now.
    func ridgePoint(atUnit unit: Int, of days: Int) -> CGPoint {
        let step = (layout.nowX - layout.startX) / CGFloat(max(days - 1, 1))
        let x = layout.startX + CGFloat(unit) * step
        return CGPoint(x: x, y: ridgeY(at: x))
    }

    /// Fewer readings than this don't make a landform worth drawing.
    static let minimumSamples = 3
    /// Knots are never closer than this, so a long window doesn't plot a comb.
    static let minimumKnotSpacing: CGFloat = 9

    /// Gaussian sigma, in units of the series, per kind of window.
    enum Sigma {
        /// 30 days of recovery on Today.
        static let month = 1.9
        /// 30 days of a metric on its history page (0.8 days).
        static let metricMonth = 0.8
        /// 90 days.
        static let quarter = 2.0
        /// A weekly series (Year).
        static let weekly = 1.3
        /// Through every reading, as a short window (Coach's chart, the week
        /// on Plans, a plan's weekly miles) should read: too narrow for a
        /// neighbouring reading to count.
        static let exact = 0.05
    }

    /// How far the latest reading pulls the knots nearest to it, newest first.
    static let latestPull: [Double] = [1, 0.62, 0.32, 0.12]
    /// The scale reaches this fraction of the range below the lowest and above the highest value.
    static let scalePaddingBelow = 0.12
    static let scalePaddingAbove = 0.06

    /// - Parameters:
    ///   - samples: readings by day; unsorted and duplicated days are tolerated.
    ///   - days: length of the window (30 for a month).
    ///   - average: the value of the dotted line, drawn at its height on the same scale.
    ///   - sigma: Gaussian width in units of the series (`Sigma`).
    ///   - partialLast: the newest unit is still in progress (this week so
    ///     far). It is not a reading like the others: the trend runs through
    ///     the finished units and then ramps to its value over one full unit's
    ///     width, instead of being smoothed with them and pulled onto it.
    ///   - scaleFloor: the value at the foot of the scale, for a series that
    ///     counts from it (sessions a week count from 0). Without one the
    ///     scale is the window's own range, which is right for a reading like
    ///     recovery and wrong for a count: a year of 5 to 9 sessions a week
    ///     filled the whole band and read as a seismograph.
    /// - Returns: nil when there are too few readings to draw.
    private struct MakeKey: Equatable {
        var samples: [Sample]
        var days: Int
        var average: Double?
        var layout: Layout
        var sigma: Double
        var partialLast: Bool
        var scaleFloor: Double?
    }

    private static let makeLock = NSLock()
    private static var makeCache: [(key: MakeKey, value: LandformShape?)] = []

    static func make(samples: [Sample], days: Int, average: Double?, layout: Layout,
                     sigma: Double = Sigma.month, partialLast: Bool = false,
                     scaleFloor: Double? = nil) -> LandformShape? {
        let key = MakeKey(samples: samples, days: days, average: average, layout: layout,
                          sigma: sigma, partialLast: partialLast, scaleFloor: scaleFloor)
        makeLock.lock()
        if let hit = makeCache.first(where: { $0.key == key }) {
            makeLock.unlock()
            return hit.value
        }
        makeLock.unlock()

        let built = compute(samples: samples, days: days, average: average, layout: layout,
                            sigma: sigma, partialLast: partialLast, scaleFloor: scaleFloor)
        makeLock.lock()
        if makeCache.count >= 32 { makeCache.removeFirst() }
        makeCache.append((key, built))
        makeLock.unlock()
        return built
    }

    private static func compute(samples: [Sample], days: Int, average: Double?, layout: Layout,
                                sigma: Double, partialLast: Bool,
                                scaleFloor: Double?) -> LandformShape? {
        let clean = Dictionary(grouping: samples.filter { $0.value.isFinite && (0..<max(days, 1)).contains($0.day) },
                               by: \.day)
            .compactMap { $0.value.last }
            .sorted { $0.day < $1.day }
        guard clean.count >= minimumSamples, days > 1, let first = clean.first, let last = clean.last else { return nil }

        let step = (layout.nowX - layout.startX) / CGFloat(days - 1)
        let stride = max(1, Int((minimumKnotSpacing / max(step, 0.001)).rounded(.up)))
        // A unit still in progress is held out of the trend and added back as
        // the last knot.
        let ramps = partialLast && clean.count > minimumSamples
        let fitted = ramps ? Array(clean.dropLast()) : clean
        guard let fitLast = fitted.last else { return nil }
        var knotDays = knots(from: first.day, to: fitLast.day, stride: stride)
        var trend = knotDays.map { smoothed(fitted, at: Double($0), from: first.day, to: fitLast.day, sigma: sigma) }

        // Land on the latest reading: the newest knots move by the same gap,
        // fading out over the next few days.
        // (Not when the newest unit is held out: the finished ones are trend
        // like the rest, and the ridge ramps to the unfinished one.)
        let gap = fitLast.value - smoothed(fitted, at: Double(fitLast.day), from: first.day, to: fitLast.day, sigma: sigma)
        for (i, day) in knotDays.enumerated() where !ramps {
            let back = fitLast.day - day
            if back < latestPull.count { trend[i] += gap * latestPull[back] }
        }
        if ramps {
            knotDays.append(last.day)
            trend.append(last.value)
        }

        let scale = Scale(values: trend + (average.map { [$0] } ?? []), layout: layout, floor: scaleFloor)
        let points = zip(knotDays, trend).map {
            CGPoint(x: layout.startX + CGFloat($0) * step, y: scale.y($1))
        }
        return LandformShape(layout: layout, points: points, segments: catmullRomSegments(points),
                             averageY: average.map(scale.y))
    }

    /// Knot days from the newest back to the oldest, at least `stride` apart;
    /// the oldest knot is the first day itself.
    private static func knots(from first: Int, to last: Int, stride: Int) -> [Int] {
        var days = [last]
        var day = last - stride
        while day > first { days.append(day); day -= stride }
        if last > first {
            // Don't leave a sliver between the last stride knot and the oldest.
            if let previous = days.last, previous - first < stride, days.count > 1 { days.removeLast() }
            days.append(first)
        }
        return days.reversed()
    }

    /// Gaussian-weighted mean of the readings around `x`, reflected at both
    /// ends of the data so the trend doesn't droop or flare there.
    static func smoothed(_ samples: [Sample], at x: Double, from first: Int, to last: Int, sigma: Double) -> Double {
        let reach = sigma * 4.5
        var weights = 0.0, total = 0.0
        func add(_ position: Double, _ value: Double) {
            let d = position - x
            guard abs(d) <= reach else { return }
            let w = exp(-(d * d) / (2 * sigma * sigma))
            weights += w
            total += w * value
        }
        for s in samples {
            let d = Double(s.day)
            add(d, s.value)
            add(2 * Double(first) - d, s.value)
            add(2 * Double(last) - d, s.value)
        }
        if weights > 1e-12 { return total / weights }
        // A gap wider than the kernel: fall back to the nearest reading.
        return samples.min { abs(Double($0.day) - x) < abs(Double($1.day) - x) }?.value ?? 0
    }

    /// Maps values to y. The scale runs from 12% of the range below the lowest
    /// value to 6% above the highest, onto the layout's floor and band: the
    /// scale is relative to the window, not zero-based, because a landform
    /// shows the shape of a month.
    private struct Scale {
        let low: Double
        let high: Double
        let layout: Layout

        /// With a `floor` the scale starts there (or at the lowest value,
        /// when that is lower still) with no padding below it.
        init(values: [Double], layout: Layout, floor: Double? = nil) {
            let hi = values.max() ?? 1
            if let floor {
                let lo = min(floor, values.min() ?? floor)
                low = lo
                high = hi + (hi - lo) * LandformShape.scalePaddingAbove
            } else {
                let lo = values.min() ?? 0
                let range = hi - lo
                low = lo - range * LandformShape.scalePaddingBelow
                high = hi + range * LandformShape.scalePaddingAbove
            }
            self.layout = layout
        }

        func y(_ value: Double) -> CGFloat {
            let thickness: CGFloat
            if high - low < 1e-9 {
                thickness = (layout.floor + layout.band) / 2
            } else {
                thickness = layout.floor + CGFloat((value - low) / (high - low)) * (layout.band - layout.floor)
            }
            return layout.size.height - thickness
        }
    }

    /// Catmull-Rom through the knots as cubic Béziers. The curve is smooth
    /// through every knot; beyond the newest knot it is flat (the ridge runs
    /// level to the edge), so the dot rests on a shoulder, not a corner.
    static func catmullRomSegments(_ points: [CGPoint]) -> [Segment] {
        let n = points.count
        guard n >= 2 else { return [] }
        return (0..<n - 1).map { i in
            let p1 = points[i], p2 = points[i + 1]
            let p0 = i > 0 ? points[i - 1] : p1
            let p3 = i + 2 < n ? points[i + 2] : CGPoint(x: p2.x + (p2.x - p1.x), y: p2.y)
            return Segment(
                control1: CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6),
                control2: CGPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6),
                end: p2)
        }
    }

    /// The filled area: the ridge, flat to the trailing edge of the frame at
    /// the newest reading, then down and back along the bottom. Where the
    /// frame stops at the fold band its top corner there is rounded
    /// (`addTrailingEnd`).
    func areaPath() -> Path {
        var path = Path()
        let bottom = layout.size.height
        path.move(to: CGPoint(x: min(points[0].x, 0), y: bottom))
        path.addLine(to: CGPoint(x: min(points[0].x, 0), y: points[0].y))
        path.addLine(to: points[0])
        for segment in segments { path.addCurve(to: segment.end, control1: segment.control1, control2: segment.control2) }
        Self.addTrailingEnd(to: &path, from: nowPoint, tail: max(layout.size.width, nowPoint.x), bottom: bottom,
                            eases: layout.trailingEase > 0)
        path.closeSubpath()
        return path
    }

    /// The radius of a ground's shoulder at the fold band.
    static let shoulderRadius: CGFloat = 12

    /// Ends a ground's outline from its last point `from`. It is level at the
    /// last reading all the way to `tail`, and drops there: the ground ends
    /// where the data ends and says nothing the data does not. Off the
    /// display's edge the drop is out of sight. Where the ground stops at the
    /// fold band (`eases`) the corner is rounded by `shoulderRadius`, so the
    /// end reads as finished instead of cut off. A ridge that curved down to
    /// its foot before the band drew a fall after the last reading (recovery
    /// peaking and collapsing after today), and a faded end was a blurred wall.
    static func addTrailingEnd(to path: inout Path, from: CGPoint, tail: CGFloat, bottom: CGFloat, eases: Bool) {
        let radius = eases ? min(shoulderRadius, tail - from.x, bottom - from.y) : 0
        guard radius > 0 else {
            path.addLine(to: CGPoint(x: tail, y: from.y))
            path.addLine(to: CGPoint(x: tail, y: bottom))
            return
        }
        path.addLine(to: CGPoint(x: tail - radius, y: from.y))
        path.addQuadCurve(to: CGPoint(x: tail, y: from.y + radius), control: CGPoint(x: tail, y: from.y))
        path.addLine(to: CGPoint(x: tail, y: bottom))
    }

    // MARK: Reading the ridge

    /// Y of the ridge at `x`: the curve between the knots, level beyond them.
    func ridgeY(at x: CGFloat) -> CGFloat {
        guard let first = points.first else { return layout.size.height }
        if x <= first.x { return first.y }
        if x >= nowPoint.x { return nowPoint.y }
        // Binary search for the segment containing `x` (segments are strictly monotonic in x).
        var segLo = 0, segHi = segments.count - 1
        while segLo < segHi {
            let mid = (segLo + segHi) >> 1
            if segments[mid].end.x < x { segLo = mid + 1 } else { segHi = mid }
        }
        let i = segLo
        let start = points[i], s = segments[i]
        var lo: CGFloat = 0, hi: CGFloat = 1
        // 14 bisection steps yields < 1/16384 segment precision (~0.001 pt).
        for _ in 0..<14 {
            let mid = (lo + hi) * 0.5
            if Self.bezier(start.x, s.control1.x, s.control2.x, s.end.x, mid) < x { lo = mid } else { hi = mid }
        }
        let t = (lo + hi) * 0.5
        return Self.bezier(start.y, s.control1.y, s.control2.y, s.end.y, t)
    }

    private static func bezier(_ a: CGFloat, _ b: CGFloat, _ c: CGFloat, _ d: CGFloat, _ t: CGFloat) -> CGFloat {
        let u = 1 - t
        return u * u * u * a + 3 * u * u * t * b + 3 * u * t * t * c + t * t * t * d
    }

    /// How a label of `width` and `height`, with its top at `top` and its
    /// leading edge at `x`, sits against the ridge.
    enum Overlap: Equatable {
        /// Entirely over the canvas: the ridge is below the label.
        case clear
        /// Entirely over the fill.
        case onFill
        /// Part canvas, part fill.
        case straddling
    }

    func overlap(x: CGFloat, top: CGFloat, width: CGFloat, height: CGFloat) -> Overlap {
        var above = false, below = false
        let steps = max(2, Int((width / 3).rounded(.up)))
        for i in 0...steps {
            let ridge = ridgeY(at: x + width * CGFloat(i) / CGFloat(steps))
            if ridge > top + height { above = true }   // canvas under the label's foot
            else if ridge <= top { below = true }       // fill up to the label's head
            else { return .straddling }
            if above && below { return .straddling }
        }
        return above ? .clear : .onFill
    }

    /// Where the average label goes and how it is colored.
    struct LabelPlacement: Equatable {
        var x: CGFloat
        var overlap: Overlap
        /// How far the label is raised from its usual place above the rule.
        var rise: CGFloat = 0
    }

    /// The label starts on the leading text edge. When the ridge runs through
    /// it, it moves to the nearest span between the text edges that is
    /// entirely clear of the fill (or entirely on it). When there is none (a
    /// ridge that crosses its own average all the way along, as a year of
    /// weeks does), it rises on the text edge to stand clear above the ridge
    /// there, by `maxRise` at most. Failing that it stays put and is drawn in
    /// two colors, split along the ridge.
    func averageLabelPlacement(width: CGFloat, top: CGFloat, height: CGFloat,
                               leading: CGFloat, trailing: CGFloat, maxRise: CGFloat = 0) -> LabelPlacement {
        let home = overlap(x: leading, top: top, width: width, height: height)
        if home != .straddling { return LabelPlacement(x: leading, overlap: home) }
        var offset: CGFloat = 4
        let room = max(0, trailing - width - leading)
        while offset <= room {
            let o = overlap(x: leading + offset, top: top, width: width, height: height)
            if o != .straddling { return LabelPlacement(x: leading + offset, overlap: o) }
            offset += 4
        }
        if maxRise > 0 {
            let steps = max(2, Int((width / 3).rounded(.up)))
            let crest = (0...steps).map { ridgeY(at: leading + width * CGFloat($0) / CGFloat(steps)) }.min() ?? top
            let rise = top + height + Layout.labelClearance - crest
            if rise > 0, rise <= maxRise { return LabelPlacement(x: leading, overlap: .clear, rise: rise) }
        }
        return LabelPlacement(x: leading, overlap: .straddling)
    }
}

extension LandformShape.Layout {
    /// How far above the dotted average line its label's top sits, at the
    /// least: a larger label rises with its own height (`averageLabelRise(_:)`).
    static let averageLabelRise: CGFloat = 22
    /// A label raised off its rule stands this far above the ridge under it.
    static let labelClearance: CGFloat = 3

    /// How far above the dotted average line its label's top sits at a text
    /// size: the label stands `Spacing.xxs` clear of its rule at every size
    /// instead of settling onto the dots.
    static func averageLabelRise(_ dynamicTypeSize: DynamicTypeSize) -> CGFloat {
        max(averageLabelRise, LandformShape.chartLabelSize("0", dynamicTypeSize).height + Theme.Spacing.xxs)
    }

    /// The highest the ridge of a pane-high ground can reach.
    static func ridgeTop(_ pane: PaneGeometry) -> CGFloat {
        pane.size.height - Self.pane(pane, frame: pane.size).band
    }

    /// The lowest y a page's text may reach above a pane-high ground: `gap`
    /// clear of the ridge and, when the ground carries one, of its average
    /// label. The average is on the ridge's scale, so its line is never above
    /// the ridge's top and its label never more than its rise above it, at
    /// the text size it is drawn in. Rows that ended only above the ridge ran
    /// under "Best week 19.8 mi".
    static func textFloor(_ pane: PaneGeometry, averageLabel: Bool, gap: CGFloat,
                          dynamicTypeSize: DynamicTypeSize = .large) -> CGFloat {
        ridgeTop(pane) - (averageLabel ? averageLabelRise(dynamicTypeSize) : 0) - gap
    }
}

// MARK: A range

extension LandformShape.Layout {
    /// Where one ridge of a range stands inside this ground. Depth 0 is the
    /// ridge in front, 1 the one behind it, 2 the farthest. The range keeps
    /// this ground's own foot and top, so a page laid out against one ridge
    /// needs no more room for three: the front ridge takes the lower part of
    /// the relief and each ridge behind stands higher. They overlap because
    /// each is on its own scale. (The web's `rangeBands`, in the same
    /// proportions.)
    func ridge(depth: Int) -> LandformShape.Layout {
        let relief = band - floor
        var layout = self
        switch depth {
        case ...0:
            layout.band = floor + relief * 0.55
        case 1:
            layout.floor = floor + relief * 0.28
            layout.band = floor + relief * 0.82
        default:
            layout.floor = floor + relief * 0.52
        }
        return layout
    }
}

extension LandformShape {
    /// The most ridges a range draws behind the one in front.
    static let maximumRidgesBehind = 2
    /// How far a ridge must stand above the ridges in front of it for its name to be set there.
    static let nameClearance: CGFloat = 12
    /// The gap between a name's foot and the ridge it names: the same rise
    /// above the ridge as an average label's above its rule.
    static let nameGap: CGFloat = Theme.Spacing.xxs

    /// Where a back ridge's name goes: just above the ridge, between the text
    /// edges, on the span where the ridge stands clearest of the ridges in
    /// front of it (so the name sits on the ridge it names). Nil when the
    /// ridge never stands clear, or every clear span runs into a label
    /// already placed (`taken`).
    func namePlacement(size: CGSize, nearer: [LandformShape], leading: CGFloat, trailing: CGFloat,
                       taken: [CGRect] = []) -> CGRect? {
        var best: (rect: CGRect, clear: CGFloat)?
        let steps = max(2, Int((size.width / 6).rounded(.up)))
        var x = leading
        while x <= trailing - size.width {
            var crest = CGFloat.infinity, clear = CGFloat.infinity
            for i in 0...steps {
                let px = x + size.width * CGFloat(i) / CGFloat(steps)
                let y = ridgeY(at: px)
                crest = min(crest, y)
                for other in nearer { clear = min(clear, other.ridgeY(at: px) - y) }
            }
            let rect = CGRect(x: x, y: crest - Self.nameGap - size.height, width: size.width, height: size.height)
            let free = !taken.contains { $0.insetBy(dx: -Theme.Spacing.xs, dy: -Theme.Spacing.xs).intersects(rect) }
            if clear >= Self.nameClearance, free, clear > (best?.clear ?? -.infinity) {
                best = (rect, clear)
            }
            x += 6
        }
        return best?.rect
    }
}

extension LandformShape {
    /// A chart label's size as it is drawn at a text size, for placing it
    /// clear of what it annotates.
    static func chartLabelSize(_ text: String, _ dynamicTypeSize: DynamicTypeSize) -> CGSize {
        FontMetricsCache.chartLabelSize(text, dynamicTypeSize: dynamicTypeSize, density: Theme.TypeScale.shared.density)
    }
}
