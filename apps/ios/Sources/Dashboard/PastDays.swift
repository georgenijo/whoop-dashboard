import CoreGraphics
import Foundation

/// Past days on Today and Fuel: which day is on screen, what it is called, how
/// the controls step through days, and what the server says about a day. All of
/// it pure, so every rule is testable without a view.

extension CalendarDay {
    /// Whole calendar days from this day to `other` (positive when `other` is later).
    func days(until other: CalendarDay) -> Int {
        Int((other.date.timeIntervalSince(date) / 86_400).rounded())
    }

    /// The device's current day as a calendar day.
    static func today(_ now: Date, timeZone: TimeZone = .current) -> CalendarDay {
        CalendarDay(key: TodayWorkoutsLogic.dateKey(now, timeZone: timeZone)) ?? CalendarDay(year: 1970, month: 1, day: 1)
    }
}

/// What a day is called at the top of the page, and the line under it.
enum DayTitle {
    struct Lines: Equatable {
        /// "Today", "Yesterday", "Sunday", "November 24", "December 28, 2025".
        var title: String
        /// The same date title with an abbreviated month, for a title row too
        /// tight for the long one ("Nov 24"). Equal to `title` for a word.
        var short: String
        /// The line under the title: the full date for Today and Yesterday, the
        /// date under a weekday, the weekday under a date.
        var dateLine: String
    }

    /// The most days back a weekday names; further back the date is the title.
    static let weekdayReach = 6

    static func lines(for day: CalendarDay, today: CalendarDay, locale: Locale = .current) -> Lines {
        let ago = day.days(until: today)
        let sameYear = day.year == today.year
        switch ago {
        case 0:
            return Lines(title: "Today", short: "Today", dateLine: day.weekdayMonthDay(locale))
        case 1:
            return Lines(title: "Yesterday", short: "Yesterday", dateLine: day.weekdayMonthDay(locale))
        case 2 ... weekdayReach:
            let weekday = day.weekdayLong(locale)
            return Lines(title: weekday, short: weekday, dateLine: day.monthDayLong(locale))
        default:
            let title = sameYear ? day.monthDayLong(locale) : day.format("MMMMdy", locale: locale)
            let short = sameYear ? day.monthDay(locale) : day.format("MMMdy", locale: locale)
            return Lines(title: title, short: short, dateLine: day.weekdayLong(locale))
        }
    }

    /// "Thursday, December 10", with the year when it is not this one: the
    /// line Fuel sets under its title on every day.
    static func fullDate(_ day: CalendarDay, today: CalendarDay, locale: Locale = .current) -> String {
        day.year == today.year ? day.weekdayMonthDay(locale) : day.format("EEEEMMMMdy", locale: locale)
    }
}

/// Which day the previous and next buttons go to, and when they are off.
enum DayStepping {
    /// The day before `day`; nil at the first day with any data.
    static func previous(of day: CalendarDay, first: CalendarDay?) -> CalendarDay? {
        let before = day.adding(days: -1)
        if let first, before < first { return nil }
        return before
    }

    /// The day after `day`; nil on today, which has no day after it.
    static func next(of day: CalendarDay, today: CalendarDay) -> CalendarDay? {
        day < today ? day.adding(days: 1) : nil
    }

    /// The selection a day is kept as: nil for today (or a day that has not
    /// come yet), so Today stays Today when midnight passes.
    static func selection(_ day: CalendarDay, today: CalendarDay) -> CalendarDay? {
        day < today ? day : nil
    }

    static func canGoBack(from day: CalendarDay, first: CalendarDay?) -> Bool {
        previous(of: day, first: first) != nil
    }
}

/// A sideways drag on the page that steps a day.
enum DaySwipe {
    /// How far a drag must travel across the page.
    static let minimumTravel: CGFloat = 40
    /// How much more across than up or down: a mostly vertical drag is the
    /// page scrolling.
    static let dominance: CGFloat = 2

    /// -1 to go back a day (dragged right), +1 to go forward (dragged left);
    /// nil when the drag is not a clear sideways one.
    static func step(translation: CGSize) -> Int? {
        let across = abs(translation.width), along = abs(translation.height)
        guard across >= minimumTravel, across >= along * dominance else { return nil }
        return translation.width > 0 ? -1 : 1
    }
}

// MARK: - The server's day

