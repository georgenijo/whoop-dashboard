import Foundation
@testable import Coach

/// Synthetic data for the Activity tests and renders. Nothing here is a real
/// person's, place's or date's data: the routes are made-up loops, one in open
/// ocean and one over a generic inland area.
enum ActivityFixtures {
    /// A Monday, with nothing logged yet.
    static let today = "2026-12-07"
    static let units = ActivityUnits(usesMiles: true, locale: Locale(identifier: "en_US"))
    static let kmUnits = ActivityUnits(usesMiles: false, locale: Locale(identifier: "en_US"))

    static func session(_ id: String, _ date: String, _ sport: String, seconds: Double, meters: Double? = nil,
                        strain: Double? = nil) -> ActivityPayload.Session {
        .init(id: id, date: date, sport: sport, durationSec: seconds, distanceM: meters, strain: strain)
    }

    /// Last week (Nov 30 to Dec 6) holds three runs, a soccer game and a walk;
    /// the week before has a doubled run day. This week has nothing yet.
    static func payload(currentEmpty: Bool = true) -> ActivityPayload {
        let current = ActivityPayload.Week(start: "2026-12-07", end: "2026-12-13", isCurrent: true, sessions: [],
                                           totals: .init(sessions: 0, durationSec: 0, runDistanceM: 0),
                                           steps: [.init(date: "2026-12-07", steps: 4210, distanceM: 3100)])
        let last = ActivityPayload.Week(
            start: "2026-11-30", end: "2026-12-06", sessions: [
                session("run-a", "2026-12-06", "running", seconds: 4260, meters: 8369, strain: 16.4),
                session("soc-a", "2026-12-06", "soccer", seconds: 3780, strain: 12.1),
                session("run-b", "2026-12-03", "running", seconds: 3600, meters: 7080, strain: 14.0),
                session("walk-a", "2026-12-01", "walking", seconds: 2280, strain: 4.6),
                session("run-long", "2026-11-30", "running", seconds: 4900, meters: 10940, strain: 15.0),
            ],
            totals: .init(sessions: 5, durationSec: 18820, runDistanceM: 26389), recoveryAvg: 64.2, sleepAvgHours: 6.9,
            steps: zip(["2026-11-30", "2026-12-01", "2026-12-02", "2026-12-03", "2026-12-04", "2026-12-05", "2026-12-06"],
                       [16020, 9100, 7450, 14800, 6230, 11240, 15560]).map {
                .init(date: $0, steps: $1, distanceM: Double($1) * 0.78)
            })
        let before = ActivityPayload.Week(
            start: "2026-11-23", end: "2026-11-29", sessions: [
                session("run-c", "2026-11-28", "running", seconds: 2400, meters: 5000, strain: 11.0),
                session("run-d", "2026-11-28", "running", seconds: 600, meters: 1000, strain: 8.0),
                session("walk-b", "2026-11-26", "walking", seconds: 1800, strain: 3.0),
                session("run-e", "2026-11-24", "running", seconds: 3600, meters: 8000, strain: 13.0),
            ],
            totals: .init(sessions: 4, durationSec: 8400, runDistanceM: 14000), recoveryAvg: 58.0, sleepAvgHours: 6.4,
            steps: [.init(date: "2026-11-26", steps: 8000), .init(date: "2026-11-28", steps: 12000)])
        let starts = ["2026-09-21", "2026-09-28", "2026-10-05", "2026-10-12", "2026-10-19", "2026-10-26", "2026-11-02",
                      "2026-11-09", "2026-11-16", "2026-11-23", "2026-11-30", "2026-12-07"]
        let meters: [Double] = [0, 0, 0, 0, 3200, 5100, 6400, 9800, 11200, 14000, 26389, 0]
        let avgSteps: [Double?] = [nil, 7400, 8100, 6900, 9050, 8800, 7700, 9900, 10400, 10000, 11486, 4210]
        return ActivityPayload(
            today: today, weeks: [current, last, before],
            runDistanceByWeek: zip(starts, meters).map { .init(start: $0, distanceM: $1) },
            stepsByWeek: zip(starts, avgSteps).map { .init(start: $0, avgSteps: $1) },
            records: .init(longestRun: .init(workoutId: "run-long", date: "2026-11-30", distanceM: 10940, previousBestM: 8000),
                           biggestRunWeek: .init(start: "2026-11-30", distanceM: 26389, previousBestM: 14000)),
            year: .init(year: 2026, sessions: 140, durationSec: 400_000, runDistanceM: 210_000,
                        sports: [.init(sport: "walking", sessions: 60), .init(sport: "weightlifting", sessions: 30),
                                 .init(sport: "running", sessions: 22), .init(sport: "soccer", sessions: 18)]),
            nextBefore: "2026-11-23")
    }

    // MARK: A run with a route

    /// Where the made-up land loop is centred: a generic inland area, chosen
    /// for having streets and labels under the route, and not anywhere a real
    /// person runs.
    static let landCenter = (lat: 38.9, lon: -95.2)

