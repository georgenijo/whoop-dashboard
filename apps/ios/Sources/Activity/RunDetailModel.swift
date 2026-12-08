import Foundation

/// Everything the run page says, as plain values: built from the workout
/// detail, the user's records and unit. Pure, so the sentences and the
/// Whoop-versus-Garmin note are tested.
struct RunDetailModel: Equatable {
    struct Hero: Equatable {
        var figure: String
        var unit: String?
        var lead: String
        var rest: String?
        var quiet: String?
    }

    struct Row: Equatable, Identifiable {
        var id: String
        var figure: String
        var unit: String?
        var label: String
        var note: String?
    }

    struct ZoneRow: Equatable, Identifiable {
        var zone: Int
        var minutes: Int
        var id: Int { zone }
        var label: String { "Zone \(zone)" }
    }

    /// "Run", "Walk": the page title.
    var title: String
    /// "Sunday, December 6".
    var dateLine: String
    var hero: Hero
    var rows: [Row]
    var zones: [ZoneRow]
    /// The question Coach opens with.
    var coachPrompt: String
    /// The capsule: "about this run" for a run, "about this session" otherwise.
    var askCoachTitle = "Ask Coach about this session"

    // The plate; empty or nil when the workout has no route.
    var route: [RoutePoint]
    var segments: [RouteSegment]
    var beads: [RouteBead]
    var profile: RunProfile
    var maxHr: Double?
    var averageHr: Double?
    var averageHrLabel: String?
    var climbLabel: String?
    var splits: [RunSplits.Split]
    var splitPaceLabels: [String]
    var paceUnit: String
    /// Where each full split ends along the run (0...1); the finish gets no
    /// tick of its own.
    var splitEdges: [Double]
    /// The sport's last 12 weeks, for a session with no heart-rate series:
    /// the ground of the left page, with a dot on this session's week.
    var weekGround: WeekGround?

    var hasRoute: Bool { route.count >= 2 }
    var hasHeartRate: Bool { profile.heartRate.count >= 2 && maxHr != nil }

    /// A sport's weekly totals, oldest first: distance for runs, minutes
    /// otherwise.
    struct WeekGround: Equatable {
        var samples: [LandformShape.Sample]
        var days: Int
        /// This session's week, when it is inside the window.
        var markUnit: Int?
        var isRun: Bool
        var startLabel: String
        var endLabel: String
        var partialLast: Bool
    }

    static func == (a: RunDetailModel, b: RunDetailModel) -> Bool {
        a.title == b.title && a.dateLine == b.dateLine && a.hero == b.hero && a.rows == b.rows && a.zones == b.zones
            && a.route == b.route && a.segments == b.segments && a.profile == b.profile && a.splits == b.splits
            && a.beads == b.beads && a.weekGround == b.weekGround
    }
}

enum RunDetailBuilder {
    struct Context {
        var units: ActivityUnits
        var locale: Locale = Locale(identifier: "en_US")
        /// Records from the Activity log; nil when the page was opened from elsewhere.
        var records: ActivityPayload.Records?
        /// Today's date, for "last week" and "this week".
        var today: CalendarDay?
        /// The weeks the Activity log has loaded, newest first, and its
        /// 12-week running series: the ground of a session with no heart-rate series.
        var weeks: [ActivityPayload.Week] = []
        var runDistanceByWeek: [ActivityPayload.WeekDistance] = []
        /// Whoop's strain for the whole day, when known.
        var dayStrain: Double?
    }

    /// Whoop and Garmin disagree on a heart rate when they differ by this many bpm.
    static let disagreement = 3.0

