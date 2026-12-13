#if DEBUG || COACH_LAB
import Foundation

/// The past-day routes for a fixture run (`-COACH_UI_FIXTURES 1`) and the
/// demo: `GET /api/ios/day?date=` and `GET /api/ios/calendar`. Every day is
/// made up from its own date, so the same day always reads the same, any day
/// can be asked for, and the calendar runs for 60 days back from the device's
/// today. A few days have no score (a night Whoop did not score), and two
/// workouts stand on 2026-12-06 (the Activity fixtures' run and soccer game).
/// Made-up numbers; nobody's data.
enum DayFixtures {
    /// Days the calendar reaches back from today.
    static let reach = 60

    static func body(for path: String, query: [String: String], now: Date = Date()) -> String? {
        switch path {
        case "/api/ios/day":
            guard let key = query["date"], let day = CalendarDay(key: key) else { return nil }
            // The server refuses a day that has not come yet.
            guard day <= CalendarDay.today(now) else { return nil }
            return dayJSON(day, now: now)
        case "/api/ios/calendar":
            return calendarJSON(now: now)
        default:
            return nil
        }
    }

    /// Match the selected day's detail, including gaps, across both range sizes.
    static func history(path: String, end: String, count: Int, now: Date = Date()) -> String? {
        let today = CalendarDay.today(now)
        guard let last = end == "today" ? today : CalendarDay(key: end), last <= today else { return nil }
        let dates = (0..<count).reversed().map { last.adding(days: -$0) }
        func points(_ field: String = "raw", _ reading: (CalendarDay) -> Double?) -> [[String: Any]] {
            dates.map { day in ["date": day.key, field: reading(day) as Any? ?? NSNull(), "ma7": NSNull()] }
        }
        var body: [String: Any] = ["account_today": today.key, "range_label": "\(count) days", "kpi": []]
        switch path {
        case "/api/ios/recovery":
            body["recovery_trend"] = points("raw", score)
            body["hrv_trend"] = ["points": points { score($0) == nil ? nil : hrv($0) }, "anomalies": []]
            body["rhr_trend"] = points { score($0) == nil ? nil : rhr($0) }
            body["spo2_trend"] = ["points": points("value") { _ in 97 }, "y_min": 92, "y_max": 100] as [String: Any]
        case "/api/ios/sleep":
            body["duration_trend"] = points("raw_hours", sleep)
            body["performance_trend"] = points { min(100, (sleep($0) * 11).rounded()) }
        case "/api/ios/strain":
            body["strain_trend"] = points("raw", strain)
            body["avg_hr_trend"] = points { rhr($0) + 12 }
            body["today"] = ["date": last.key, "workout_count": 0, "workouts": []] as [String: Any]
        case "/api/ios/steps":
            body["steps_trend"] = points("raw", steps)
            body["today"] = ["date": last.key, "steps": steps(last)] as [String: Any]
        default: return nil
        }
        return (try? JSONSerialization.data(withJSONObject: body)).flatMap { String(data: $0, encoding: .utf8) }
    }

    // MARK: Numbers

    /// A day counted from a fixed origin, so each date has one set of numbers.
    private static func ordinal(_ day: CalendarDay) -> Int {
        CalendarDay(year: 2026, month: 1, day: 1).days(until: day)
    }

    /// The recovery score of a day, or nil on a night with none scored.
    static func score(_ day: CalendarDay) -> Double? {
        let n = ordinal(day)
        if n % 13 == 5 { return nil }
        let wave = 58 + 22 * sin(Double(n) / 3.1) + 12 * sin(Double(n) * 1.7)
        return min(97, max(11, wave.rounded()))
    }

    private static func hrv(_ day: CalendarDay) -> Double {
        let n = ordinal(day)
        return (34 + 10 * sin(Double(n) / 3.1) + 3 * sin(Double(n) * 1.3)).rounded()
    }

    private static func rhr(_ day: CalendarDay) -> Double {
        let n = ordinal(day)
        return (60 - 3 * sin(Double(n) / 3.1) + sin(Double(n) * 2.1)).rounded()
    }

    private static func sleep(_ day: CalendarDay) -> Double {
        let n = ordinal(day)
        return (7 + 1.1 * sin(Double(n) * 0.9) + 0.4 * sin(Double(n) * 2.3)).rounded(toPlaces: 2)
    }

    private static func steps(_ day: CalendarDay) -> Double {
        let n = ordinal(day)
        return (7400 + 3600 * sin(Double(n) * 1.1) + 800 * sin(Double(n) * 2.7)).rounded()
    }

