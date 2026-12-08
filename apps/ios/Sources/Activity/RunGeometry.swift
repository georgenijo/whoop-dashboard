import CoreGraphics
import Foundation

// Pure shaping behind the run page: heart-rate zones, splits, the route's
// geometry and the series drawn under it. No views, so each rule is tested.

// MARK: - Heart-rate zones

enum HeartRateZones {
    /// Fractions of max heart rate where zones 2...5 begin. The same scheme
    /// the app has always used for Whoop zones: 50 to 60 percent is zone 1,
    /// and 90 and up is zone 5. Garmin's payload carries minutes in each zone
    /// but no thresholds, so there are no per-activity bounds to prefer.
    static let floors: [Double] = [0.6, 0.7, 0.8, 0.9]

    /// The zone, 1...5, for a heart rate. Resting-range readings below 50
    /// percent of max belong to zone 1 as well, the lowest there is.
    static func zone(bpm: Double, maxHr: Double) -> Int {
        guard maxHr > 0, bpm.isFinite else { return 1 }
        let fraction = bpm / maxHr
        return 1 + floors.filter { fraction >= $0 }.count
    }
}

// MARK: - Splits

enum RunSplits {
    struct Split: Equatable {
        /// 1-based: the first mile (or kilometre).
        var index: Int
        /// Seconds to cover one full unit.
        var seconds: Double
    }

    /// Splits for one distance unit: from the laps when they are that long,
    /// otherwise from the cumulative-distance series. Full units only.
    static func make(laps: [GarminWorkout.Lap]?, series: GarminWorkout.Series?, unitMeters: Double) -> [Split] {
        if let laps, let fromLaps = fromLaps(laps, unitMeters: unitMeters) { return fromLaps }
        if let series, let dist = series.dist { return fromSeries(dist: dist, stepSec: series.stepSec, unitMeters: unitMeters) }
        return []
    }

    /// Laps are usable when every lap but the last is one unit long (within
    /// 3 percent) and the last is no longer than one.
    static func fromLaps(_ laps: [GarminWorkout.Lap], unitMeters: Double) -> [Split]? {
        guard !laps.isEmpty else { return nil }
        func isUnit(_ lap: GarminWorkout.Lap) -> Bool {
            guard let d = lap.distanceM, let t = lap.durationSec, t > 0 else { return false }
            return abs(d - unitMeters) <= unitMeters * 0.03
        }
        guard laps.dropLast().allSatisfy(isUnit) else { return nil }
        if let last = laps.last, !isUnit(last), (last.distanceM ?? .infinity) > unitMeters * 1.03 { return nil }
        let full = laps.filter(isUnit)
        guard !full.isEmpty else { return nil }
        return full.enumerated().map { offset, lap in
            Split(index: offset + 1, seconds: (lap.durationSec ?? 0) * unitMeters / (lap.distanceM ?? unitMeters))
        }
    }

    /// Time at each whole-unit mark, by linear interpolation of the cumulative
    /// distance; the elapsed time between marks is the split.
    static func fromSeries(dist: [Double?], stepSec: Double, unitMeters: Double) -> [Split] {
        guard stepSec > 0 else { return [] }
        var marks: [Double] = [0]
        var previous: (t: Double, d: Double)?
        var next = unitMeters
        for (i, value) in dist.enumerated() {
            guard let d = value, d.isFinite else { continue }
            let t = Double(i) * stepSec
            if let p = previous {
                while d >= next, d > p.d {
                    marks.append(p.t + (t - p.t) * (next - p.d) / (d - p.d))
                    next += unitMeters
                }
            }
            previous = (t, d)
        }
        return (1..<max(marks.count, 1)).map { Split(index: $0, seconds: marks[$0] - marks[$0 - 1]) }
    }

    static func fastest(_ splits: [Split]) -> Split? { splits.min { $0.seconds < $1.seconds } }
}

// MARK: - Route

/// A latitude and longitude in degrees.
struct RoutePoint: Equatable {
    var lat: Double
    var lon: Double
}