/// `GET /api/ios/day?date=YYYY-MM-DD`: one day's figures. Any number may be
/// null, and each part may be missing.
struct DayPayload: Decodable, Equatable {
    var date: String
    var recovery: Recovery?
    var previous: Previous?
    var averages: Averages?
    var sleep: Sleep?
    var strain: Strain?
    var steps: Double?
    var workouts: [StrainPayload.TodayWorkout]
    /// The 30 days ending `date`.
    var recoveryTrend: [TrendPoint]

    struct Recovery: Decodable, Equatable {
        var score: Double?
        var hrvMs: Double?
        var rhrBpm: Double?
        var scoreNote: String?

        enum CodingKeys: String, CodingKey {
            case score
            case hrvMs = "hrv_ms"
            case rhrBpm = "rhr_bpm"
            case scoreNote = "score_note"
        }
    }

    /// The day before, for "Up 4" and "1,445 Saturday".
    struct Previous: Decodable, Equatable {
        var date: String?
        var hrvMs: Double?
        var rhrBpm: Double?
        var steps: Double?

        enum CodingKeys: String, CodingKey {
            case date, steps
            case hrvMs = "hrv_ms"
            case rhrBpm = "rhr_bpm"
        }
    }

    struct Averages: Decodable, Equatable {
        var recovery30d: Double?
        var hrv30d: Double?
        var rhr30d: Double?

        enum CodingKeys: String, CodingKey {
            case recovery30d = "recovery_30d"
            case hrv30d = "hrv_30d"
            case rhr30d = "rhr_30d"
        }
    }

    struct Sleep: Decodable, Equatable {
        var hours: Double?
        var needHours: Double?

        enum CodingKeys: String, CodingKey {
            case hours
            case needHours = "need_hours"
        }
    }

    struct Strain: Decodable, Equatable {
        var value: Double?
        var hardestSince: String?
        var hardestOnRecord = false

        enum CodingKeys: String, CodingKey {
            case value
            case hardestSince = "hardest_since"
            case hardestOnRecord = "hardest_on_record"
        }

        init(value: Double? = nil, hardestSince: String? = nil, hardestOnRecord: Bool = false) {
            self.value = value
            self.hardestSince = hardestSince
            self.hardestOnRecord = hardestOnRecord
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            value = try c.decodeIfPresent(Double.self, forKey: .value)
            hardestSince = try c.decodeIfPresent(String.self, forKey: .hardestSince)
            hardestOnRecord = try c.decodeIfPresent(Bool.self, forKey: .hardestOnRecord) ?? false
        }
    }

    enum CodingKeys: String, CodingKey {
        case date, recovery, previous, averages, sleep, strain, steps, workouts
        case recoveryTrend = "recovery_trend"
    }

    init(date: String, recovery: Recovery? = nil, previous: Previous? = nil, averages: Averages? = nil,
         sleep: Sleep? = nil, strain: Strain? = nil, steps: Double? = nil,
         workouts: [StrainPayload.TodayWorkout] = [], recoveryTrend: [TrendPoint] = []) {
        self.date = date
        self.recovery = recovery
        self.previous = previous
        self.averages = averages
        self.sleep = sleep
        self.strain = strain
        self.steps = steps
        self.workouts = workouts
        self.recoveryTrend = recoveryTrend
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        date = try c.decode(String.self, forKey: .date)
        recovery = try c.decodeIfPresent(Recovery.self, forKey: .recovery)
        previous = try c.decodeIfPresent(Previous.self, forKey: .previous)
        averages = try c.decodeIfPresent(Averages.self, forKey: .averages)
        sleep = try c.decodeIfPresent(Sleep.self, forKey: .sleep)
        strain = try c.decodeIfPresent(Strain.self, forKey: .strain)
        steps = try c.decodeIfPresent(Double.self, forKey: .steps)
        workouts = try c.decodeIfPresent([StrainPayload.TodayWorkout].self, forKey: .workouts) ?? []
        recoveryTrend = try c.decodeIfPresent([TrendPoint].self, forKey: .recoveryTrend) ?? []
    }
}

extension StrainPayload.TodayWorkout: Equatable {
    static func == (a: Self, b: Self) -> Bool {
        a.id == b.id && a.sport == b.sport && a.startTimeIso == b.startTimeIso && a.durationSec == b.durationSec
            && a.distanceM == b.distanceM && a.avgHr == b.avgHr && a.maxHr == b.maxHr && a.strain == b.strain
    }
}

