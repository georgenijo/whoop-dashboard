#if DEBUG
import Foundation
import SwiftUI

/// Richer synthetic data for the device-check UI tests (`DeviceChecksUITests`):
/// a month of recovery, eight weeks of sessions of every kind, a run with a
/// route, and a week of recovery for Plans. On only with `-COACH_UI_DEVICE_CHECKS 1`
/// next to the base fixtures; everything else keeps the small base data.
///
/// Every value is made up. Dates are relative to the day the test runs, so the
/// windows the screens draw (30 days, 12 weeks) always hold the data. The
/// route is a loop of invented coordinates in open ocean, not anyone's run.
enum DeviceCheckFixtures {
    static var isOn: Bool {
        UIFixtures.isOn && UserDefaults.standard.string(forKey: "COACH_UI_DEVICE_CHECKS") == "1"
    }

    /// How long a response takes. The base fixtures answer instantly, which lets
    /// a screen's first load finish before the screen is on, and it then stays
    /// blank (Plans, opened straight from Today, showed nothing). A real
    /// network never answers that fast, so these tests give it a little time.
    static let latency: TimeInterval = 0.25

    /// The body for a path, or nil to fall through to the base fixtures.
    static func body(for path: String) -> String? {
        guard isOn else { return nil }
        switch path {
        case "/api/ios/dashboard": return dashboard()
        case "/api/ios/activity": return activity()
        case "/api/plans": return plans()
        case "/api/me/anthropic-models": return anthropicModels
        case "/api/me/chatgpt-models": return chatGPTModels
        default:
            if path.hasPrefix("/api/ios/workouts/") {
                return workout(id: String(path.dropFirst("/api/ios/workouts/".count)))
            }
            return nil
        }
    }

    // MARK: Models

    /// A ready Anthropic catalog, newest first, with two older versions the
    /// model sheet folds away; the saved choice is the first, on medium.
    private static let anthropicModels: String = {
        func model(_ id: String, _ name: String, _ efforts: [String]) -> String {
            let list = efforts.map { "\"\($0)\"" }.joined(separator: ",")
            return #"{"id":"\#(id)","display_name":"\#(name)","thinking":"adaptive","efforts":[\#(list)]}"#
        }
        let all = ["off", "low", "medium", "high", "xhigh", "max"]
        let basic = ["off", "low", "medium", "high"]
        let models = [
            model("claude-fable-5-2", "Claude Fable 5.2", all),
            model("claude-opus-5-5", "Claude Opus 5.5", all),
            model("claude-sonnet-5-5", "Claude Sonnet 5.5", basic),
            model("claude-haiku-5-5", "Claude Haiku 5.5", basic),
            model("claude-opus-4-8", "Claude Opus 4.8", basic),
            model("claude-sonnet-4-6", "Claude Sonnet 4.6", basic),
        ]
        return #"{"status":"ready","models":[\#(models.joined(separator: ","))],"recent_failure":null}"#
    }()

    private static let chatGPTModels = """
    {"status":"ready","models":[{"id":"gpt-6.2-sol","display_name":"GPT-6.2-Sol"},{"id":"gpt-6.1-terra","display_name":"GPT-6.1 Terra"}]}
    """

    // MARK: Dates