/// A mile (or kilometre) mark on the route.
struct RouteBead: Equatable {
    var index: Int
    var point: RoutePoint
}

/// A stretch of the route in one heart-rate zone.
struct RouteSegment: Equatable {
    var zone: Int
    var points: [RoutePoint]
}

enum RouteGeometry {
    /// Garmin's `[lat, lon]` pairs; pairs that are not finite or in range are dropped.
    static func points(_ raw: [[Double]]) -> [RoutePoint] {
        raw.compactMap { pair in
            guard pair.count >= 2, pair[0].isFinite, pair[1].isFinite,
                  abs(pair[0]) <= 90, abs(pair[1]) <= 180 else { return nil }
            return RoutePoint(lat: pair[0], lon: pair[1])
        }
    }

    /// At most `maxCount` points, evenly spaced, always keeping the first and last.
    static func decimate(_ points: [RoutePoint], maxCount: Int) -> [RoutePoint] {
        guard points.count > maxCount, maxCount >= 2 else { return points }
        let step = Double(points.count - 1) / Double(maxCount - 1)
        return (0..<maxCount).map { points[min(points.count - 1, Int((Double($0) * step).rounded()))] }
    }

    /// Great-circle metres between two points.
    static func distance(_ a: RoutePoint, _ b: RoutePoint) -> Double {
        let r = 6_371_000.0
        let p1 = a.lat * .pi / 180, p2 = b.lat * .pi / 180
        let dp = p2 - p1, dl = (b.lon - a.lon) * .pi / 180
        let h = sin(dp / 2) * sin(dp / 2) + cos(p1) * cos(p2) * sin(dl / 2) * sin(dl / 2)
        return 2 * r * asin(min(1, h.squareRoot()))
    }

    /// Metres from the start to each point.
    static func cumulative(_ points: [RoutePoint]) -> [Double] {
        var total = 0.0
        return points.enumerated().map { i, p in
            if i > 0 { total += distance(points[i - 1], p) }
            return total
        }
    }

    /// The point `fraction` (0...1) of the way along the route.
    static func point(atFraction fraction: Double, points: [RoutePoint], cumulative: [Double]) -> RoutePoint? {
        guard let first = points.first, let total = cumulative.last, points.count == cumulative.count else { return nil }
        guard total > 0 else { return first }
        let target = min(max(fraction, 0), 1) * total
        var lo = 0, hi = cumulative.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if cumulative[mid] <= target { lo = mid } else { hi = mid }
        }
        let span = cumulative[hi] - cumulative[lo]
        let t = span > 0 ? (target - cumulative[lo]) / span : 0
        return RoutePoint(lat: points[lo].lat + (points[hi].lat - points[lo].lat) * t,
                          lon: points[lo].lon + (points[hi].lon - points[lo].lon) * t)
    }

    /// Where the mile (or kilometre) beads go: each whole unit of the run's
    /// distance, placed by its share of the route's length.
    static func beads(points: [RoutePoint], totalMeters: Double, unitMeters: Double) -> [RouteBead] {
        guard totalMeters > 0, unitMeters > 0 else { return [] }
        let cumulative = self.cumulative(points)
        let count = Int((totalMeters / unitMeters).rounded(.down))
        return (1...max(count, 1)).compactMap { k in
            guard k <= count,
                  let p = point(atFraction: Double(k) * unitMeters / totalMeters, points: points, cumulative: cumulative)
            else { return nil }
            return RouteBead(index: k, point: p)
        }
    }

    /// The route cut into stretches of one zone. `zoneAtFraction` gives the
    /// zone at a share (0...1) of the way along the run; neighbouring
    /// segments share their boundary point so the line is unbroken.
    static func segments(points: [RoutePoint], zoneAtFraction: (Double) -> Int) -> [RouteSegment] {
        guard points.count >= 2 else { return [] }
        let cumulative = self.cumulative(points)
        let total = max(cumulative.last ?? 0, 1e-9)
        var segments: [RouteSegment] = []
        var current = RouteSegment(zone: zoneAtFraction(0), points: [points[0]])
        for i in 1..<points.count {
            let zone = zoneAtFraction(cumulative[i] / total)
            if zone == current.zone {
                current.points.append(points[i])
            } else {
                current.points.append(points[i])
                segments.append(current)
                current = RouteSegment(zone: zone, points: [points[i]])
            }
        }
        if current.points.count >= 2 { segments.append(current) }
        return segments
    }
}

