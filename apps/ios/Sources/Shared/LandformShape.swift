import CoreGraphics
import SwiftUI

/// The data shaping behind `Landform`: scaling a series onto a pane and
/// smoothing it into one curve. Pure, so it can be tested without a view.
///
/// The series is one value per *day*, indexed from the oldest day of the
/// window (0) to the newest (`days - 1`), so a missing reading leaves a gap in
/// x that the curve bridges instead of squeezing the days together.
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
        /// Height of the tallest ridge above the bottom edge.
        var band: CGFloat
        /// Thickness of ground under the lowest reading, so a low day is
        /// still a landform and never a line.
        var floor: CGFloat

        /// The spec's landform for a pane: it bleeds 24 pt off the leading
        /// edge, ends 7 pt inside the trailing text edge of the page it sits
        /// on (the left page in landscape), and its ridge is a
        /// bit under a third of a landscape or folded pane's height (a sixth
        /// of a portrait pane's, where the rows need the room above).
        static func pane(_ geometry: PaneGeometry, frame: CGSize) -> Layout {
            let band = geometry.pose == .portrait ? 166 : 210
            return Layout(size: frame, startX: -24, nowX: geometry.leftPage.upperBound - 7,
                          band: CGFloat(band), floor: (CGFloat(band) * 0.35).rounded())
        }
    }

    /// A smoothed segment between two readings, as a cubic Bézier.
    struct Segment: Equatable {
        var control1: CGPoint
        var control2: CGPoint
        var end: CGPoint
    }

    let layout: Layout
    /// The readings in drawing space, oldest first.
    let points: [CGPoint]
    /// Cubic segments from `points[i]` to `points[i + 1]`.
    let segments: [Segment]
    /// Y of the dotted average, when there is one.
    let averageY: CGFloat?
    /// The newest reading: where the dot goes.
    var nowPoint: CGPoint { points[points.count - 1] }

    /// Fewer readings than this don't make a landform worth drawing.
    static let minimumSamples = 3

    /// - Parameters:
    ///   - samples: readings by day; unsorted and duplicated days are tolerated.
    ///   - days: length of the window (30 for a month).
    ///   - average: the value of the dotted line, drawn at its height on the same scale.
    /// - Returns: nil when there are too few readings to draw.
    static func make(samples: [Sample], days: Int, average: Double?, layout: Layout) -> LandformShape? {
        let clean = Dictionary(grouping: samples.filter { $0.value.isFinite && (0..<max(days, 1)).contains($0.day) },
                               by: \.day)
            .compactMap { $0.value.last }
            .sorted { $0.day < $1.day }
        guard clean.count >= minimumSamples, days > 1 else { return nil }

        let scale = Scale(values: clean.map(\.value) + (average.map { [$0] } ?? []), layout: layout)
        let step = (layout.nowX - layout.startX) / CGFloat(days - 1)
        let points = clean.map { CGPoint(x: layout.startX + CGFloat($0.day) * step, y: scale.y($0.value)) }
        return LandformShape(layout: layout, points: points, segments: monotoneSegments(points),
                             averageY: average.map(scale.y))
    }

    /// Maps values to y so the lowest reading keeps `floor` of ground under
    /// it and the highest reaches `band`. The scale is relative to the
    /// window, not zero-based: a landform shows the shape of a month.
    private struct Scale {
        let low: Double
        let high: Double
        let layout: Layout

        init(values: [Double], layout: Layout) {
            low = values.min() ?? 0
            high = values.max() ?? 1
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

    /// Fritsch–Carlson monotone cubic interpolation. Unlike Catmull-Rom it
    /// never overshoots: between two readings the curve stays between them,
    /// so a ridge never rises above, or a valley dips below, a real value.
    static func monotoneSegments(_ points: [CGPoint]) -> [Segment] {
        let n = points.count
        guard n >= 2 else { return [] }
        let dx = (0..<n - 1).map { points[$0 + 1].x - points[$0].x }
        let slope = (0..<n - 1).map { dx[$0] == 0 ? 0 : (points[$0 + 1].y - points[$0].y) / dx[$0] }
        var tangent = [CGFloat](repeating: 0, count: n)
        tangent[0] = slope[0]
        tangent[n - 1] = slope[n - 2]
        if n > 2 {
            for i in 1..<n - 1 {
                tangent[i] = slope[i - 1] * slope[i] <= 0 ? 0 : (slope[i - 1] + slope[i]) / 2
            }
        }
        for i in 0..<n - 1 {
            if slope[i] == 0 {
                tangent[i] = 0
                tangent[i + 1] = 0
                continue
            }
            let a = tangent[i] / slope[i]
            let b = tangent[i + 1] / slope[i]
            let norm = a * a + b * b
            if norm > 9 {
                let t = 3 / norm.squareRoot()
                tangent[i] = t * a * slope[i]
                tangent[i + 1] = t * b * slope[i]
            }
        }
        return (0..<n - 1).map { i in
            let h = dx[i]
            return Segment(
                control1: CGPoint(x: points[i].x + h / 3, y: points[i].y + tangent[i] * h / 3),
                control2: CGPoint(x: points[i + 1].x - h / 3, y: points[i + 1].y - tangent[i + 1] * h / 3),
                end: points[i + 1])
        }
    }

    /// The filled area: the ridge, flat to the trailing edge of the frame at
    /// the newest reading, then down and back along the bottom.
    func areaPath() -> Path {
        var path = Path()
        let bottom = layout.size.height
        path.move(to: CGPoint(x: min(points[0].x, 0), y: bottom))
        path.addLine(to: CGPoint(x: min(points[0].x, 0), y: points[0].y))
        path.addLine(to: points[0])
        for segment in segments { path.addCurve(to: segment.end, control1: segment.control1, control2: segment.control2) }
        let tail = max(layout.size.width, nowPoint.x)
        path.addLine(to: CGPoint(x: tail, y: nowPoint.y))
        path.addLine(to: CGPoint(x: tail, y: bottom))
        path.closeSubpath()
        return path
    }
}
