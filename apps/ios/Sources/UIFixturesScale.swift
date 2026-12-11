#if DEBUG
import Foundation

/// Fixtures at the size of a long-time user's account (`-COACH_UI_FIXTURES scale`):
/// about 950 workouts over three years, a year and more of daily figures, and
/// 35 conversations with long Markdown replies. The small fixtures (`1`) are
/// too light to show a cost that grows with history; this is the same app,
/// the same screens, with the data a real account has.
///
/// Everything is generated, deterministically, from a fixed seed. Nothing here
/// is a real person's data: no real dates, titles, values or places. The
/// routes loop around (0°, 0°) in the Gulf of Guinea, which has no land.
enum ScaleFixtures {
    static let today = "2026-12-07"
    static let workoutCount = 950
    static let threadCount = 35

    // MARK: Randomness

    /// A small deterministic generator (SplitMix64), so every run sees the same data.
    struct Rng {
        var state: UInt64
        init(seed: UInt64) { state = seed }
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
        mutating func range(_ low: Double, _ high: Double) -> Double { low + (high - low) * unit() }
        mutating func int(_ count: Int) -> Int { Int(next() % UInt64(max(count, 1))) }
        mutating func pick<T>(_ items: [T]) -> T { items[int(items.count)] }
    }

    /// A hash that is the same in every process (`hashValue` is seeded per launch).
    private static func stable(_ text: String) -> Int {
        var hash: UInt64 = 0xCBF2_9CE4_8422_2325
        for byte in text.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01B3 }
        return Int(hash >> 2)
    }

    // MARK: Calendar

    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 2
        return calendar
    }()

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private static func date(_ key: String) -> Date { dayFormatter.date(from: key)! }
    private static func key(_ date: Date) -> String { dayFormatter.string(from: date) }
    private static func shift(_ date: Date, days: Int) -> Date { calendar.date(byAdding: .day, value: days, to: date)! }

    /// Monday of the week holding `date`.
    private static func monday(of date: Date) -> Date {
        let weekday = calendar.component(.weekday, from: date)   // 1 = Sunday
        return shift(date, days: -((weekday + 5) % 7))
    }

    // MARK: Workouts

    struct Workout {
        var id: String
        var date: String
        var start: String
        var sport: String
        var durationSec: Double
        var distanceM: Double?
        var strain: Double
        var avgHr: Double
        var hasRoute: Bool
    }

    /// About `workoutCount` sessions over about three years ending today,
    /// newest first. Runs and walks carry a distance; some runs a route.
    static let workouts: [Workout] = {
        var rng = Rng(seed: 0xC0AC_4001)
        let end = date(today)
        let days = 3 * 365
        var all: [Workout] = []
        for offset in 0..<days {
            let day = shift(end, days: -offset)
            // About 6 sessions a week, a little fewer in the deep past, and one
            // week in eight with none (an injury, a trip).
            let weekIndex = offset / 7
            let quietWeek = weekIndex % 8 == 5
            let chance = quietWeek ? 0.0 : 0.9 - Double(offset) / Double(days) * 0.14
            guard rng.unit() < chance else { continue }
            let sessions = rng.unit() < 0.2 ? 2 : 1
            for slot in 0..<sessions {
                let roll = rng.unit()
                let sport: String
                switch roll {
                case ..<0.34: sport = "running"
                case ..<0.62: sport = "walking"
                case ..<0.72: sport = "cycling"
                case ..<0.82: sport = "functional-fitness"
                case ..<0.89: sport = "soccer"
                case ..<0.94: sport = "yoga"
                default: sport = "swimming"
                }
                var duration = rng.range(1500, 4800)
                var distance: Double?
                switch sport {
                case "running":
                    let pace = rng.range(5.0, 6.6) * 60            // seconds per km
                    duration = rng.range(1500, 5400)
                    distance = duration / pace * 1000
                case "walking":
                    duration = rng.range(1200, 4200)
                    distance = duration / (rng.range(10.5, 12.5) * 60) * 1000
                case "cycling":
                    distance = duration / 3600 * rng.range(18, 27) * 1000
                default: break
                }
                let hour = slot == 0 ? 6 + rng.int(4) : 17 + rng.int(3)
                let minute = rng.int(60)
                let stamp = String(format: "%@T%02d:%02d:00Z", key(day), hour, minute)
                let number = all.count
                all.append(Workout(
                    id: "scale-\(number)", date: key(day), start: stamp, sport: sport,
                    durationSec: duration.rounded(), distanceM: distance.map { $0.rounded() },
                    strain: (rng.range(3, 17) * 10).rounded() / 10,
                    avgHr: rng.range(98, 158).rounded(),
                    hasRoute: sport == "running" && rng.unit() < 0.55))
            }
            if all.count >= workoutCount { break }
        }
        // The newest run always has a route, so the route plate is one tap
        // from the top of the log instead of left to the seed.
        if let newest = all.firstIndex(where: { $0.sport == "running" }) { all[newest].hasRoute = true }
        return all
    }()

    private static func sessionJSON(_ w: Workout) -> [String: Any] {
        var json: [String: Any] = [
            "id": w.id, "date": w.date, "start": w.start, "sport": w.sport,
            "duration_sec": w.durationSec, "strain": w.strain, "avg_hr": w.avgHr,
            "sources": ["whoop"], "has_route": w.hasRoute,
        ]
        if let distance = w.distanceM { json["distance_m"] = distance }
        return json
    }

    // MARK: Activity

    /// `/api/ios/activity?weeks=N&before=YYYY-MM-DD`, as the server pages it:
    /// weeks start on Monday, newest first, `before` is exclusive.
    /// A made-up but steady day of walking: 3,500 to 15,500 steps, about 0.75 m a step.
    ///
    /// Today and yesterday are the counts Today's page shows (`Today`), so the
    /// Steps lens and Steps history agree with it.
    static func dailySteps(_ day: String) -> [String: Any] {
        let steps: Int
        switch day {
        case today: steps = Today.stepsSoFar
        case key(shift(date(today), days: -1)): steps = Today.stepsYesterday
        default: steps = 3500 + stable(day + "steps") % 12_000
        }
        return ["date": day, "steps": steps, "distance_m": Double(steps) * 0.75]
    }

    /// `GET /api/ios/steps?range=30d|90d`: the same made-up days as the Activity log's Steps lens.
    static func steps(range: String?) -> String {
        let days = range == "90d" ? 90 : 30
        let end = date(today)
        let trend: [[String: Any]] = (0..<days).reversed().map { back in
            let day = key(shift(end, days: -back))
            return ["date": day, "raw": dailySteps(day)["steps"] as Any, "ma7": NSNull(), "ma30": NSNull()]
        }
        let todaySteps = dailySteps(today)["steps"] as Any
        return json([
            "range_label": "\(days) days", "kpi": [] as [Any], "steps_trend": trend,
            "today": ["date": today, "steps": todaySteps, "vs_7d_avg": NSNull()],
        ])
    }

    static func activity(weeks pageSize: Int, before: String?) -> String {
        let todayDate = date(today)
        let newest = before.map { shift(date($0), days: -7) } ?? monday(of: todayDate)
        let oldestWithData = workouts.last.map { monday(of: date($0.date)) } ?? newest
        var byWeek: [String: [Workout]] = [:]
        for workout in workouts { byWeek[key(monday(of: date(workout.date))), default: []].append(workout) }

        var weeks: [[String: Any]] = []
        var cursor = newest
        while weeks.count < pageSize, cursor >= oldestWithData {
            let start = key(cursor)
            let sessions = byWeek[start] ?? []
            let runMeters = sessions.filter { $0.sport == "running" }.compactMap(\.distanceM).reduce(0, +)
            var week: [String: Any] = [
                "start": start, "end": key(shift(cursor, days: 6)), "is_current": start == key(monday(of: todayDate)),
                "sessions": sessions.map(sessionJSON),
                "totals": ["sessions": sessions.count, "duration_sec": sessions.map(\.durationSec).reduce(0, +),
                           "run_distance_m": runMeters],
            ]
            week["steps"] = (0..<7).compactMap { offset -> [String: Any]? in
                let day = shift(cursor, days: offset)
                guard day <= todayDate else { return nil }
                return dailySteps(key(day))
            }
            if !sessions.isEmpty {
                week["recovery_avg"] = 55 + Double(stable(start) % 20)
                week["sleep_avg_hours"] = 6.2 + Double(stable(start + "s") % 14) / 10
            }
            weeks.append(week)
            cursor = shift(cursor, days: -7)
        }
        let next: Any = cursor >= oldestWithData ? key(shift(cursor, days: 7)) : NSNull()

        // The 12 weeks ending with the newest week returned, oldest first.
        let lastWeek = newest
        let distances: [[String: Any]] = (0..<12).reversed().map { back in
            let start = shift(lastWeek, days: -7 * back)
            let meters = (byWeek[key(start)] ?? []).filter { $0.sport == "running" }.compactMap(\.distanceM).reduce(0, +)
            return ["start": key(start), "distance_m": meters]
        }

        let stepsByWeek: [[String: Any]] = (0..<12).reversed().map { back in
            let start = shift(lastWeek, days: -7 * back)
            let days = (0..<7).map { shift(start, days: $0) }.filter { $0 <= todayDate }
            let counts = days.compactMap { dailySteps(key($0))["steps"] as? Int }
            return ["start": key(start),
                    "avg_steps": counts.isEmpty ? NSNull() : Double(counts.reduce(0, +) / counts.count) as Any]
        }

        let runs = workouts.filter { $0.sport == "running" && $0.distanceM != nil }
        let longest = runs.max { ($0.distanceM ?? 0) < ($1.distanceM ?? 0) }
        let yearWorkouts = workouts.filter { $0.date.hasPrefix("2026") }
        var sportCounts: [String: Int] = [:]
        for workout in yearWorkouts { sportCounts[workout.sport, default: 0] += 1 }
        var records: [String: Any] = [:]
        if let longest, let distance = longest.distanceM {
            records["longest_run"] = ["workout_id": longest.id, "date": longest.date, "distance_m": distance,
                                      "previous_best_m": distance * 0.93]
        }
        // The biggest week of the window, as a real account has one: it puts
        // the "Best week" label over the ground, at the ridge's highest point.
        if let best = distances.max(by: { ($0["distance_m"] as? Double ?? 0) < ($1["distance_m"] as? Double ?? 0) }),
           let meters = best["distance_m"] as? Double, meters > 0 {
            records["biggest_run_week"] = ["start": best["start"] ?? "", "distance_m": meters]
        }
        let body: [String: Any] = [
            "today": today, "weeks": weeks, "run_distance_by_week": distances, "steps_by_week": stepsByWeek,
            "records": records,
            "year": [
                "year": 2026, "sessions": yearWorkouts.count,
                "duration_sec": yearWorkouts.map(\.durationSec).reduce(0, +),
                "run_distance_m": yearWorkouts.filter { $0.sport == "running" }.compactMap(\.distanceM).reduce(0, +),
                "sports": sportCounts.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map { ["sport": $0.key, "sessions": $0.value] },
                "previous_year_sessions": workouts.filter { $0.date.hasPrefix("2025") }.count,
            ] as [String: Any],
            "next_before": next,
        ]
        return json(body)
    }

    // MARK: Today

    /// The figures Today's page shows. The metric histories end on the same
    /// ones (`dailySeries(latest:mean:)`), so a figure read on Today is the
    /// figure its history opens on.
    enum Today {
        static let recovery = 71.0
        static let hrv = 64.2
        static let hrvAverage = 61.8
        static let restingHr = 52.0
        static let restingHrAverage = 53.0
        static let sleepHours = 6.9
        static let stepsSoFar = 4210
        static let stepsYesterday = 11_840
        static let strainYesterday = 14.2
    }

    /// The last 30 days of recovery, oldest first, ending on today's score:
    /// Today's ground and the first 30 days of Recovery history.
    static let recoveryMonth: [[String: Any]] = {
        var rng = Rng(seed: 0xDA5B_0001)
        let end = date(today)
        var level = 62.0
        return (0..<30).reversed().map { back in
            level = back == 0 ? Today.recovery : min(95, max(25, level + rng.range(-12, 12)))
            let day = key(shift(end, days: -back))
            return ["date": day, "raw": level.rounded(), "ma7": (level * 0.98).rounded(), "ma30": 62]
        }
    }()

    static var dashboard: String {
        let end = date(today)
        let trend = recoveryMonth
        let todays = workouts.filter { $0.date == today }.map { w -> [String: Any] in
            var json: [String: Any] = ["id": w.id, "sport": w.sport, "start_time_iso": w.start,
                                       "duration_sec": w.durationSec, "avg_hr": w.avgHr, "max_hr": w.avgHr + 24,
                                       "strain": w.strain]
            if let distance = w.distanceM { json["distance_m"] = distance }
            return json
        }
        let yesterday = key(shift(end, days: -1))
        let body: [String: Any] = [
            "data_date": today, "is_fallback": false,
            "recovery_hero": ["score": Today.recovery, "hrv_ms": Today.hrv, "rhr_bpm": Today.restingHr, "updated_at": "\(today)T07:30:00Z"] as [String: Any],
            "ai_insight": ["text": "A steady week. Keep the easy days easy.", "created_at": "\(today)T07:35:00Z",
                           "is_stale": false] as [String: Any],
            "insight_refreshing": false,
            // A scored night, so Today's sleep row carries a reading and opens its history.
            "kpi": [["key": "sleep", "label": "Sleep", "value": Today.sleepHours, "unit": "h", "precision": 1, "delta": NSNull(),
                     "href": "/sleep", "color_hex": "#000000"] as [String: Any]],
            "prs": [String: Any](),
            "recovery_trend": trend,
            "today": ["date": today, "workouts": todays] as [String: Any],
            "brief": [
                "sleep_need_hours": 7.8, "hrv_avg_30d": Today.hrvAverage, "rhr_avg_30d": Today.restingHrAverage,
                "steps_today": Today.stepsSoFar,
                "yesterday": ["date": yesterday, "strain": Today.strainYesterday, "hardest_on_record": false,
                              "steps": Today.stepsYesterday,
                              "workouts": [["sport": "running", "distance_m": 8200, "duration_sec": 2900]]] as [String: Any],
            ] as [String: Any],
        ]
        return json(body)
    }

    // MARK: Metric history

    /// One made-up daily series: a slow walk between `low` and `high`, the
    /// same every run. Every eleventh day has no reading, as a real account does.
    ///
    /// `pinned` fixes the readings of given days (0 is today, 1 yesterday) to
    /// the figures Today shows, and `mean` moves the other days of the newest
    /// 30 so that window averages what Today says it does.
    private static func dailySeries(_ name: String, days: Int, low: Double, high: Double, decimals: Double = 1,
                                    pinned: [Int: Double] = [:], mean: Double? = nil) -> [[String: Any]] {
        var rng = Rng(seed: UInt64(truncatingIfNeeded: stable(name)))
        let end = date(today)
        var level = (low + high) / 2
        let step = (high - low) / 5
        let scale = pow(10, decimals)
        // (days back, reading), oldest first.
        var readings: [(back: Int, value: Double?)] = (0..<days).reversed().map { back in
            level = min(high, max(low, level + rng.range(-step, step)))
            if let value = pinned[back] { return (back, value) }
            let day = key(shift(end, days: -back))
            return (back, back != 0 && stable(day + name) % 11 == 0 ? nil : level)
        }
        if let mean {
            let month = readings.filter { $0.back < 30 }.compactMap { r in r.value.map { (r.back, $0) } }
            let free = month.filter { pinned[$0.0] == nil }
            if !free.isEmpty {
                let nudge = (mean * Double(month.count) - month.map(\.1).reduce(0, +)) / Double(free.count)
                for i in readings.indices where readings[i].back < 30 && pinned[readings[i].back] == nil {
                    readings[i].value = readings[i].value.map { $0 + nudge }
                }
            }
        }
        return readings.map { back, value in
            ["date": key(shift(end, days: -back)),
             "raw": value.map { ($0 * scale).rounded() / scale as Any } ?? NSNull(),
             "ma7": NSNull(), "ma30": NSNull()]
        }
    }

    private static func days(_ range: String?) -> Int { range == "90d" ? 90 : 30 }

    /// `GET /api/ios/recovery?range=30d|90d`: score, HRV, resting heart rate and blood oxygen.
    static func recovery(range: String?) -> String {
        let count = days(range)
        let spo2 = dailySeries("spo2", days: count, low: 94.5, high: 98.5).map { ["date": $0["date"] as Any, "value": $0["raw"] as Any] }
        return json([
            "range_label": "\(count) days", "kpi": [] as [Any],
            // The newest 30 days are Today's own ground.
            "recovery_trend": Array(dailySeries("recovery", days: count, low: 28, high: 94, decimals: 0).dropLast(30))
                + recoveryMonth,
            "hrv_trend": ["points": dailySeries("hrv", days: count, low: 48, high: 78, pinned: [0: Today.hrv],
                                                mean: Today.hrvAverage),
                          "anomalies": [] as [Any]] as [String: Any],
            "rhr_trend": dailySeries("rhr", days: count, low: 49, high: 58, decimals: 0, pinned: [0: Today.restingHr],
                                     mean: Today.restingHrAverage),
            "spo2_trend": ["points": spo2, "avg": 96.4, "lowest": 94.6, "best": 98.4, "y_min": 92, "y_max": 100] as [String: Any],
        ])
    }

    /// `GET /api/ios/sleep?range=30d|90d`: hours a night and sleep performance.
    static func sleep(range: String?) -> String {
        let count = days(range)
        let hours = dailySeries("sleep", days: count, low: 5.4, high: 8.6, pinned: [0: Today.sleepHours]).map {
            ["date": $0["date"] as Any, "raw_hours": $0["raw"] as Any, "ma7": NSNull()]
        }
        return json([
            "range_label": "\(count) days", "kpi": [] as [Any], "latest_sleep": NSNull(),
            "duration_trend": hours,
            "performance_trend": dailySeries("sleep-performance", days: count, low: 62, high: 97, decimals: 0),
        ])
    }

    /// `GET /api/ios/strain?range=30d|90d`: day strain and average heart rate.
    static func strain(range: String?) -> String {
        let count = days(range)
        return json([
            "range_label": "\(count) days", "kpi": [] as [Any],
            "today": ["date": today, "total_kilojoule": NSNull(), "total_kcal": NSNull(), "avg_hr": NSNull(),
                      "max_hr": NSNull(), "workout_count": 0, "workouts": [] as [Any]] as [String: Any],
            "strain_trend": dailySeries("strain", days: count, low: 4, high: 18.5, pinned: [1: Today.strainYesterday]),
            "avg_hr_trend": dailySeries("avg-hr", days: count, low: 58, high: 74, decimals: 0),
        ])
    }

    // MARK: Coach

    private static let titleTopics = [
        "Easy week plan", "Sleep and recovery", "Long run build", "Strain balance", "Heart rate zones",
        "Race week taper", "Rest day or not", "HRV dip", "Walking volume", "Morning stiffness",
        "Cadence work", "Travel and sleep", "Soccer load", "Base building", "Resting heart rate",
    ]

    static var threads: String {
        var rng = Rng(seed: 0x7A3E_AD01)
        let end = date(today)
        let list: [[String: Any]] = (1...threadCount).map { id in
            let day = key(shift(end, days: -(id - 1) * 9 - rng.int(5)))
            return [
                "id": id, "title": "\(titleTopics[(id - 1) % titleTopics.count]) \(id > titleTopics.count ? "(\(id / titleTopics.count + 1))" : "")"
                    .trimmingCharacters(in: .whitespaces),
                "updated_at": "\(day)T08:00:00Z",
                "message_count": messageCount(for: id),
                "last_preview": "Keep the next few days easy and let the numbers settle.",
            ]
        }
        return json(list)
    }

    private static func messageCount(for id: Int) -> Int { id == 1 ? 60 : 6 + (id * 7) % 18 }

    /// Long Markdown the way the Coach writes it: headings, lists, a table, a
    /// quote, emphasis and a code span, a screenful or two per reply.
    private static func reply(thread: Int, turn: Int, rng: inout Rng) -> String {
        let focus = rng.pick(["aerobic base", "recovery", "sleep debt", "strain", "easy volume", "heart rate drift"])
        var parts: [String] = []
        parts.append("## What the last few weeks show\n\nYour **\(focus)** has moved in a steady direction. Here is how I read it, turn \(turn) of thread \(thread).")
        parts.append("""
        | Week | Sessions | Easy share | Recovery avg |
        |---|---|---|---|
        | This week | \(2 + rng.int(4)) | \(60 + rng.int(30))% | \(55 + rng.int(25)) |
        | Last week | \(2 + rng.int(4)) | \(60 + rng.int(30))% | \(55 + rng.int(25)) |
        | Two weeks ago | \(2 + rng.int(4)) | \(60 + rng.int(30))% | \(55 + rng.int(25)) |
        """)
        let bullets = (0..<(4 + rng.int(4))).map { i in
            "- **Point \(i + 1).** \(rng.pick(["Keep the long session easy enough to talk through.", "Put the hard day after a night of good sleep, not before.", "A lower resting heart rate for three days is the signal to add load.", "If HRV stays under your 30-day band, swap the hard session for a walk.", "Protect the first and last hour of the day: light and a steady bedtime.", "Add ten minutes to the easy run before adding any pace."])) \(rng.pick(["It compounds.", "This is the lever.", "Small, but it adds up.", "That is the whole trick."]))"
        }
        parts.append("### What I would do\n\n" + bullets.joined(separator: "\n"))
        parts.append("> The goal is not a perfect week. It is a week you can repeat for another ten.")
        parts.append("""
        ### A plan for the next seven days

        1. Monday: rest or a short walk, `~30 min`.
        2. Tuesday: easy run, `40 min`, conversational.
        3. Wednesday: strength, lower volume than usual.
        4. Thursday: easy run, `40 min`.
        5. Friday: rest.
        6. Saturday: the longer run, `60-75 min`, still easy.
        7. Sunday: walk, stretch, early night.
        """)
        parts.append("If your recovery falls under *50* on a day a session is planned, shorten it by a third and note how it felt. \(String(repeating: "More context, because a real reply keeps going. ", count: 2 + rng.int(3)))")
        return parts.joined(separator: "\n\n")
    }

    private static func workLog(turn: Int) -> [String: Any] {
        let reads: [(String, Int)] = [("query_recovery", 14), ("query_sleep", 14), ("query_workouts", 9), ("query_strain", 30)]
        let tools = reads.prefix(2 + turn % 3).enumerated().map { index, read -> [String: Any] in
            var tool: [String: Any] = ["id": "tool-\(turn)-\(index)", "name": read.0, "state": "complete", "status": "ok",
                                       "duration_ms": 180 + index * 40, "rows": read.1]
            // Every other call carries a digest, so a long thread has both kinds of line.
            if index % 2 == 0, let digest = FixtureChatReply.digests[read.0] {
                tool["digest"] = digest
                tool["rows"] = 7
            }
            return tool
        }
        return ["version": 1, "status": "complete", "duration_ms": 4_200, "notes": [String](), "tools": tools]
    }

    static func threadDetail(id: Int) -> String {
        var rng = Rng(seed: 0x51DE_0000 &+ UInt64(id))
        let count = messageCount(for: id)
        let end = date(today)
        let base = shift(end, days: -(id - 1) * 9)
        var messages: [[String: Any]] = []
        for index in 0..<count {
            let isUser = index % 2 == 0
            let stamp = "\(key(base))T\(String(format: "%02d", 7 + index / 12)):\(String(format: "%02d", (index * 5) % 60)):00Z"
            var message: [String: Any] = [
                "id": id * 1000 + index, "role": isUser ? "user" : "assistant", "created_at": stamp,
                "content": isUser
                    ? rng.pick(["Plan an easy week.", "How is my recovery trending?", "Should I run tomorrow?", "Why was my sleep short?",
                                "What should the long run feel like?", "Is my strain too high this month?"])
                    : reply(thread: id, turn: index / 2 + 1, rng: &rng),
            ]
            // A real answer says what Coach read before it wrote.
            if !isUser { message["work_log"] = workLog(turn: index / 2) }
            messages.append(message)
        }
        let title = titleTopics[(id - 1) % titleTopics.count]
        return json(["thread": ["id": id, "title": title] as [String: Any], "messages": messages])
    }

    // MARK: Run detail

    /// One run with a route, a heart-rate series and laps, for the pages a run opens.
    static func workoutDetail(id: String) -> String? {
        workouts.first { $0.id == id }.map(workoutDetail)
    }

    /// One session's detail, made from its row in the log.
    static func workoutDetail(_ w: Workout) -> String {
        let id = w.id
        var rng = Rng(seed: 0x80AD_0000 &+ UInt64(stable(id)))
        let duration = Int(w.durationSec)
        let samples = duration / 5
        let hr: [Int] = (0..<samples).map { i in
            Int(w.avgHr + sin(Double(i) / 40) * 9 + Double(i) / Double(samples) * 8 + rng.range(-2, 2))
        }
        var detail: [String: Any] = [
            "id": w.id, "date": w.date, "sport": w.sport, "source": "whoop",
            "start_local": w.start, "end_local": w.start,
            "duration_sec": w.durationSec, "strain": w.strain,
            "avg_hr": Int(w.avgHr), "max_hr": Int(w.avgHr) + 24, "kilojoule": w.durationSec * 0.6,
            "zones": ["z0_ms": 60_000, "z1_ms": 400_000, "z2_ms": 1_400_000, "z3_ms": 900_000, "z4_ms": 200_000, "z5_ms": 20_000],
            "hr_series": ["interval_sec": 5, "start_offset_sec": 0, "bpm": hr],
            "profile": ["max_hr": 190, "resting_hr": 52],
            "derived": ["cardiac_drift_pct": 3.1, "recovery_rate_bpm": 24, "time_above_90_sec": 1200, "trimp": 88],
            "sources": ["whoop"],
        ]
        if let distance = w.distanceM { detail["distance_m"] = distance }
        if w.hasRoute, let distance = w.distanceM {
            let points = 400
            let radius = 0.0009 + Double(stable(id) % 7) * 0.0002
            let route: [[Double]] = (0..<points).map { i in
                let angle = Double(i) / Double(points) * 2 * .pi
                return [sin(angle) * radius * 1.4, (cos(angle) - 1) * radius]
            }
            let lats = route.map { $0[0] }, lons = route.map { $0[1] }
            let step = 5.0
            let n = max(duration / 5, 2)
            let pace = distance / Double(duration)
            detail["garmin"] = [
                "activity_id": "scale-\(w.id)", "type_key": "running", "distance_m": distance, "avg_hr": w.avgHr,
                "max_hr": w.avgHr + 24, "avg_pace_sec_per_km": 1000 / pace, "avg_cadence_spm": 168,
                "elevation_gain_m": 42,
                "series": [
                    "step_sec": step,
                    "hr": (0..<n).map { Double(hr[min($0, hr.count - 1)]) },
                    "speed": (0..<n).map { _ in pace + rng.range(-0.3, 0.3) },
                    "alt": (0..<n).map { 12 + sin(Double($0) / 60) * 6 },
                    "cad": (0..<n).map { _ in 166 + rng.range(-4, 4) },
                    "dist": (0..<n).map { Double($0) * pace * step },
                ] as [String: Any],
                "route": ["points": route, "bbox": [lats.min()!, lons.min()!, lats.max()!, lons.max()!]] as [String: Any],
                "laps": (0..<max(1, Int(distance / 1000))).map { lap in
                    ["index": lap + 1, "start_sec": Double(lap) * 1000 / pace, "duration_sec": 1000 / pace,
                     "distance_m": 1000, "avg_hr": w.avgHr + rng.range(-4, 6)] as [String: Any]
                },
            ] as [String: Any]
            detail["sources"] = ["whoop", "garmin"]
        }
        return json(detail)
    }

    // MARK: Plans

    /// `GET /api/plans`: the week of recovery the page stands on and a long
    /// account's saved plans, one Coach made and one the user wrote, with
    /// the long names, long notes and rest days that stretch a plan's page.
    /// `-COACH_UI_PLANS empty` keeps the recovery and leaves the list empty.
    static var plans: String {
        // The last seven days with a reading, from the series the recovery history draws.
        let week = dailySeries("recovery", days: 30, low: 28, high: 94, decimals: 0)
            .filter { !($0["raw"] is NSNull) }.suffix(7)
            .map { ["date": $0["date"] as Any, "recovery_score": $0["raw"] as Any] }
        let latest = week.last
        let score = (latest?["recovery_score"] as? Double) ?? 60
        let recovery: [String: Any] = [
            "today": ["date": latest?["date"] ?? NSNull(), "recovery_score": score,
                      "band": score >= 67 ? "high" : (score >= 34 ? "mid" : "low")] as [String: Any],
            "week": Array(week),
        ]
        let empty = UserDefaults.standard.string(forKey: "COACH_UI_PLANS") == "empty"
        return json(["plans": empty ? [] : savedPlans, "recovery": recovery])
    }

    private static func exercise(_ name: String, _ scheme: String, _ note: String? = nil) -> [String: Any] {
        ["name": name, "scheme": scheme, "note": note.map { $0 as Any } ?? NSNull()]
    }

    private static func planDay(_ name: String, focus: String?, intensity: String,
                                _ exercises: [[String: Any]]) -> [String: Any] {
        ["name": name, "focus": focus.map { $0 as Any } ?? NSNull(), "intensity": intensity, "exercises": exercises]
    }

    private static var savedPlans: [[String: Any]] {
        func stamp(_ back: Int) -> String { "\(key(shift(date(today), days: -back)))T08:00:00.000Z" }
        let coach: [String: Any] = [
            "id": 21, "title": "Half marathon build", "tag": "running",
            "description": "Six days a week toward a first half marathon.",
            "created_by": "coach", "is_active": true,
            "plan": [
                "days": [
                    planDay("Monday – Easy run", focus: "aerobic base", intensity: "moderate", [
                        exercise("Run", "45 min easy", "Talking pace, heart rate under 145"),
                        exercise("Strides", "6 x 20 s", "Walk back between each"),
                    ]),
                    planDay("Tuesday – Intervals on the track", focus: "speed", intensity: "hard", [
                        exercise("Warm up", "15 min", "Easy, then four strides"),
                        exercise("800 m repeats", "6 x 800 m", "At 5K pace, 90 seconds easy between"),
                        exercise("Cool down", "10 min"),
                    ]),
                    planDay("Wednesday – Strength for runners", focus: "legs, core", intensity: "moderate", [
                        exercise("Split squat", "3x10/leg", "Slow on the way down"),
                        exercise("Single-leg Romanian deadlift", "3x8/leg"),
                        exercise("Calf raise", "4x15", "Full range, pause at the top"),
                        exercise("Side plank", "3 x 40 s"),
                        exercise("Dead bug", "3x12"),
                    ]),
                    planDay("Thursday – Rest", focus: nil, intensity: "rest", []),
                    planDay("Friday – Tempo run", focus: "threshold", intensity: "hard", [
                        exercise("Warm up", "10 min"),
                        exercise("Tempo", "3 x 10 min", "Comfortably hard, 2 minutes easy between"),
                        exercise("Cool down", "10 min"),
                    ]),
                    planDay("Saturday – Long run", focus: "endurance", intensity: "moderate", [
                        exercise("Run", "11 mi", "Start slower than feels right and finish the last two at goal pace"),
                    ]),
                    planDay("Sunday – Active recovery", focus: "mobility", intensity: "reduced", [
                        exercise("Walk", "30 min"),
                        exercise("Hip and ankle mobility", "Until the hips feel loose"),
                    ]),
                ],
                "why": "Your weekly running has held for a month and the longest run is past ten miles, so the long run grows by a mile a week while the two hard days stay apart.",
            ] as [String: Any],
            "recovery_context": ["recovery_score": score(for: 21), "hrv_trend_pct": 9.0,
                                 "note": "Recovery has held in the green most of this week."] as [String: Any],
            "created_at": stamp(34), "updated_at": stamp(3),
        ]
        let user: [String: Any] = [
            "id": 22, "title": "Garage strength", "tag": "strength",
            "description": "Three lifting days I can do at home.",
            "created_by": "user", "is_active": false,
            "plan": [
                "days": [
                    planDay("Squat day", focus: "legs", intensity: "hard", [
                        exercise("Back squat", "5x5 @ 80%", "Reset between reps"),
                        exercise("Walking lunge", "3x12/leg"),
                        exercise("Hanging knee raise", "3x15"),
                    ]),
                    planDay("Press day", focus: "chest, shoulders", intensity: "moderate", [
                        exercise("Bench press", "4x6"),
                        exercise("Overhead press", "4x8"),
                        exercise("Push-up", "3 x 20"),
                    ]),
                    planDay("Pull day", focus: "back", intensity: "moderate", [
                        exercise("Deadlift", "3x5 @ 85%"),
                        exercise("Pull-up", "4x8"),
                        exercise("Barbell row", "4x10"),
                    ]),
                ],
            ] as [String: Any],
            "recovery_context": NSNull(),
            "created_at": stamp(120), "updated_at": stamp(120),
        ]
        return [coach, user]
    }

    private static func score(for id: Int) -> Double { Double(60 + stable("plan-\(id)") % 30) }

    // MARK: Encoding

    private static func json(_ object: Any) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }
}
#endif