/// Fits a route into a viewport, north up and true to shape (longitude is
/// scaled by the cosine of the latitude), leaving `insets` clear. The same
/// fit places the map camera and projects a point onto the screen.
struct RouteProjection: Equatable {
    /// Degrees of latitude per point of screen, and the centre of the viewport.
    let centerLat: Double
    let centerLon: Double
    let pointsPerDegree: Double
    let cosLat: Double
    let viewport: CGSize

    var latitudeDelta: Double { Double(viewport.height) / pointsPerDegree }
    var longitudeDelta: Double { Double(viewport.width) / pointsPerDegree / max(cosLat, 1e-6) }

    /// - Parameters:
    ///   - viewport: the plate's size in points.
    ///   - insets: space the route must stay out of (the title, the lower rulers).
    static func fit(points: [RoutePoint], viewport: CGSize, insets: PlateInsets) -> RouteProjection? {
        guard let first = points.first, viewport.width > 0, viewport.height > 0 else { return nil }
        var minLat = first.lat, maxLat = first.lat, minLon = first.lon, maxLon = first.lon
        for p in points {
            minLat = min(minLat, p.lat); maxLat = max(maxLat, p.lat)
            minLon = min(minLon, p.lon); maxLon = max(maxLon, p.lon)
        }
        let lat0 = (minLat + maxLat) / 2
        let cosLat = cos(lat0 * .pi / 180)
        // The route's size in "degrees of latitude": longitude shrunk by cos(lat).
        let spanY = max(maxLat - minLat, 1e-6)
        let spanX = max((maxLon - minLon) * cosLat, 1e-6)
        let availableW = max(1, viewport.width - insets.leading - insets.trailing)
        let availableH = max(1, viewport.height - insets.top - insets.bottom)
        let scale = min(Double(availableW) / spanX, Double(availableH) / spanY)
        // The route is centred in the free rectangle; the viewport's own centre sits
        // `shift` points away from it.
        let shiftX = Double(viewport.width / 2) - Double(insets.leading + availableW / 2)
        let shiftY = Double(viewport.height / 2) - Double(insets.top + availableH / 2)
        let routeCenterLon = (minLon + maxLon) / 2
        let centerLon = routeCenterLon + shiftX / scale / max(cosLat, 1e-6)
        // Screen y grows downward, latitude upward.
        let centerLat = lat0 - shiftY / scale
        return RouteProjection(centerLat: centerLat, centerLon: centerLon, pointsPerDegree: scale, cosLat: cosLat,
                               viewport: viewport)
    }

    /// How tall the route stands when it is fitted `width` points across (north
    /// up, longitude shrunk by cos(lat)), never taller than `maxHeight` and
    /// never shorter than `minHeight`. A viewport this tall (plus the insets)
    /// leaves the route no empty margin above or below it.
    static func fittedHeight(points: [RoutePoint], width: CGFloat, maxHeight: CGFloat,
                             minHeight: CGFloat = 140) -> CGFloat {
        guard let first = points.first, width > 0 else { return maxHeight }
        var minLat = first.lat, maxLat = first.lat, minLon = first.lon, maxLon = first.lon
        for p in points {
            minLat = min(minLat, p.lat); maxLat = max(maxLat, p.lat)
            minLon = min(minLon, p.lon); maxLon = max(maxLon, p.lon)
        }
        let cosLat = cos((minLat + maxLat) / 2 * .pi / 180)
        let spanY = max(maxLat - minLat, 1e-6)
        let spanX = max((maxLon - minLon) * cosLat, 1e-6)
        let height = CGFloat(Double(width) * spanY / spanX)
        return min(maxHeight, max(height, min(minHeight, maxHeight)))
    }

