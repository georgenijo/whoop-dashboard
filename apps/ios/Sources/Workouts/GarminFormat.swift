import Foundation

/// Pure formatting and shaping for the Garmin workout sections. Mirrors the web
/// `GarminRunMetricsCard`, `GarminSplitsCard`, `GarminStreamCharts` and
/// `GarminZonesCard` so both clients say the same thing about a run.
enum GarminFormat {
    // MARK: Time and pace

    /// "m:ss", or "h:mm:ss" from an hour up.
    static func clock(_ seconds: Double?) -> String {
        guard let seconds, seconds.isFinite else { return "—" }
        let total = max(0, Int(seconds.rounded()))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    /// Seconds per km from m/s; nil when standing still (<= 0.3 m/s).
    static func paceSecPerKm(fromSpeed mps: Double?) -> Double? {
        guard let mps, mps.isFinite, mps > 0.3 else { return nil }
        return 1000 / mps
    }

    /// "5:30" from seconds per km.
    static func pace(_ secPerKm: Double?) -> String {
        clock(secPerKm)
    }

    /// Axis label for an elapsed-seconds value: "h:mm".
    static func elapsedAxis(_ seconds: Double) -> String {
        let minutes = Int((seconds / 60).rounded())
        return String(format: "%d:%02d", minutes / 60, minutes % 60)
    }

    // MARK: Feel / RPE

    private static let feelLabels = ["Very weak", "Weak", "Normal", "Strong", "Very strong"]

    /// Garmin's feel value (0-100 in steps of 25) as its label.
    static func feelLabel(_ feel: Double?) -> String? {
        guard let feel, feel.isFinite, feel >= 0, feel <= 100 else { return nil }
        return feelLabels[min(4, Int((feel / 25).rounded()))]
    }

    // MARK: Numbers

    /// 1234.5 -> "1,235" (always en_US grouping, like the web card).
    static func grouped(_ value: Double) -> String {
        Int(value.rounded()).formatted(.number.locale(Locale(identifier: "en_US")))
    }

    private static func oneDecimal(_ v: Double) -> String { String(format: "%.1f", v) }

    private static func intOrOneDecimal(_ v: Double) -> String {
        v == v.rounded() ? String(Int(v)) : oneDecimal(v)
    }

    /// "+20", "−20" (a real minus sign), "0".
    static func signedChange(_ delta: Double) -> String {
        let d = Int(delta.rounded())
        if d > 0 { return "+\(d)" }
        if d < 0 { return "−\(abs(d))" }
        return "0"
    }

    // MARK: Run metrics card

    struct MetricItem: Equatable, Identifiable {
        let key: String
        let label: String
        let value: String
        var unit: String? = nil
        var sub: String? = nil
        /// Carries a long message; given the full card width.
        var wide: Bool = false

        var id: String { key }
    }

    /// The run-metrics cells, in the web card's order. A missing value hides its
    /// cell; an empty result means the card is not shown.
    static func metricItems(extras e: GarminWorkout.Extras?, session: GarminWorkout.Session?) -> [MetricItem] {
        var items: [MetricItem] = []

        if let te = e?.aerobicTe {
            let sub = [e?.teLabel, e?.aerobicTeMessage].compactMap { $0 }.joined(separator: " · ")
            items.append(MetricItem(key: "aerobic_te", label: "Aerobic effect", value: oneDecimal(te),
                                    sub: sub.isEmpty ? nil : sub, wide: e?.aerobicTeMessage != nil))
        }
        if let te = e?.anaerobicTe {
            items.append(MetricItem(key: "anaerobic_te", label: "Anaerobic effect", value: oneDecimal(te),
                                    sub: e?.anaerobicTeMessage, wide: e?.anaerobicTeMessage != nil))
        }
        if let load = e?.trainingLoad {
            items.append(MetricItem(key: "training_load", label: "Training load", value: grouped(load),
                                    sub: "Garmin's model, not Whoop strain"))
        }
        if let feel = session?.feel {
            items.append(MetricItem(key: "feel", label: "Feel",
                                    value: feelLabel(feel) ?? intOrOneDecimal(feel),
                                    sub: "\(intOrOneDecimal(feel))/100 · your rating"))
        }
        if let rpe = session?.rpe {
            items.append(MetricItem(key: "rpe", label: "Perceived effort", value: intOrOneDecimal(rpe),
                                    unit: "/10", sub: "RPE · your rating"))
        }
        if let moving = e?.movingDurationS {
            var sub: String?
            if let elapsed = e?.elapsedDurationS, elapsed - moving >= 30 { sub = "\(clock(elapsed)) elapsed" }
            items.append(MetricItem(key: "moving", label: "Moving time", value: clock(moving), sub: sub))
        }
        if let stride = e?.avgStrideLengthCm {
            items.append(MetricItem(key: "stride", label: "Stride length", value: oneDecimal(stride),
                                    unit: "cm", sub: "average"))
        }
        if let steps = e?.steps {
            items.append(MetricItem(key: "steps", label: "Steps", value: grouped(steps)))
        }
        let fastest: [(String, String, Double?)] = [
            ("fastest_1k", "Fastest 1 km", e?.fastest1kS),
            ("fastest_mile", "Fastest mile", e?.fastestMileS),
            ("fastest_5k", "Fastest 5 km", e?.fastest5kS),
        ]
        for (key, label, sec) in fastest {
            if let sec { items.append(MetricItem(key: key, label: label, value: clock(sec))) }
        }
        if let bb = e?.bodyBatteryDelta {
            items.append(MetricItem(key: "body_battery", label: "Body Battery", value: signedChange(bb),
                                    sub: "change over the run"))
        }
        if let water = e?.waterMl {
            items.append(MetricItem(key: "water", label: "Fluid loss", value: grouped(water), unit: "ml",
                                    sub: "estimated sweat loss"))
        }
        if let vo2 = e?.vo2max {
            items.append(MetricItem(key: "vo2max", label: "Run VO2 max", value: intOrOneDecimal(vo2),
                                    sub: "Garmin estimate"))
        }
        return items
    }

    // MARK: Zones

    /// True when the seconds array has the five zones and some time in them.
    static func hasZones(_ seconds: [Double]?) -> Bool {
        guard let seconds, seconds.count >= 5 else { return false }
        return seconds.prefix(5).reduce(0) { $0 + ($1 > 0 ? $1 : 0) } > 0
    }

    // MARK: Splits

    struct SplitRow: Identifiable, Equatable {
        let id: Int
        let lap: Int
        let distance: String
        let time: String
        let pace: String
        let hr: String
        let elevation: String
        let cadence: String
        let isFastest: Bool
    }

    /// Lap rows with the fastest real lap flagged. A short cool-down tail is
    /// never picked: only laps at least half the longest lap compete, and at
    /// least two must (same rule as the web card).
    static func splitRows(_ laps: [GarminWorkout.Lap]) -> [SplitRow] {
        guard !laps.isEmpty else { return [] }
        let paces = laps.map { paceSecPerKm(fromSpeed: $0.avgSpeedMps) }
        let longest = laps.map { $0.distanceM ?? 0 }.max() ?? 0
        let comparable = zip(laps, paces).compactMap { lap, pace -> Double? in
            guard let pace, (lap.distanceM ?? 0) >= longest * 0.5 else { return nil }
            return pace
        }
        let fastest = comparable.count > 1 ? comparable.min() : nil
        return laps.enumerated().map { i, l in
            let elev: String
            if l.elevGainM != nil || l.elevLossM != nil {
                elev = "+\(Int((l.elevGainM ?? 0).rounded()))/−\(Int((l.elevLossM ?? 0).rounded()))"
            } else {
                elev = "—"
            }
            return SplitRow(
                id: l.index,
                lap: l.index,
                distance: l.distanceM.map { String(format: "%.2f", $0 / 1000) } ?? "—",
                time: clock(l.durationSec),
                pace: paces[i].map { clock($0) } ?? "—",
                hr: l.avgHr.map { String(Int($0.rounded())) } ?? "—",
                elevation: elev,
                cadence: l.avgCadenceSpm.map { String(Int($0.rounded())) } ?? "—",
                isFastest: fastest != nil && paces[i] == fastest
            )
        }
    }

    // MARK: Stream charts

    enum Channel: String, CaseIterable, Identifiable {
        case pace, elevation, cadence, stride

        var id: String { rawValue }

        var title: String {
            switch self {
            case .pace: return "Pace"
            case .elevation: return "Elevation"
            case .cadence: return "Cadence"
            case .stride: return "Stride length"
            }
        }

        var unit: String {
            switch self {
            case .pace: return "/km"
            case .elevation: return "m"
            case .cadence: return "spm"
            case .stride: return "cm"
            }
        }

        /// Pace spikes (a stop, a walk break) and cadence/stride dropouts would
        /// flatten the whole run: those axes clip to the 3rd..97th percentile.
        var clipsOutliers: Bool { self != .elevation }

        func format(_ v: Double) -> String {
            switch self {
            case .pace: return GarminFormat.clock(v)
            case .elevation, .cadence: return String(Int(v.rounded()))
            case .stride: return String(format: "%.0f", v)
            }
        }
    }

    struct ChartPoint: Identifiable, Equatable {
        let id: Int
        /// Elapsed seconds.
        let t: Double
        let value: Double
        /// Consecutive points with the same segment are joined; a gap starts a new one.
        let segment: Int
    }

    struct ChannelChart: Equatable {
        let channel: Channel
        let points: [ChartPoint]
        let domain: ClosedRange<Double>
        let average: Double
    }

    /// Trailing mean of speed over ~30 s, so pace is readable at 5 s resolution.
    static let paceSmoothSeconds = 30.0

    /// Values for one channel in display units (pace sec/km, stride cm), with
    /// `nil` for gaps.
    static func channelValues(_ series: GarminWorkout.Series, _ channel: Channel) -> [Double?]? {
        switch channel {
        case .pace:
            guard let speed = series.speed, series.stepSec > 0 else { return nil }
            let win = max(1, Int((paceSmoothSeconds / series.stepSec).rounded()))
            return speed.indices.map { i in
                var sum = 0.0
                var count = 0
                for j in max(0, i - win + 1)...i {
                    if let v = speed[j] { sum += v; count += 1 }
                }
                return count > 0 ? paceSecPerKm(fromSpeed: sum / Double(count)) : nil
            }
        case .elevation:
            return series.alt
        case .cadence:
            return series.cad
        case .stride:
            // FIT records step length in millimetres; the chart reads centimetres.
            return series.stride.map { $0.map { $0.map { $0 / 10 } } }
        }
    }

    private static func percentile(_ sorted: [Double], _ p: Double) -> Double {
        sorted[min(sorted.count - 1, max(0, Int((p * Double(sorted.count - 1)).rounded(.down))))]
    }

    /// One chart's points + y domain, or nil when the channel has too little
    /// data or is flat zero (a watch with no power meter reports 0 W; a sensor
    /// that was never there is not worth a chart).
    static func chart(_ series: GarminWorkout.Series, _ channel: Channel) -> ChannelChart? {
        guard series.stepSec > 0, let raw = channelValues(series, channel) else { return nil }
        let values = raw.compactMap { $0 }
        guard values.count >= 2 else { return nil }
        let sorted = values.sorted()
        guard let top = sorted.last, top > 0 else { return nil }

        let lo = channel.clipsOutliers ? percentile(sorted, 0.03) : sorted[0]
        let hi = channel.clipsOutliers ? percentile(sorted, 0.97) : top
        let pad = max((hi - lo) * 0.08, channel == .elevation ? 2 : 1)
        let domain = max(0, (lo - pad).rounded(.down))...(hi + pad).rounded(.up)

        var points: [ChartPoint] = []
        var segment = 0
        var inGap = false
        for (i, v) in raw.enumerated() {
            guard let v else { inGap = true; continue }
            if inGap && !points.isEmpty { segment += 1 }
            inGap = false
            let clamped = min(domain.upperBound, max(domain.lowerBound, v))
            points.append(ChartPoint(id: i, t: Double(i) * series.stepSec, value: clamped, segment: segment))
        }
        let average = values.reduce(0, +) / Double(values.count)
        return ChannelChart(channel: channel, points: points, domain: domain, average: average)
    }

    // MARK: Route

    struct RouteFrame: Equatable {
        let centerLat: Double
        let centerLon: Double
        let spanLat: Double
        let spanLon: Double
    }

    /// Valid [lat, lon] pairs only.
    static func validPoints(_ route: GarminWorkout.Route) -> [(lat: Double, lon: Double)] {
        route.points.compactMap { p in
            guard p.count == 2, p[0].isFinite, p[1].isFinite,
                  (-90...90).contains(p[0]), (-180...180).contains(p[1]) else { return nil }
            return (lat: p[0], lon: p[1])
        }
    }

    /// Camera frame around the whole track with breathing room. Uses the
    /// payload bbox (full-resolution track) when valid, else the points.
    static func routeFrame(_ route: GarminWorkout.Route) -> RouteFrame? {
        let pts = validPoints(route)
        guard pts.count >= 2 else { return nil }
        var minLat = pts.map(\.lat).min()!
        var maxLat = pts.map(\.lat).max()!
        var minLon = pts.map(\.lon).min()!
        var maxLon = pts.map(\.lon).max()!
        if let b = route.bbox, b.count == 4, b.allSatisfy({ $0.isFinite }),
           b[0] <= b[2], b[1] <= b[3], (-90...90).contains(b[0]), (-90...90).contains(b[2]),
           (-180...180).contains(b[1]), (-180...180).contains(b[3]) {
            minLat = min(minLat, b[0]); minLon = min(minLon, b[1])
            maxLat = max(maxLat, b[2]); maxLon = max(maxLon, b[3])
        }
        // ~1.35x the track, never tighter than ~200 m.
        let spanLat = max((maxLat - minLat) * 1.35, 0.002)
        let spanLon = max((maxLon - minLon) * 1.35, 0.002)
        return RouteFrame(centerLat: (minLat + maxLat) / 2, centerLon: (minLon + maxLon) / 2,
                          spanLat: min(spanLat, 180), spanLon: min(spanLon, 360))
    }
}

extension GarminWorkout {
    /// The watch's per-second HR as an app-style HR series (beats the
    /// HealthKit stream's ~1 point per 5 s, as on web). nil without HR data.
    var hrSeries: WorkoutDetail.HRSeries? {
        guard let series, let hr = series.hr, series.stepSec > 0,
              hr.contains(where: { $0 != nil }) else { return nil }
        return WorkoutDetail.HRSeries(
            intervalSec: series.stepSec,
            startOffsetSec: 0,
            bpm: hr.map { $0.map { Int($0.rounded()) } }
        )
    }
}
