import SwiftUI

/// Turns the dashboard's recovery readings into the samples of Today's
/// 30-day landform. Pure.
enum TodayLandform {
    /// Days in the window, ending today.
    static let days = 30

    private struct ReadingsKey: Hashable {
        let trend: [TrendPoint]
        let today: Date
        let localeId: String
        let calendarId: Calendar.Identifier
        let tzId: String
    }

    private struct OthersKey: Hashable {
        let data: TodayRangeData
        let today: Date
        let localeId: String
        let calendarId: Calendar.Identifier
        let tzId: String
    }

    private static let cacheLock = NSLock()
    private static var samplesCache: [ReadingsKey: [LandformShape.Sample]] = [:]
    private static var readingsCache: [ReadingsKey: LandformReadings] = [:]
    private static var othersCache: [OthersKey: [Series]] = [:]

    /// One sample per reading, placed by calendar day: 0 is 29 days ago, 29 is
    /// today. Readings outside the window (the backend sends the last 30
    /// *readings*, which can reach further back when there are gaps), readings
    /// without a score and future dates are dropped.
    static func samples(trend: [TrendPoint], now: Date = Date(), calendar: Calendar = .current) -> [LandformShape.Sample] {
        let today = calendar.startOfDay(for: now)
        let key = ReadingsKey(
            trend: trend, today: today, localeId: "",
            calendarId: calendar.identifier, tzId: calendar.timeZone.identifier
        )
        cacheLock.lock()
        if let hit = samplesCache[key] {
            cacheLock.unlock()
            return hit
        }
        cacheLock.unlock()
        let result = samples(points: trend.map { ($0.date, $0.raw) }, now: now, calendar: calendar)
        cacheLock.lock()
        if samplesCache.count >= 16 { samplesCache.removeAll(keepingCapacity: true) }
        samplesCache[key] = result
        cacheLock.unlock()
        return result
    }

    /// The same placement for any dated series. `throughYesterday` leaves
    /// today out, for a figure still being earned.
    static func samples(points: [(date: String, value: Double?)], throughYesterday: Bool = false,
                        now: Date = Date(), calendar: Calendar = .current) -> [LandformShape.Sample] {
        let today = calendar.startOfDay(for: now)
        return points.compactMap { point in
            guard let raw = point.value, raw.isFinite,
                  let date = ChartDate.parse(point.date, timeZone: calendar.timeZone),
                  let ago = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: today).day,
                  ((throughYesterday ? 1 : 0)..<days).contains(ago) else { return nil }
            return LandformShape.Sample(day: days - 1 - ago, value: raw)
        }
    }

    /// What a finger on the ground reads: the day's recovery, as scored.
    static func readings(trend: [TrendPoint], now: Date = Date(), calendar: Calendar = .current,
                         locale: Locale = .current) -> LandformReadings {
        let today = calendar.startOfDay(for: now)
        let key = ReadingsKey(
            trend: trend, today: today, localeId: locale.identifier,
            calendarId: calendar.identifier, tzId: calendar.timeZone.identifier
        )
        cacheLock.lock()
        if let hit = readingsCache[key] {
            cacheLock.unlock()
            return hit
        }
        cacheLock.unlock()
        let result = LandformReadings.daily(samples(trend: trend, now: now, calendar: calendar), days: days,
                                            lastDay: today, unit: "%", calendar: calendar, locale: locale)
        cacheLock.lock()
        if readingsCache.count >= 16 { readingsCache.removeAll(keepingCapacity: true) }
        readingsCache[key] = result
        cacheLock.unlock()
        return result
    }

    /// The fill for the landform: the state color of the reading on show,
    /// or neutral ground when there isn't one.
    static func fill(score: Double?) -> Landform.Fill {
        score.map(Landform.Fill.init(recoveryScore:)) ?? .ground
    }
}

// MARK: The range

/// The month of sleep and strain that stands behind recovery on Today's
/// ground, as the server sent it. Either may be empty.
struct TodayRangeData: Hashable {
    /// Hours in bed a night, as the Sleep row shows it.
    var sleep: [SleepPayload.DurationPoint] = []
    var strain: [TrendPoint] = []
}

extension TodayLandform {
    /// One series over the 30-day window, with everything the ground says
    /// about it when it stands in front.
    struct Series: Equatable {
        enum ID: String {
            case recovery, sleep, strain

            /// The hue a hill takes while a finger is on the range, on its
            /// dot, its ridge and the mark beside its reading. Recovery has
            /// none of its own: it is its state color.
            var tint: Color? {
                switch self {
                case .recovery: return nil
                case .sleep: return Theme.Palette.rangeSleep
                case .strain: return Theme.Palette.rangeStrain
                }
            }
        }