    private struct Workout {
        var id: String
        var sport: String
        var start: String
        var seconds: Double
        var meters: Double?
        var avgHr: Double
        var strain: Double
    }

    private static func workouts(_ day: CalendarDay) -> [Workout] {
        if day.key == "2026-12-06" {
            return [Workout(id: "run-a", sport: "running", start: "2026-12-06T07:10:00", seconds: 4260, meters: 8369, avgHr: 152, strain: 16.4),
                    Workout(id: "soc-a", sport: "soccer", start: "2026-12-06T17:30:00", seconds: 3780, meters: nil, avgHr: 141, strain: 12.1)]
        }
        let n = ordinal(day)
        switch n % 4 {
        case 0:
            return [Workout(id: "fx-\(day.key)-run", sport: "running", start: "\(day.key)T07:00:00", seconds: 2700 + Double(n % 5) * 300,
                            meters: 5200 + Double(n % 7) * 600, avgHr: 150, strain: 11.4)]
        case 2:
            return [Workout(id: "fx-\(day.key)-walk", sport: "walking", start: "\(day.key)T12:30:00", seconds: 1800, meters: nil, avgHr: 99, strain: 4.2)]
        default:
            return []
        }
    }

    private static func strain(_ day: CalendarDay) -> Double {
        let base = 4 + 1.5 * sin(Double(ordinal(day)) * 1.9)
        let work = workouts(day).map(\.strain).reduce(0, +)
        return (min(21, base + work * 0.9) * 10).rounded() / 10
    }

    // MARK: JSON

    private static func average(_ day: CalendarDay, _ value: (CalendarDay) -> Double?) -> Double {
        let values = (0 ..< 30).compactMap { value(day.adding(days: -$0)) }
        return values.isEmpty ? 0 : values.reduce(0, +) / Double(values.count)
    }

    private static func dayJSON(_ day: CalendarDay, now: Date) -> String {
        let before = day.adding(days: -1)
        let hasRecovery = score(day) != nil
        let recovery = hasRecovery
            ? #"{"score":\#(Int(score(day) ?? 0)),"hrv_ms":\#(hrv(day)),"rhr_bpm":\#(rhr(day)),"score_note":null}"#
            : "null"
        let trend = (0 ..< 30).map { offset -> String in
            let d = day.adding(days: offset - 29)
            let raw = score(d).map { String(Int($0)) } ?? "null"
            return #"{"date":"\#(d.key)","raw":\#(raw),"ma7":null}"#
        }.joined(separator: ",")
        let work = workouts(day).map { w -> String in
            let distance = w.meters.map { String($0) } ?? "null"
            return #"{"id":"\#(w.id)","sport":"\#(w.sport)","start_time_iso":"\#(w.start)","duration_sec":\#(w.seconds),"distance_m":\#(distance),"avg_hr":\#(w.avgHr),"max_hr":\#(w.avgHr + 24),"strain":\#(w.strain)}"#
        }.joined(separator: ",")
        let recoveryAverage = average(day, score).rounded(toPlaces: 1)
        let hrvAverage = average(day, hrv).rounded(toPlaces: 1)
        let rhrAverage = average(day, rhr).rounded(toPlaces: 1)
        let averages = #"{"recovery_30d":\#(recoveryAverage),"hrv_30d":\#(hrvAverage),"rhr_30d":\#(rhrAverage)}"#
        return #"""
        {"date":"\#(day.key)","recovery":\#(recovery),
         "previous":{"date":"\#(before.key)","hrv_ms":\#(hrv(before)),"rhr_bpm":\#(rhr(before)),"steps":\#(Int(steps(before)))},
         "averages":\#(averages),
         "sleep":{"hours":\#(sleep(day)),"need_hours":8.6},
         "strain":{"value":\#(strain(day)),"hardest_since":null,"hardest_on_record":false},
         "steps":\#(Int(steps(day))),"workouts":[\#(work)],"recovery_trend":[\#(trend)]}
        """#
    }

    private static func calendarJSON(now: Date) -> String {
        let today = CalendarDay.today(now)
        let days = (0 ... reach).compactMap { back -> String? in
            let day = today.adding(days: back - reach)
            // Today reads as the Today fixture does (71), so the two agree.
            guard let value = day == today ? 71 : score(day) else { return nil }
            return #"{"date":"\#(day.key)","recovery":\#(Int(value))}"#
        }.joined(separator: ",")
        return #"{"today":"\#(today.key)","days":[\#(days)]}"#
    }
}

private extension Double {
    func rounded(toPlaces places: Int) -> Double {
        let scale = pow(10, Double(places))
        return (self * scale).rounded() / scale
    }
}
#endif