    /// Where a point lands in the viewport.
    func project(_ p: RoutePoint) -> CGPoint {
        CGPoint(x: Double(viewport.width) / 2 + (p.lon - centerLon) * cosLat * pointsPerDegree,
                y: Double(viewport.height) / 2 - (p.lat - centerLat) * pointsPerDegree)
    }
}

struct PlateInsets: Equatable {
    var top: CGFloat = 0
    var leading: CGFloat = 0
    var bottom: CGFloat = 0
    var trailing: CGFloat = 0
}

// MARK: - The series under the route

/// Heart rate and elevation laid out along the run's distance (0...1), which
/// is the one x axis the plate's lines and the pace ruler share.
struct RunProfile: Equatable {
    struct Sample: Equatable {
        /// Share of the run's distance, 0...1.
        var x: Double
        var value: Double
    }

    /// Heart rate in bpm, smoothed.
    var heartRate: [Sample]
    /// Altitude in metres, smoothed.
    var altitude: [Sample]

    /// Samples averaged on each side: ~95 s of heart rate and ~85 s of
    /// altitude at the 5-second grid.
    static let heartRateWindow = 9
    static let altitudeWindow = 8
    static let maxSamples = 240

    static func make(series: GarminWorkout.Series?, whoop: WorkoutDetail.HRSeries?) -> RunProfile {
        if let series {
            let xs = xPositions(count: max(series.hr?.count ?? 0, series.alt?.count ?? 0), dist: series.dist)
            return RunProfile(
                heartRate: samples(series.hr, xs: xs, window: heartRateWindow),
                altitude: samples(series.alt, xs: xs, window: altitudeWindow))
        }
        if let whoop {
            let xs = xPositions(count: whoop.bpm.count, dist: nil)
            return RunProfile(heartRate: samples(whoop.bpm.map { $0.map(Double.init) }, xs: xs, window: heartRateWindow),
                              altitude: [])
        }
        return RunProfile(heartRate: [], altitude: [])
    }

    /// Each index's share of the distance; by index when the series has no
    /// (or a non-increasing) distance.
    static func xPositions(count: Int, dist: [Double?]?) -> [Double] {
        guard count > 1 else { return [Double](repeating: 0, count: count) }
        if let dist, dist.count >= count {
            var filled: [Double] = []
            var last = 0.0
            for value in dist.prefix(count) {
                if let v = value, v.isFinite, v >= last { last = v }
                filled.append(last)
            }
            if let total = filled.last, total > 0 { return filled.map { $0 / total } }
        }
        return (0..<count).map { Double($0) / Double(count - 1) }
    }

    /// A moving average over the valid samples, decimated to `maxSamples`.
    static func samples(_ values: [Double?]?, xs: [Double], window: Int) -> [Sample] {
        guard let values, values.count == xs.count, values.count >= 2 else { return [] }
        var out: [Sample] = []
        for i in values.indices {
            guard values[i] != nil else { continue }
            let lo = max(0, i - window), hi = min(values.count - 1, i + window)
            let near = (lo...hi).compactMap { values[$0] }.filter(\.isFinite)
            guard !near.isEmpty else { continue }
            out.append(Sample(x: xs[i], value: near.reduce(0, +) / Double(near.count)))
        }
        guard out.count > maxSamples else { return out }
        let step = Double(out.count - 1) / Double(maxSamples - 1)
        return (0..<maxSamples).map { out[min(out.count - 1, Int((Double($0) * step).rounded()))] }
    }

    /// The smoothed heart rate at a share of the distance (nearest sample).
    func heartRate(atFraction x: Double) -> Double? {
        guard !heartRate.isEmpty else { return nil }
        var lo = 0, hi = heartRate.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if heartRate[mid].x <= x { lo = mid } else { hi = mid }
        }
        return abs(heartRate[lo].x - x) <= abs(heartRate[hi].x - x) ? heartRate[lo].value : heartRate[hi].value
    }
}