    private static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = 2
        return calendar
    }

    private static func key(_ date: Date) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// `offset` days before today, as `yyyy-MM-dd`.
    private static func day(_ offset: Int) -> String {
        key(calendar.date(byAdding: .day, value: -offset, to: Date()) ?? Date())
    }

    /// This week's Monday.
    private static var monday: Date {
        let today = calendar.startOfDay(for: Date())
        let weekday = calendar.component(.weekday, from: today)   // 1 = Sunday
        return calendar.date(byAdding: .day, value: -((weekday + 5) % 7), to: today) ?? today
    }

    private static func weekStart(_ weeksAgo: Int) -> Date {
        calendar.date(byAdding: .day, value: -7 * weeksAgo, to: monday) ?? monday
    }

    private static func add(_ days: Int, to date: Date) -> Date {
        calendar.date(byAdding: .day, value: days, to: date) ?? date
    }

    // MARK: Today

    /// A month of recovery that rises and falls, with two days missing.
    private static func dashboard() -> String {
        let trend = (0..<30).reversed().compactMap { ago -> String? in
            guard ago != 11, ago != 12 else { return nil }
            let index = 29 - ago
            let raw = 62 + 24 * sin(Double(index) / 3.2) + Double(index % 5) * 2
            let value = Int(min(96, max(18, raw)).rounded())
            return #"{"date": "\#(day(ago))", "raw": \#(value), "ma7": 62, "ma30": 60}"#
        }.joined(separator: ",\n")
        return """
        {
          "data_date": "\(day(0))",
          "is_fallback": false,
          "recovery_hero": {"score": 71, "hrv_ms": 64.2, "rhr_bpm": 52, "updated_at": "\(day(0))T07:30:00Z"},
          "ai_insight": {"text": "A steady week. Keep the easy days easy.", "created_at": "\(day(0))T07:35:00Z", "is_stale": false},
          "insight_refreshing": false,
          "kpi": [],
          "prs": {},
          "recovery_trend": [\(trend)],
          "today": {"date": "\(day(0))", "workouts": []}
        }
        """
    }

    // MARK: Activity

    private struct Session {
        let id: String
        let weekday: Int   // 0 = Monday
        let sport: String
        let duration: Int
        let distance: Int?
        let strain: Double
    }

    /// Five sessions a week: two runs, two walks and one other.
    private static func sessions(week: Int) -> [Session] {
        let tag = "w\(week)"
        return [
            Session(id: "run-\(tag)-b", weekday: 5, sport: "running", duration: 3000 + week * 60, distance: 6200 + week * 150, strain: 13.2),
            Session(id: "walk-\(tag)-b", weekday: 4, sport: "walking", duration: 2100, distance: nil, strain: 4.1),
            Session(id: "soc-\(tag)", weekday: 2, sport: "soccer", duration: 3600, distance: nil, strain: 11.8),
            Session(id: "run-\(tag)-a", weekday: 1, sport: "running", duration: 2700, distance: 5100 + week * 100, strain: 12.4),
            Session(id: "walk-\(tag)-a", weekday: 0, sport: "walking", duration: 1800, distance: nil, strain: 3.5),
        ]
    }

    private static func activity() -> String {
        let weeks = (0..<8).map { ago -> String in
            let start = weekStart(ago)
            let list = ago == 0 ? [] : sessions(week: ago)
            let runMeters = list.filter { $0.sport == "running" }.reduce(0) { $0 + ($1.distance ?? 0) }
            let seconds = list.reduce(0) { $0 + $1.duration }
            let items = list.map { s in
                let distance = s.distance.map { #", "distance_m": \#($0)"# } ?? ""
                return #"{"id": "\#(s.id)", "date": "\#(key(add(s.weekday, to: start)))", "sport": "\#(s.sport)", "duration_sec": \#(s.duration)\#(distance), "strain": \#(s.strain)}"#
            }.joined(separator: ",\n")
            return """
            {"start": "\(key(start))", "end": "\(key(add(6, to: start)))", "is_current": \(ago == 0), "sessions": [\(items)],
             "totals": {"sessions": \(list.count), "duration_sec": \(seconds), "run_distance_m": \(runMeters)},
             "recovery_avg": \(58 + ago), "sleep_avg_hours": 6.8}
            """
        }.joined(separator: ",\n")
        let distances = (0..<12).map { index -> String in
            let ago = 11 - index
            let meters = ago == 0 ? 0 : 4000 + (index * 1700) % 9000
            return #"{"start": "\#(key(weekStart(ago)))", "distance_m": \#(meters)}"#
        }.joined(separator: ", ")
        let year = calendar.component(.year, from: Date())
        return """
        {
          "today": "\(day(0))",
          "weeks": [\(weeks)],
          "run_distance_by_week": [\(distances)],
          "records": {
            "longest_run": {"workout_id": "run-w1-b", "date": "\(key(add(5, to: weekStart(1))))", "distance_m": 6350, "previous_best_m": 6000},
            "biggest_run_week": {"start": "\(key(weekStart(1)))", "distance_m": 11450, "previous_best_m": 10000}
          },
          "year": {"year": \(year), "sessions": 90, "duration_sec": 250000, "run_distance_m": 180000,
                   "sports": [{"sport": "walking", "sessions": 40}, {"sport": "running", "sessions": 30}],
                   "previous_year_sessions": 70},
          "next_before": null
        }
        """
    }

    // MARK: Plans

    /// A week of recovery, so Plans draws its ground and its seven day labels.
    /// `-COACH_UI_PLANS saved` adds two saved plans, for the saved list and
    /// plan detail; without it the page is the empty state.
    private static func plans() -> String {
        let scores = [58, 66, 72, 49, 63, 69, 71]
        let week = (0..<7).map { index in
            #"{"date": "\#(day(6 - index))", "recovery_score": \#(scores[index])}"#
        }.joined(separator: ", ")
        let saved = UserDefaults.standard.string(forKey: "COACH_UI_PLANS") == "saved" ? savedPlans : ""
        return """
        {"plans": [\(saved)], "recovery": {"today": {"date": "\(day(0))", "recovery_score": 71, "band": "high"}, "week": [\(week)]}}
        """
    }

    /// Two made-up plans: a four-day strength split and a two-session running week.
    private static var savedPlans: String {
        """
        {"id": 11, "title": "Lower body, heavy", "tag": "strength", "description": "A four day strength split.",
         "created_by": "coach", "is_active": true,
         "plan": {"days": [
           {"name": "Lower body, heavy", "focus": "legs", "intensity": "hard", "exercises": [
             {"name": "Back squat", "scheme": "5x5 @ 80%", "note": "Reset between reps"},
             {"name": "Romanian deadlift", "scheme": "4x8", "note": null},
             {"name": "Walking lunge", "scheme": "3x12/leg", "note": null},
             {"name": "Calf raise", "scheme": "4x20", "note": null}]},
           {"name": "Upper body, push", "focus": "chest, shoulders", "intensity": "moderate", "exercises": [
             {"name": "Bench press", "scheme": "4x6", "note": null},
             {"name": "Overhead press", "scheme": "4x8", "note": null}]},
           {"name": "Active recovery", "focus": "mobility", "intensity": "reduced", "exercises": [
             {"name": "Zone 2 bike", "scheme": "30 min", "note": "Keep the heart rate under 140"}]},
           {"name": "Rest", "focus": null, "intensity": "rest", "exercises": []}],
          "why": "Recovery is high, so the hard leg day moved up. Target strain 14 to 16."},
         "recovery_context": {"recovery_score": 84.0, "hrv_trend_pct": 18.0, "note": "HRV is up 18%, a green light for a hard session."},
         "created_at": "\(day(12))T08:00:00.000Z", "updated_at": "\(day(5))T08:00:00.000Z"},
        {"id": 12, "title": "Easy week", "tag": "running", "description": "Two runs around a rest day.",
         "created_by": "coach", "is_active": false,
         "plan": {"days": [
           {"name": "Easy run", "focus": "aerobic", "intensity": "moderate", "exercises": [
             {"name": "Run", "scheme": "40 min easy", "note": "Talking pace"}]},
           {"name": "Tempo", "focus": "threshold", "intensity": "hard", "exercises": [
             {"name": "Warm up", "scheme": "10 min", "note": null},
             {"name": "Tempo", "scheme": "3 x 8 min", "note": "2 min easy between"}]}],
          "why": "A lighter week after the long run."},
         "recovery_context": null,
         "created_at": "\(day(20))T08:00:00.000Z", "updated_at": "\(day(20))T08:00:00.000Z"}
        """
    }

    // MARK: Workout

    /// A run is a loop of invented coordinates with a heart-rate series; any
    /// other workout is plain, with no route.
    private static func workout(id: String) -> String {
        let isRun = id.hasPrefix("run-")
        let date = day(7)
        let garmin = isRun ? """
        , "garmin": {
          "activity_id": "fixture", "type_key": "running", "distance_m": 8046, "avg_hr": 151, "max_hr": 176,
          "avg_pace_sec_per_km": 330, "avg_cadence_spm": 168, "elevation_gain_m": 42,
          "extras": {"moving_duration_s": 2650, "elapsed_duration_s": 2700},
          "series": {"step_sec": 5, "hr": \(series { 128 + 30 * sin(Double($0) / 40) }),
                     "speed": \(series { 3.0 + 0.3 * sin(Double($0) / 25) }),
                     "alt": \(series { 18 + 8 * sin(Double($0) / 60) }),
                     "dist": \(series { Double($0) * 15.2 })},
          "route": {"points": \(route())},
          "laps": [\(laps())]
        }
        """ : ""
        return """
        {
          "id": "\(id)", "date": "\(date)", "sport": "\(isRun ? "running" : "walking")", "source": "whoop",
          "start_local": "\(date)T07:00:00", "end_local": "\(date)T07:45:00",
          "duration_sec": 2700, "strain": 12.4, "avg_hr": 151, "max_hr": 176, "kilojoule": 1800,
          "distance_m": \(isRun ? 8046 : 3000),
          "zones": {"z0_ms": 60000, "z1_ms": 300000, "z2_ms": 900000, "z3_ms": 800000, "z4_ms": 500000, "z5_ms": 140000},
          "profile": {"max_hr": 190, "resting_hr": 52},
          "sources": ["whoop"]\(garmin)
        }
        """
    }

    private static func series(_ value: (Int) -> Double) -> String {
        "[" + (0..<540).map { String(format: "%.2f", value($0)) }.joined(separator: ",") + "]"
    }

    /// A closed loop about 600 m across, centred on (1.0, 1.0): open water.
    private static func route() -> String {
        let points = (0...140).map { i -> String in
            let t = Double(i) / 140 * 2 * Double.pi
            let lat = 1.0 + 0.0030 * sin(t) + 0.0006 * sin(3 * t)
            let lon = 1.0 + 0.0048 * cos(t) + 0.0008 * cos(2 * t)
            return String(format: "[%.6f,%.6f]", lat, lon)
        }
        return "[" + points.joined(separator: ",") + "]"
    }

    private static func laps() -> String {
        (1...5).map { index in
            #"{"index": \#(index), "start_sec": \#((index - 1) * 530), "duration_sec": 530, "distance_m": 1609, "avg_hr": \#(145 + index * 2), "max_hr": 170, "avg_speed_mps": 3.0, "elev_gain_m": 8, "elev_loss_m": 8, "avg_cadence_spm": 168}"#
        }.joined(separator: ", ")
    }
}
/// What the app saw while a gesture was in progress, for `DeviceChecksUITests`.
/// XCUITest cannot read the screen while its own finger is down, so the views
/// that matter note what they showed (the scrub readout's text, the route
/// plate's frame) and the test reads the notes afterwards. Only with fixtures
/// on and `-COACH_UI_PROBES 1`.
final class UIProbe: @unchecked Sendable {
    static let shared = UIProbe()
    static let keys = ["scrub", "plate"]
    private let lock = NSLock()
    private var notes: [String: [String]] = [:]

    func record(_ key: String, _ value: String) {
        guard UIFixtures.probesOn else { return }
        lock.lock(); defer { lock.unlock() }
        var list = notes[key, default: []]
        list.append(value)
        if list.count > 300 { list.removeFirst(list.count - 300) }
        notes[key] = list
    }

    func text(_ key: String) -> String {
        lock.lock(); defer { lock.unlock() }
        return ((notes[key] ?? []).joined(separator: "\n")) + "\n"
    }
}

/// One almost-invisible label per probe key (`ui-probe-<key>`), like the stall
/// probe's. XCUITest reads it through the accessibility tree, so it cannot be
/// hidden there; it is mounted only when the tests ask (`UIFixtures.probesOn`).
struct UIProbeLabel: View {
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.2)) { context in
            VStack(spacing: 0) {
                ForEach(UIProbe.keys, id: \.self) { key in
                    Text("t=\(Int(context.date.timeIntervalSince1970 * 10) % 1000)\n" + UIProbe.shared.text(key))
                        .font(.system(size: 1))
                        .foregroundStyle(.clear)
                        .lineLimit(1)
                        .accessibilityIdentifier("ui-probe-\(key)")
                }
            }
            .allowsHitTesting(false)
        }
    }
}
#endif