/// `GET /api/ios/calendar`: every day with a recovery score, oldest first.
struct DayCalendarPayload: Decodable, Equatable {
    var today: String?
    var days: [Entry]

    struct Entry: Decodable, Equatable {
        var date: String
        var recovery: Double?

        enum CodingKeys: String, CodingKey { case date, recovery }

        init(date: String, recovery: Double?) {
            self.date = date
            self.recovery = recovery
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            date = try c.decode(String.self, forKey: .date)
            recovery = try? c.decodeIfPresent(Double.self, forKey: .recovery)
        }
    }

    init(today: String?, days: [Entry]) {
        self.today = today
        self.days = days
    }

    /// The first day with any data; nil while nothing is known.
    var firstDay: CalendarDay? { days.compactMap { CalendarDay(key: $0.date) }.min() }

    /// The score on each day that has one, by its `yyyy-MM-dd` key.
    var scores: [String: Double] {
        Dictionary(days.compactMap { entry in entry.recovery.map { (entry.date, $0) } }, uniquingKeysWith: { _, new in new })
    }
}

/// The routes behind day navigation.
struct DayService {
    let api: APIClient

    func load(date: CalendarDay) async throws -> DayPayload {
        try await api.get("/api/ios/day", query: [URLQueryItem(name: "date", value: date.key)])
    }

    func calendar() async throws -> DayCalendarPayload {
        try await api.get("/api/ios/calendar")
    }
}

/// One past day as the page keeps it: the server's figures, that day's Fuel
/// total (nil when Fuel could not say), and when it was fetched.
struct DayEntry: Equatable {
    var payload: DayPayload
    var fuel: FuelDay?
    var fetchedAt: Date

    func isStale(now: Date, after interval: TimeInterval) -> Bool {
        now.timeIntervalSince(fetchedAt) >= interval
    }
}

// MARK: - The calendar

/// One day in the calendar sheet.
struct DayCalendarCell: Equatable, Identifiable {
    var day: CalendarDay
    var score: Double?
    var isToday: Bool
    var isFuture: Bool
    var isSelected: Bool

    var id: String { day.key }

    /// The recovery colour the day is filled with; nil with no score.
    var fill: Landform.Fill? { score.map(Landform.Fill.init(recoveryScore:)) }
}

struct DayCalendarMonth: Equatable, Identifiable {
    var id: String
    /// "December", or "December 2025" in another year.
    var title: String
    /// Empty places before the 1st, with the week running Monday to Sunday.
    var leadingBlanks: Int
    var days: [DayCalendarCell]
}

enum DayCalendar {
    /// Months from the first reading's to today's, oldest first, each laid out
    /// Monday to Sunday. Days after today are in their month but cannot be
    /// chosen.
    static func months(first: CalendarDay?, today: CalendarDay, scores: [String: Double],
                       selected: CalendarDay?, locale: Locale = .current) -> [DayCalendarMonth] {
        let start = min(first ?? today, today)
        var months: [DayCalendarMonth] = []
        var year = start.year, month = start.month
        let chosen = selected ?? today
        while (year, month) <= (today.year, today.month) {
            let firstOfMonth = CalendarDay(year: year, month: month, day: 1)
            let length = daysIn(year: year, month: month)
            let days = (1 ... length).map { number -> DayCalendarCell in
                let day = CalendarDay(year: year, month: month, day: number)
                return DayCalendarCell(day: day, score: scores[day.key], isToday: day == today,
                                       isFuture: day > today, isSelected: day == chosen)
            }
            let title = year == today.year ? firstOfMonth.format("MMMM", locale: locale)
                : firstOfMonth.format("MMMMy", locale: locale)
            months.append(DayCalendarMonth(id: String(format: "%04d-%02d", year, month), title: title,
                                           leadingBlanks: firstOfMonth.isoWeekday - 1, days: days))
            month += 1
            if month > 12 { month = 1; year += 1 }
        }
        return months
    }

    static func daysIn(year: Int, month: Int) -> Int {
        let next = month == 12 ? CalendarDay(year: year + 1, month: 1, day: 1) : CalendarDay(year: year, month: month + 1, day: 1)
        return CalendarDay(year: year, month: month, day: 1).days(until: next)
    }

    /// "M T W T F S S", the week as the grid runs it.
    static let weekdayInitials = ["M", "T", "W", "T", "F", "S", "S"]
}
