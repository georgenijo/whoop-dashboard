import Foundation

// Garmin data on a workout (`garmin` on GET /api/ios/workouts/:id). Everything
// is optional: the server omits the whole object when GARMIN is off or the
// workout has no linked activity, and omits any key it has no value for.
// Mirrors the web lib/garmin/{streams,run-metrics}.ts shapes.

struct GarminWorkout: Decodable {
    let activityId: String?
    let typeKey: String?
    let distanceM: Double?
    let avgHr: Double?
    let maxHr: Double?
    /// Seconds per kilometre.
    let avgPaceSecPerKm: Double?
    let avgCadenceSpm: Double?
    let elevationGainM: Double?
    /// Seconds in Garmin HR zones 1...5.
    let hrZoneSeconds: [Double]?
    let extras: Extras?
    let series: Series?
    let route: Route?
    let laps: [Lap]?
    let session: Session?

    enum CodingKeys: String, CodingKey {
        case activityId = "activity_id"
        case typeKey = "type_key"
        case distanceM = "distance_m"
        case avgHr = "avg_hr"
        case maxHr = "max_hr"
        case avgPaceSecPerKm = "avg_pace_sec_per_km"
        case avgCadenceSpm = "avg_cadence_spm"
        case elevationGainM = "elevation_gain_m"
        case hrZoneSeconds = "hr_zone_seconds"
        case extras, series, route, laps, session
    }

    /// Section by section: a malformed section (wrong type, missing key) drops
    /// just itself, never the rest of the Garmin data or the workout screen.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func opt<T: Decodable>(_ key: CodingKeys) -> T? {
            (try? c.decodeIfPresent(T.self, forKey: key)) ?? nil
        }
        activityId = opt(.activityId)
        typeKey = opt(.typeKey)
        distanceM = opt(.distanceM)
        avgHr = opt(.avgHr)
        maxHr = opt(.maxHr)
        avgPaceSecPerKm = opt(.avgPaceSecPerKm)
        avgCadenceSpm = opt(.avgCadenceSpm)
        elevationGainM = opt(.elevationGainM)
        hrZoneSeconds = opt(.hrZoneSeconds)
        extras = opt(.extras)
        series = opt(.series)
        route = opt(.route)
        laps = opt(.laps)
        session = opt(.session)
    }

    /// Training effect / load / stride / fastest splits / ... All nullable.
    struct Extras: Decodable {
        let aerobicTe: Double?
        let anaerobicTe: Double?
        let teLabel: String?
        let aerobicTeMessage: String?
        let anaerobicTeMessage: String?
        let trainingLoad: Double?
        let avgStrideLengthCm: Double?
        let steps: Double?
        let fastest1kS: Double?
        let fastestMileS: Double?
        let fastest5kS: Double?
        let movingDurationS: Double?
        let elapsedDurationS: Double?
        /// Negative = drained.
        let bodyBatteryDelta: Double?
        let waterMl: Double?
        let vo2max: Double?

        enum CodingKeys: String, CodingKey {
            case aerobicTe = "aerobic_te"
            case anaerobicTe = "anaerobic_te"
            case teLabel = "te_label"
            case aerobicTeMessage = "aerobic_te_message"
            case anaerobicTeMessage = "anaerobic_te_message"
            case trainingLoad = "training_load"
            case avgStrideLengthCm = "avg_stride_length_cm"
            case steps
            case fastest1kS = "fastest_1k_s"
            case fastestMileS = "fastest_mile_s"
            case fastest5kS = "fastest_5k_s"
            case movingDurationS = "moving_duration_s"
            case elapsedDurationS = "elapsed_duration_s"
            case bodyBatteryDelta = "body_battery_delta"
            case waterMl = "water_ml"
            case vo2max
        }

        var hasAny: Bool {
            [aerobicTe, anaerobicTe, trainingLoad, avgStrideLengthCm, steps, fastest1kS,
             fastestMileS, fastest5kS, movingDurationS, elapsedDurationS, bodyBatteryDelta,
             waterMl, vo2max].contains { $0 != nil }
        }
    }

    /// Time-aligned channels on one grid: point `i` is `i * stepSec` seconds
    /// after the first record. A `nil` entry is a gap; a channel is absent when
    /// the file carried none of it.
    struct Series: Decodable {
        let stepSec: Double
        /// bpm
        let hr: [Double?]?
        /// m/s
        let speed: [Double?]?
        /// metres above sea level
        let alt: [Double?]?
        /// steps/min for running
        let cad: [Double?]?
        let pwr: [Double?]?
        /// cumulative metres
        let dist: [Double?]?
        /// millimetres per step
        let stride: [Double?]?

        enum CodingKeys: String, CodingKey {
            case stepSec = "step_sec"
            case hr, speed, alt, cad, pwr, dist, stride
        }
    }

    /// The athlete's own GPS track. Never logged, never shared.
    struct Route: Decodable {
        /// [lat, lon] pairs in degrees.
        let points: [[Double]]
        /// [minLat, minLon, maxLat, maxLon]
        let bbox: [Double]?
    }

    struct Lap: Decodable, Identifiable {
        let index: Int
        let startSec: Double?
        let durationSec: Double?
        let distanceM: Double?
        let avgHr: Double?
        let maxHr: Double?
        let avgSpeedMps: Double?
        let elevGainM: Double?
        let elevLossM: Double?
        let avgCadenceSpm: Double?
        let avgPowerW: Double?

        var id: Int { index }

        enum CodingKeys: String, CodingKey {
            case index
            case startSec = "start_sec"
            case durationSec = "duration_sec"
            case distanceM = "distance_m"
            case avgHr = "avg_hr"
            case maxHr = "max_hr"
            case avgSpeedMps = "avg_speed_mps"
            case elevGainM = "elev_gain_m"
            case elevLossM = "elev_loss_m"
            case avgCadenceSpm = "avg_cadence_spm"
            case avgPowerW = "avg_power_w"
        }
    }

    /// How the athlete rated the session on the watch.
    struct Session: Decodable {
        /// 0-100: 0 very weak ... 100 very strong.
        let feel: Double?
        /// 1-10
        let rpe: Double?
    }
}

/// Where a workout row's data came from, as the server classifies it.
enum WorkoutSourceKind: String {
    case whoop
    case healthkit
    case garmin

    var label: String {
        switch self {
        case .whoop: return "Whoop"
        case .healthkit: return "Apple Health"
        case .garmin: return "Garmin"
        }
    }

    /// Server strings -> kinds, dropping any this build doesn't know.
    static func parse(_ raw: [String]?) -> [WorkoutSourceKind] {
        (raw ?? []).compactMap { WorkoutSourceKind(rawValue: $0) }
    }
}