    static func build(_ workout: WorkoutDetail, context: Context) -> RunDetailModel {
        let units = context.units
        let locale = context.locale
        let garmin = workout.garmin
        let sport = ActivitySport(workout.sport)
        let day = CalendarDay(key: workout.date)

        let meters = [garmin?.distanceM, workout.distanceM].compactMap { $0 }.first { $0 > 0 }
        let timer = garmin?.extras?.movingDurationS ?? garmin?.extras?.elapsedDurationS ?? workout.durationSec

        // Heart rate, both sources.
        let garminHr = garmin?.avgHr.flatMap { $0 > 0 ? $0 : nil }
        let whoopHr = workout.avgHr.map(Double.init)
        let hr = heartRate(garmin: garminHr, whoop: whoopHr)

        // Series, zones, splits.
        let profile = RunProfile.make(series: garmin?.series, whoop: workout.hrSeries)
        let maxHr = zoneMaxHr(workout)
        let splits = RunSplits.make(laps: garmin?.laps, series: garmin?.series, unitMeters: units.unitMeters)
        let points = RouteGeometry.decimate(RouteGeometry.points(garmin?.route?.points ?? []), maxCount: 700)
        let segments: [RouteSegment] = {
            guard points.count >= 2, let maxHr else { return [] }
            return RouteGeometry.segments(points: points) { x in
                HeartRateZones.zone(bpm: profile.heartRate(atFraction: x) ?? 0, maxHr: maxHr)
            }
        }()
        let beads = meters.map { RouteGeometry.beads(points: points, totalMeters: $0, unitMeters: units.unitMeters) } ?? []

        // Rows.
        var rows: [RunDetailModel.Row] = []
        let avgPace: Double? = {
            if let sec = garmin?.avgPaceSecPerKm, sec > 0 { return units.paceSeconds(secPerKm: sec) }
            if let meters, let timer { return units.paceSeconds(durationSec: timer, meters: meters) }
            return nil
        }()
        if let avgPace, meters != nil, sport != .other || garmin != nil {
            rows.append(.init(id: "pace", figure: ActivityUnits.paceText(avgPace), unit: units.paceLabel,
                              label: "Average pace", note: fastestNote(splits, units: units)))
        }
        if let hr {
            rows.append(.init(id: "hr", figure: String(Int(hr.value.rounded())), unit: "bpm", label: "Average heart rate",
                              note: hr.note))
        }
        if let strain = workout.strain {
            rows.append(.init(id: "strain", figure: String(format: "%.1f", strain), unit: nil, label: "Strain",
                              note: context.dayStrain.map { strainDayNote($0) } ?? "Whoop"))
        }
        // A session with no route has no plate to carry the page, so it gets
        // one more real figure when there is one: the energy Whoop counted.
        if points.count < 2, let energy = energyRow(kilojoule: workout.kilojoule, locale: locale) {
            rows.append(energy)
        }

        // Hero.
        let sportName = TrendsFormat.sport(workout.sport)
        let hero = heroText(workout: workout, sport: sportName, meters: meters, timer: timer, day: day, context: context)

        let climb = garmin?.elevationGainM.flatMap { $0 > 0 ? units.climbText(meters: $0) : nil }
        let title = sport == .other ? sportName : (sport == .run ? "Run" : "Walk")
        let prompt = "Tell me about my \(sportName.lowercased()) on \(day?.weekdayMonthDay(locale) ?? workout.date). How did it go, and what should I take from it?"

        return RunDetailModel(
            title: title, dateLine: day?.weekdayMonthDay(locale) ?? workout.date, hero: hero, rows: rows,
            zones: zoneRows(workout), coachPrompt: prompt,
            askCoachTitle: sport == .run ? "Ask Coach about this run" : "Ask Coach about this session", route: points, segments: segments, beads: beads,
            profile: profile, maxHr: maxHr, averageHr: hr?.value,
            averageHrLabel: hr.map { "Average \(Int($0.value.rounded())) bpm, \($0.source)" },
            climbLabel: climb.map { "Climbed \($0)" }, splits: splits,
            splitPaceLabels: splits.map { ActivityUnits.paceText($0.seconds) }, paceUnit: units.paceLabel,
            splitEdges: splitEdges(count: splits.count, meters: meters, unitMeters: units.unitMeters),
            weekGround: profile.heartRate.count >= 2 ? nil
                : weekGround(sport: workout.sport ?? "", day: day, context: context))
    }

    /// Share of the run at the end of each full split.
    static func splitEdges(count: Int, meters: Double?, unitMeters: Double) -> [Double] {
        guard let meters, meters > 0, count > 0 else { return [] }
        return (1...count).map { min(1, Double($0) * unitMeters / meters) }
    }