        var id: ID
        /// Written above its ridge when it stands behind another ("Sleep").
        var name: String
        var samples: [LandformShape.Sample]
        /// What a finger reads when this series is in front.
        var readings: LandformReadings
        /// The dotted line of the one recovery landform. A range draws
        /// none, so only recovery has them.
        var average: Double?
        var averageLabel: String?
        /// "Today", or the weekday of its latest reading.
        var endLabel: String

        /// Too few readings make no landform.
        var isDrawable: Bool { Set(samples.map(\.day)).count >= LandformShape.minimumSamples }
    }

    /// A row's own 30 days as a series for the ground.
    static func series(id: Series.ID, name: String, samples: [LandformShape.Sample], unit: String?, digits: Int,
                       now: Date, context: TodayCopyContext) -> Series {
        let today = context.calendar.startOfDay(for: now)
        let sorted = samples.sorted { $0.day < $1.day }
        let latest = sorted.last.flatMap { context.calendar.date(byAdding: .day, value: $0.day - (days - 1), to: today) }
        return Series(
            id: id, name: name, samples: sorted,
            readings: LandformReadings.daily(sorted, days: days, lastDay: today, unit: unit, digits: digits,
                                             calendar: context.calendar, locale: context.locale),
            average: nil, averageLabel: nil,
            endLabel: latest.map { $0 == today ? "Today" : context.weekday($0) } ?? "Today")
    }

    /// Recovery as a series: the page's own average and labels, for the one
    /// landform Today draws when it has no range.
    static func recovery(trend: [TrendPoint], facts: TodayFacts, now: Date, context: TodayCopyContext) -> Series {
        Series(id: .recovery, name: "Recovery",
               samples: samples(trend: trend, now: now, calendar: context.calendar),
               readings: readings(trend: trend, now: now, calendar: context.calendar, locale: context.locale),
               average: facts.recoveryAverage,
               averageLabel: TodayCopy.averageLabel(facts.recoveryAverage, context: context),
               endLabel: TodayCopy.landformEnd(facts, context: context))
    }

    /// Sleep (hours in bed) and strain as series. Strain stops at the last
    /// finished day, like its row: today's is still being earned.
    static func others(_ data: TodayRangeData, now: Date, context: TodayCopyContext) -> [Series] {
        let today = context.calendar.startOfDay(for: now)
        let key = OthersKey(
            data: data, today: today, localeId: context.locale.identifier,
            calendarId: context.calendar.identifier, tzId: context.calendar.timeZone.identifier
        )
        cacheLock.lock()
        if let hit = othersCache[key] {
            cacheLock.unlock()
            return hit
        }
        cacheLock.unlock()
        let result = [
            series(id: .sleep, name: "Sleep",
                   samples: samples(points: data.sleep.map { ($0.date, $0.rawHours) }, now: now, calendar: context.calendar),
                   unit: "h", digits: 1, now: now, context: context),
            series(id: .strain, name: "Strain",
                   samples: samples(points: data.strain.map { ($0.date, $0.raw) }, throughYesterday: true,
                                    now: now, calendar: context.calendar),
                   unit: nil, digits: 1, now: now, context: context)
        ]
        cacheLock.lock()
        if othersCache.count >= 8 { othersCache.removeAll(keepingCapacity: true) }
        othersCache[key] = result
        cacheLock.unlock()
        return result
    }

    /// The ground as it stands: the series in front and up to two behind it.
    struct Ground: Equatable {
        var front: Series
        var behind: [Series]

        /// The fill of the series in front: recovery's state color when it
        /// has a reading, otherwise a neutral, a step nearer than the ridges
        /// behind it when there are any. No other series ever takes a state color.
        func frontFill(score: Double?) -> Landform.Fill {
            if front.id == .recovery, let score { return Landform.Fill(recoveryScore: score) }
            return behind.isEmpty ? .ground : .near
        }

        /// The neutral of a ridge behind: `ground`, then the farther one.
        static func fill(behind index: Int) -> Landform.Fill { index == 0 ? .ground : .far }

        /// The hue the series in front takes while a finger is on the range:
        /// recovery's state color, or its own when another series leads.
        func frontTint(score: Double?) -> Color {
            front.id.tint ?? score.map { Landform.Fill(recoveryScore: $0).color } ?? Theme.Palette.ink
        }
    }

    /// Which series stands in front and which stand behind it: recovery in
    /// front, then sleep, then strain. A series with too few readings to draw
    /// is left out, so the first that can be drawn leads when recovery
    /// cannot. Nil unless sleep or strain can be drawn: Today then keeps its
    /// one recovery landform.
    static func ground(recovery: Series, others: [Series]) -> Ground? {
        let behind = others.filter(\.isDrawable)
        guard !behind.isEmpty else { return nil }
        if recovery.isDrawable {
            return Ground(front: recovery, behind: Array(behind.prefix(LandformShape.maximumRidgesBehind)))
        }
        return Ground(front: behind[0], behind: Array(behind.dropFirst().prefix(LandformShape.maximumRidgesBehind)))
    }
}
