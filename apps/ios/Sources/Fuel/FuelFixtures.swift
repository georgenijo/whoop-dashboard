#if DEBUG || COACH_LAB
import Foundation

/// Fuel's routes for a fixture run (`-COACH_UI_FIXTURES 1`): a training day
/// with breakfast and a Dave's Hot Chicken lunch logged against a 6 mi run.
/// `-COACH_UI_FUEL new` answers as an account that has never opened Fuel, so
/// the first-run questions show. Made-up numbers; nobody's data.
enum FuelFixtures {
    static var isNew: Bool {
        (ProcessInfo.processInfo.environment["COACH_UI_FUEL"] ?? UserDefaults.standard.string(forKey: "COACH_UI_FUEL")) == "new"
    }

    static func body(for path: String, query: [String: String]) -> String? {
        switch path {
        case "/api/fuel":
            // Another day than today: that day's own entries (some days nothing was logged).
            if !isNew, let date = query["date"], date != today, let past = CalendarDay(key: date) { return pastDay(past) }
            return isNew ? (saved.day ?? newDay) : day(withDinner: false, summary: query["summary"] == "1")
        case "/api/fuel/profile": return profile(goal: query["goal"] ?? "train")
        case "/api/fuel/estimate": return estimateStream
        case "/api/fuel/entries":
            if query["estimate_id"] != nil { return #"{"removed":2,"day":\#(day(withDinner: false, summary: false))}"# }
            return #"{"ids":[901,902,903,904],"deduped":false,"day":\#(day(withDinner: true, summary: false))}"#
        default:
            return path.hasPrefix("/api/fuel/entries/") ? "{}" : nil
        }
    }

    /// `PUT /api/fuel/profile`: keeps what was sent for the rest of the run, so
    /// a new account that answers the first-run questions then sees its own
    /// targets. Nil (a 400) when the body isn't a profile.
    static func saveProfile(_ body: Data?) -> String? {
        guard let body, var sent = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let base = sent["base_kcal"] as? Int, let protein = sent["protein_g"] as? Int, let fat = sent["fat_g"] as? Int
        else { return nil }
        sent["base_source"] = sent["base_source"] ?? "Your own number"
        sent["created_at"] = "2026-12-10T12:00:00Z"
        sent["updated_at"] = "2026-12-10T12:00:00Z"
        guard let data = try? JSONSerialization.data(withJSONObject: sent) else { return nil }
        let profile = String(decoding: data, as: UTF8.self)
        let kcal = base + 650
        let carbs = max(0, (kcal - 4 * protein - 9 * fat) / 4)
        let target = #"{"kcal":\#(kcal),"base_kcal":\#(base),"workout_kcal":650,"workouts":[{"id":"run-1","sport":"running","kcal":650,"distance_m":9656,"start":null}],"protein_g":\#(protein),"carbs_g":\#(carbs),"fat_g":\#(fat)}"#
        saved.set(profile: profile, day: #"{"date":"\#(today)","profile":\#(profile),"target":\#(target),"totals":{"kcal":0,"protein_g":0,"carbs_g":0,"fat_g":0},"meals":[],"history":[]}"#)
        return #"{"profile":\#(profile),"target":\#(target)}"#
    }

    /// What this run saved, read from the URL loading threads.
    private final class Saved: @unchecked Sendable {
        private let lock = NSLock()
        private var profileJSON: String?
        private var dayJSON: String?

        var profile: String? { lock.lock(); defer { lock.unlock() }; return profileJSON }
        var day: String? { lock.lock(); defer { lock.unlock() }; return dayJSON }

        func set(profile: String, day: String) {
            lock.lock(); defer { lock.unlock() }
            profileJSON = profile
            dayJSON = day
        }
    }

    private static let saved = Saved()

    /// The estimate's events, one at a time, as the server streams them.
    static var estimateEvents: [String] {
        estimateStream.components(separatedBy: "\n\n").filter { !$0.isEmpty }.map { $0 + "\n\n" }
    }

    // MARK: Payloads

    private static var today: String { ChartDate.key(Date()) }

    private static func at(_ hour: Int, _ minute: Int) -> String {
        var calendar = Calendar.current
        calendar.timeZone = .current
        let date = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: Date()) ?? Date()
        let f = ISO8601DateFormatter()
        return f.string(from: date)
    }

    private static let profileJSON = #"{"goal":"train","weight_kg":72,"training_for":"A half marathon in March","base_kcal":2150,"base_source":"Whoop measured","protein_g":130,"fat_g":65,"created_at":"2026-12-01T12:00:00Z","updated_at":"2026-12-01T12:00:00Z"}"#

    private static let targetJSON = #"{"kcal":2800,"base_kcal":2150,"workout_kcal":650,"workouts":[{"id":"run-1","sport":"running","kcal":650,"distance_m":9656,"start":null}],"protein_g":130,"carbs_g":424,"fat_g":65}"#

    /// A day before today: breakfast and dinner on most days, nothing on every
    /// fourth. Totals and meals agree, so the page reads as a real day.
    private static func pastDay(_ day: CalendarDay) -> String {
        let n = CalendarDay(year: 2026, month: 1, day: 1).days(until: day)
        var meals: [String] = []
        var totals = (kcal: 0.0, p: 0.0, c: 0.0, f: 0.0)
        if n % 4 != 0 {
            let breakfast = entry(3000 + n, meal: "breakfast", name: "Oatmeal with banana", quantity: 1, unit: "bowl", kcal: 410,
                                  p: 14, c: 78, f: 7, source: "photo_estimate", place: nil, at: "\(day.key)T07:30:00Z", estimate: nil, date: day.key)
            let dinner = entry(4000 + n, meal: "dinner", name: "Chicken burrito bowl", quantity: 1, unit: "bowl", kcal: 780,
                               p: 46, c: 84, f: 26, source: "published", place: "Chipotle", at: "\(day.key)T19:10:00Z", estimate: nil, date: day.key)
            func meal(_ name: String, _ row: String, _ k: Double, _ p: Double, _ c: Double, _ f: Double, _ at: String, _ place: String?) -> String {
                let placeJSON = place.map { "\"\($0)\"" } ?? "null"
                return #"{"meal":"\#(name)","kcal":\#(k),"protein_g":\#(p),"carbs_g":\#(c),"fat_g":\#(f),"first_eaten_at":"\#(at)","place":\#(placeJSON),"entries":[\#(row)]}"#
            }
            meals = [meal("dinner", dinner, 780, 46, 84, 26, "\(day.key)T19:10:00Z", "Chipotle"),
                     meal("breakfast", breakfast, 410, 14, 78, 7, "\(day.key)T07:30:00Z", nil)]
            totals = (1190, 60, 162, 33)
        }
        return #"{"date":"\#(day.key)","profile":\#(profileJSON),"target":\#(targetJSON),"totals":{"kcal":\#(totals.kcal),"protein_g":\#(totals.p),"carbs_g":\#(totals.c),"fat_g":\#(totals.f)},"meals":[\#(meals.joined(separator: ","))],"history":[]}"#
    }

    private static func entry(_ id: Int, meal: String, name: String, quantity: Double, unit: String?, kcal: Double,
                              p: Double, c: Double, f: Double, source: String, place: String?, at time: String,
                              estimate: String?, date: String? = nil) -> String {
        let unitJSON = unit.map { "\"\($0)\"" } ?? "null"
        let placeJSON = place.map { "\"\($0)\"" } ?? "null"
        let estimateJSON = estimate.map { "\"\($0)\"" } ?? "null"
        return #"{"id":\#(id),"date":"\#(date ?? today)","eaten_at":"\#(time)","meal":"\#(meal)","name":"\#(name)","quantity":\#(quantity),"unit":\#(unitJSON),"kcal":\#(kcal),"protein_g":\#(p),"carbs_g":\#(c),"fat_g":\#(f),"source":"\#(source)","source_title":null,"source_url":null,"confidence":"high","place":\#(placeJSON),"estimate_id":\#(estimateJSON),"origin":"sheet","created_at":"\#(time)"}"#
    }

    private static func day(withDinner: Bool, summary: Bool) -> String {
        let breakfast = [
            entry(101, meal: "breakfast", name: "Greek yogurt, granola and berries", quantity: 1, unit: "bowl",
                  kcal: 420, p: 24, c: 58, f: 11, source: "photo_estimate", place: nil, at: at(7, 40), estimate: nil),
            entry(102, meal: "breakfast", name: "Latte, whole milk", quantity: 1, unit: "16 oz", kcal: 180, p: 9, c: 14, f: 9,
                  source: "published", place: nil, at: at(7, 42), estimate: nil),
        ]
        let lunch = [
            entry(201, meal: "lunch", name: "Hot slider", quantity: 2, unit: "slider", kcal: 1360, p: 62, c: 84, f: 86,
                  source: "published", place: "Dave’s Hot Chicken", at: at(13, 5), estimate: "f-lunch"),
            entry(202, meal: "lunch", name: "Fries", quantity: 0.5, unit: "regular", kcal: 220, p: 3, c: 29, f: 10,
                  source: "published", place: "Dave’s Hot Chicken", at: at(13, 6), estimate: "f-lunch"),
        ]
        // The estimate below, logged as it came.
        let dinner = [
            entry(901, meal: "dinner", name: "Salmon fillet", quantity: 1, unit: "6 oz fillet", kcal: 350, p: 34, c: 0, f: 22,
                  source: "photo_estimate", place: nil, at: at(19, 30), estimate: "f-dinner"),
            entry(902, meal: "dinner", name: "White rice", quantity: 1, unit: "cup", kcal: 205, p: 4, c: 45, f: 0.4,
                  source: "photo_estimate", place: nil, at: at(19, 30), estimate: "f-dinner"),
            entry(903, meal: "dinner", name: "Broccoli", quantity: 1, unit: "cup", kcal: 55, p: 4, c: 11, f: 0.6,
                  source: "photo_estimate", place: nil, at: at(19, 30), estimate: "f-dinner"),
            entry(904, meal: "dinner", name: "Teriyaki sauce", quantity: 1, unit: "tbsp", kcal: 30, p: 0, c: 6, f: 0,
                  source: "photo_estimate", place: nil, at: at(19, 30), estimate: "f-dinner"),
        ]
        func meal(_ name: String, _ rows: [String], kcal: Double, p: Double, c: Double, f: Double, first: String, place: String?) -> String {
            let placeJSON = place.map { "\"\($0)\"" } ?? "null"
            return #"{"meal":"\#(name)","kcal":\#(kcal),"protein_g":\#(p),"carbs_g":\#(c),"fat_g":\#(f),"first_eaten_at":"\#(first)","place":\#(placeJSON),"entries":[\#(rows.joined(separator: ","))]}"#
        }
        var meals = [
            meal("lunch", lunch, kcal: 1580, p: 65, c: 113, f: 96, first: at(13, 5), place: "Dave’s Hot Chicken"),
            meal("breakfast", breakfast, kcal: 600, p: 33, c: 72, f: 20, first: at(7, 40), place: nil),
        ]
        var totals = (kcal: 2180.0, p: 98.0, c: 185.0, f: 116.0)
        if withDinner {
            meals.insert(meal("dinner", dinner, kcal: 640, p: 42, c: 62, f: 23, first: at(19, 30), place: nil), at: 0)
            totals = (totals.kcal + 640, totals.p + 42, totals.c + 62, totals.f + 23)
        }
        let history: String
        if summary {
            history = "[]"
        } else {
            let values = [2410, 2650, 2380, 2900, 2210, 2550, 2780, 2320, 2600, 2470, 3010, 2390, 2680, 2540]
            let start = CalendarDay(key: today) ?? CalendarDay(year: 2026, month: 12, day: 10)
            history = "[" + values.enumerated().map { offset, kcal in
                #"{"date":"\#(start.adding(days: offset - values.count).key)","kcal":\#(kcal)}"#
            }.joined(separator: ",") + "]"
        }
        return #"{"date":"\#(today)","profile":\#(profileJSON),"target":\#(targetJSON),"totals":{"kcal":\#(totals.kcal),"protein_g":\#(totals.p),"carbs_g":\#(totals.c),"fat_g":\#(totals.f)},"meals":[\#(meals.joined(separator: ","))],"history":\#(history)}"#
    }

    private static var newDay: String {
        #"{"date":"\#(today)","profile":null,"suggestion":\#(suggestion(goal: "train")),"target":null,"totals":{"kcal":0,"protein_g":0,"carbs_g":0,"fat_g":0},"meals":[],"history":[]}"#
    }

    private static func suggestion(goal: String) -> String {
        let base = goal == "lose" ? 1750 : goal == "gain" ? 2450 : 2150
        let protein = goal == "lose" ? 145 : goal == "track" ? 115 : 130
        let fat = Int((Double(base) * 0.27 / 9 / 5).rounded()) * 5
        return #"{"goal":"\#(goal)","rest_day_kcal":2150,"base_kcal":\#(base),"base_source":"Whoop measured","weight_kg":72,"protein_g":\#(protein),"fat_g":\#(fat)}"#
    }

    private static func profile(goal: String) -> String {
        #"{"profile":\#(saved.profile ?? (isNew ? "null" : profileJSON)),"suggestion":\#(suggestion(goal: goal))}"#
    }

    private static var estimateStream: String {
        let items = [
            #"{"name":"Salmon fillet","quantity":1,"unit":"6 oz fillet","step":0.5,"per_unit":{"kcal":350,"protein_g":34,"carbs_g":0,"fat_g":22},"source":"photo_estimate","source_title":null,"source_url":null,"confidence":"medium","note":null}"#,
            #"{"name":"White rice","quantity":1,"unit":"cup","step":0.5,"per_unit":{"kcal":205,"protein_g":4,"carbs_g":45,"fat_g":0.4},"source":"photo_estimate","source_title":null,"source_url":null,"confidence":"medium","note":null}"#,
            #"{"name":"Broccoli","quantity":1,"unit":"cup","step":0.5,"per_unit":{"kcal":55,"protein_g":4,"carbs_g":11,"fat_g":0.6},"source":"photo_estimate","source_title":null,"source_url":null,"confidence":"high","note":null}"#,
            #"{"name":"Teriyaki sauce","quantity":1,"unit":"tbsp","step":1,"per_unit":{"kcal":30,"protein_g":0,"carbs_g":6,"fat_g":0},"source":"photo_estimate","source_title":null,"source_url":null,"confidence":"low","note":"Seen in the photo; not mentioned in your note"}"#,
        ]
        let estimate = #"{"estimate_id":"00000000-0000-4000-8000-000000000901","place":null,"meal":"dinner","date":"\#(today)","eaten_at":"\#(at(19, 30))","items":[\#(items.joined(separator: ","))]}"#
        return [
            "event: reading\ndata: {\"line\":\"Looking at the photo.\"}\n\n",
            "event: reading\ndata: {\"line\":\"Salmon, rice and broccoli, about one plate.\"}\n\n",
            "event: estimate\ndata: \(estimate)\n\n",
        ].joined()
    }
}
#endif