    // MARK: Week ground

    /// The sport's last 12 weeks (this one included), or nil when the log has
    /// not loaded them or the sport has nothing in them.
    static func weekGround(sport rawSport: String, day: CalendarDay?, context: Context) -> RunDetailModel.WeekGround? {
        guard let today = context.today else { return nil }
        let kind = ActivitySport(rawSport)
        let thisWeek = today.weekStart
        let starts = (0..<12).map { thisWeek.adding(days: -7 * (11 - $0)) }
        var values: [Double]
        if kind == .run {
            // The server's series is the one source of weekly distance.
            let byStart = Dictionary(context.runDistanceByWeek.map { ($0.start, $0.distanceM) }, uniquingKeysWith: { $1 })
            guard !byStart.isEmpty else { return nil }
            values = starts.map { byStart[$0.key] ?? 0 }
        } else {
            guard !context.weeks.isEmpty else { return nil }
            let name = TrendsFormat.sport(rawSport)
            let byStart = Dictionary(context.weeks.map { week in
                (week.start, week.sessions.filter { session in
                    ActivitySport(session.sport) == kind && (kind != .other || TrendsFormat.sport(session.sport) == name)
                }.reduce(0) { $0 + $1.durationSec } / 60)
            }, uniquingKeysWith: { $1 })
            values = starts.map { byStart[$0.key] ?? 0 }
        }
        guard values.contains(where: { $0 > 0 }) else { return nil }
        let samples = values.enumerated().map { LandformShape.Sample(day: $0.offset, value: $0.element) }
        let mark = day.flatMap { d in starts.firstIndex { $0 == d.weekStart } }
        return .init(samples: samples, days: starts.count, markUnit: mark, isRun: kind == .run,
                     startLabel: starts[0].monthDay(context.locale), endLabel: "This week", partialLast: true)
    }

    // MARK: Heart rate

    struct HeartRate: Equatable {
        var value: Double
        /// "Garmin", "Whoop".
        var source: String
        var note: String
    }

    /// The figure is Garmin's when there is one (it is the watch on the wrist
    /// for the run). The note names both sources when they disagree.
    static func heartRate(garmin: Double?, whoop: Double?) -> HeartRate? {
        switch (garmin, whoop) {
        case let (g?, w?):
            if abs(g - w) >= disagreement {
                return .init(value: g, source: "Garmin", note: "Whoop read \(Int(w.rounded()))")
            }
            return .init(value: g, source: "Garmin", note: "Garmin and Whoop agree")
        case let (g?, nil): return .init(value: g, source: "Garmin", note: "Garmin")
        case let (nil, w?): return .init(value: w, source: "Whoop", note: "Whoop")
        case (nil, nil): return nil
        }
    }

    /// The highest heart rate the zones are measured against: the profile's
    /// max, else the highest the workout reached.
    static func zoneMaxHr(_ workout: WorkoutDetail) -> Double? {
        if let m = workout.profile?.maxHr, m > 0 { return Double(m) }
        let seen = [workout.garmin?.maxHr, workout.maxHr.map(Double.init)].compactMap { $0 }.filter { $0 > 0 }
        return seen.max()
    }

    // MARK: Zones

    /// Minutes in each zone, highest first, hiding zones with none. Garmin's
    /// own minutes when the run has them, otherwise Whoop's.
    static func zoneRows(_ workout: WorkoutDetail) -> [RunDetailModel.ZoneRow] {
        let seconds: [Double]
        if let g = workout.garmin?.hrZoneSeconds, GarminFormat.hasZones(g) {
            seconds = Array(g.prefix(5))
        } else if let z = workout.zones {
            seconds = [z.z1Ms, z.z2Ms, z.z3Ms, z.z4Ms, z.z5Ms].map { $0 / 1000 }
        } else {
            return []
        }
        return seconds.enumerated().reversed().compactMap { index, s in
            let minutes = Int((max(0, s) / 60).rounded())
            return minutes > 0 ? .init(zone: index + 1, minutes: minutes) : nil
        }
    }