    /// A made-up loop of about 8 km, centred in open ocean by default, or over
    /// land with `center: landCenter`, where the map has street labels for the
    /// title and the mile numbers to be set over.
    static func loopRoute(count: Int = 360, center: (lat: Double, lon: Double) = (0.5, -150.0)) -> [[Double]] {
        // A degree of longitude is shorter away from the equator.
        let stretch = 1 / cos(center.lat * .pi / 180)
        return (0..<count).map { i in
            let t = Double(i) / Double(count - 1)
            let angle = 2 * Double.pi * t
            let wobble = 1 + 0.22 * sin(3 * angle) + 0.1 * cos(5 * angle)
            let lat = center.lat + 0.013 * sin(angle) * wobble
            let lon = center.lon + 0.017 * stretch * (cos(angle) - 1) * wobble * (1 + 0.15 * sin(angle))
            return [lat, lon]
        }
    }

    /// Five full miles and a short last lap: 13:30-ish pace, easy out, harder in the middle.
    static let lapSeconds: [Double] = [842, 818, 795, 826, 861]

    static func workout(route: Bool = true, onLand: Bool = false, garmin: Bool = true, whoopAvgHr: Int = 158, garminAvgHr: Double = 141,
                        sport: String = "running", id: String = "run-a", distanceM: Double? = 8369) throws -> WorkoutDetail {
        var object: [String: Any] = [
            "id": id, "date": "2026-12-06", "sport": sport, "source": "whoop",
            "start_local": "2026-12-06T09:40:00", "end_local": "2026-12-06T10:51:00",
            "duration_sec": 4260, "strain": 16.4, "avg_hr": whoopAvgHr, "max_hr": 181, "kilojoule": 2400,
            "zones": ["z0_ms": 60_000, "z1_ms": 480_000, "z2_ms": 1_380_000, "z3_ms": 2_580_000, "z4_ms": 780_000, "z5_ms": 0],
            "hr_series": NSNull(), "profile": ["max_hr": 190, "resting_hr": 52], "derived": NSNull(),
            "sources": garmin ? ["whoop", "garmin"] : ["whoop"],
        ]
        if let distanceM { object["distance_m"] = distanceM }
        if garmin {
            let miles = 1609.344
            var laps: [[String: Any]] = lapSeconds.enumerated().map { i, s in
                ["index": i + 1, "start_sec": lapSeconds.prefix(i).reduce(0, +), "duration_sec": s, "distance_m": miles,
                 "avg_hr": 140 + Double(i) * 3, "max_hr": 160, "avg_speed_mps": miles / s]
            }
            laps.append(["index": 6, "start_sec": lapSeconds.reduce(0, +), "duration_sec": 160, "distance_m": 322.0,
                         "avg_hr": 160, "max_hr": 168, "avg_speed_mps": 2.0])
            // 5-second series: distance from the laps' speeds, a ramping heart rate, rolling hills.
            var dist: [Double] = [], hr: [Double] = [], alt: [Double] = []
            var covered = 0.0
            let total = lapSeconds.reduce(0, +) + 160
            let bounds = lapSeconds.indices.map { lapSeconds.prefix($0 + 1).reduce(0, +) }
            for i in 0..<Int(total / 5) {
                let t = Double(i) * 5
                let lap = bounds.firstIndex { t < $0 }
                let speed = lap.map { miles / lapSeconds[$0] } ?? 2.0
                covered += speed * 5
                dist.append(covered)
                let progress = t / total
                hr.append(118 + 44 * min(1, progress * 2.2) + 5 * sin(t / 40) + (progress > 0.55 ? 6 * sin(t / 90) : 0))
                alt.append(30 + 14 * sin(progress * 5.5) + 6 * sin(progress * 17))
            }
            var g: [String: Any] = [
                "activity_id": "g1", "type_key": sport, "distance_m": distanceM ?? covered, "avg_hr": garminAvgHr,
                "max_hr": 174, "avg_pace_sec_per_km": 520, "elevation_gain_m": 71, "hr_zone_seconds": [480, 1380, 2580, 780, 0],
                "extras": ["moving_duration_s": 4230, "elapsed_duration_s": 4290, "fastest_mile_s": 795],
                "series": ["step_sec": 5, "hr": hr, "dist": dist, "alt": alt],
                "laps": laps,
            ]
            if route { g["route"] = ["points": onLand ? loopRoute(center: landCenter) : loopRoute()] }
            object["garmin"] = g
        }
        return try JSONDecoder().decode(WorkoutDetail.self, from: JSONSerialization.data(withJSONObject: object))
    }

    // MARK: Metric history

    /// Thirty days ending on `today`: a hill, a dip and a recent drop.
    static func recoveryPoints(days: Int = 30, today: CalendarDay = CalendarDay(key: "2026-12-07")!) -> [MetricPoint] {
        (0..<days).map { i in
            let value = 56 + 22 * sin(Double(i) / 4.3) + (i > days - 4 ? -14 : 0)
            return MetricPoint(day: today.adding(days: -(days - 1 - i)), value: min(98, max(22, value)).rounded())
        }
    }
}