    // MARK: Words

    /// "Whoop, on a 17.6 day"; "an" before a figure read with a vowel sound
    /// ("an 8.2", "an 11.0", "an 18.4").
    static func strainDayNote(_ strain: Double) -> String {
        let figure = String(format: "%.1f", strain)
        let vowel = figure.hasPrefix("8") || figure.hasPrefix("11.") || figure.hasPrefix("18.")
        return "Whoop, on \(vowel ? "an" : "a") \(figure) day"
    }

    /// "2,400 kJ" is 574 kcal: Whoop's energy for the session, nil when it has none.
    static func energyRow(kilojoule: Double?, locale: Locale = Locale(identifier: "en_US")) -> RunDetailModel.Row? {
        guard let kilojoule, kilojoule > 0 else { return nil }
        let kcal = Int((kilojoule / 4.184).rounded())
        return .init(id: "energy", figure: kcal.formatted(.number.grouping(.automatic).locale(locale)), unit: "kcal",
                     label: "Energy",
                     note: "Whoop")
    }

    static func fastestNote(_ splits: [RunSplits.Split], units: ActivityUnits) -> String? {
        guard splits.count >= 2, let best = RunSplits.fastest(splits) else { return nil }
        let word = units.usesMiles ? "mile" : "km"
        return "Fastest \(word) \(ActivityUnits.paceText(best.seconds))"
    }

    static func heroText(workout: WorkoutDetail, sport: String, meters: Double?, timer: Double?, day: CalendarDay?,
                         context: Context) -> RunDetailModel.Hero {
        let units = context.units
        let locale = context.locale
        let quiet = timeOfDayPhrase(workout.startLocal, day: day, locale: locale)
        let duration = timer.map { ActivityWords.duration(seconds: $0) }

        guard let meters else {
            let (figure, unit) = ActivityLogBuilder.durationFigure(timer ?? 0)
            return .init(figure: figure, unit: unit, lead: duration.map { "\($0) of \(sport.lowercased())." } ?? "\(sport).",
                         rest: nil, quiet: quiet)
        }
        let figure = units.distanceText(meters: meters)
        let records = context.records

        // The longest run yet.
        if let longest = records?.longestRun, longest.workoutId == workout.id {
            var rest: String?
            if let previous = longest.previousBestM, meters > previous {
                let extra = units.distance(meters: meters - previous)
                rest = "\(String(format: "%.1f", extra)) \(units.distanceLabel) farther than your previous longest" + (duration.map { ", in \($0)." } ?? ".")
            } else if let duration {
                rest = "In \(duration)."
            }
            return .init(figure: figure, unit: units.distanceLabel, lead: "Your longest run yet.", rest: rest, quiet: quiet)
        }

        var rest: String?
        if let day, let today = context.today, let record = records?.biggestRunWeek, record.start == day.weekStart.key {
            let when = ActivityLogBuilder.whenPhrase(weekStart: record.start, today: today, locale: locale)
            rest = "It made \(when) your biggest running week this year."
        }
        return .init(figure: figure, unit: units.distanceLabel, lead: duration.map { "In \($0)." } ?? "\(sport).",
                     rest: rest, quiet: quiet)
    }

    /// "Sunday at 9:40 in the morning." from the workout's local start.
    static func timeOfDayPhrase(_ startLocal: String?, day: CalendarDay?, locale: Locale) -> String? {
        guard let startLocal, let day else { return nil }
        let time = startLocal.split(whereSeparator: { $0 == "T" || $0 == " " }).dropFirst().first ?? Substring(startLocal)
        let parts = time.split(separator: ":")
        guard parts.count >= 2, let h = Int(parts[0]), let m = Int(parts[1]), (0..<24).contains(h) else { return nil }
        let hour12 = h % 12 == 0 ? 12 : h % 12
        let period: String
        switch h {
        case 5..<12: period = "in the morning"
        case 12..<17: period = "in the afternoon"
        case 17..<21: period = "in the evening"
        default: period = "at night"
        }
        return "\(day.weekdayLong(locale)) at \(hour12):\(String(format: "%02d", m)) \(period)."
    }
}
