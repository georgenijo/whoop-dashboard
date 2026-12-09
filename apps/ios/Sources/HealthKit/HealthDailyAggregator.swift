import Foundation

// On-device aggregation of raw HealthKit samples into one record per local
// calendar day, for Apple Watch as a main device. Pure functions over plain
// structs: no HealthKit store, so it is unit-testable and cannot touch the
// network. HealthKitService fetches the samples and posts the result.
//
// Dating matches how the server files Whoop sleep: a night belongs to the
// calendar day it ENDED (the wake-up date) in the user's local calendar, and
// that day's HRV, respiratory rate and blood oxygen are the readings taken
// during that night. Resting heart rate, active energy and heart-rate
// statistics are plain calendar-day values.

enum SleepStageKind: Equatable {
    case inBed
    case awake
    /// HealthKit asleepCore.
    case light
    case deep
    case rem
    /// "Asleep" with no stage breakdown (an iPhone or a third-party app).
    /// Counted as light so the night still has a duration.
    case unspecified
}

struct SleepSampleInput: Equatable {
    let start: Date
    let end: Date
    let stage: SleepStageKind
    let sourceId: String
    let isAppleWatch: Bool
}

struct QuantitySampleInput: Equatable {
    let start: Date
    let end: Date
    let value: Double
    let isAppleWatch: Bool
}

struct SleepNight: Equatable {
    /// Wake-up date, `yyyy-MM-dd` in the local calendar.
    let date: String
    let start: Date
    let end: Date
    let inBedMs: Int
    let lightMs: Int
    let deepMs: Int
    let remMs: Int
    let awakeMs: Int

    var asleepMs: Int { lightMs + deepMs + remMs }
}

struct HealthDailyInputs {
    var sleep: [SleepSampleInput] = []
    /// SDNN in milliseconds (HealthKit's HRV is SDNN, not RMSSD).
    var hrv: [QuantitySampleInput] = []
    var restingHeartRate: [QuantitySampleInput] = []
    var respiratoryRate: [QuantitySampleInput] = []
    /// Blood oxygen as HealthKit reports it: a fraction from 0 to 1.
    var oxygenSaturation: [QuantitySampleInput] = []
    var activeEnergyKcalByDay: [String: Double] = [:]
    var averageHeartRateByDay: [String: Double] = [:]
    var maxHeartRateByDay: [String: Double] = [:]
}

enum HealthDailyAggregator {
    /// Sleep samples closer together than this belong to one night.
    static let sessionGap: TimeInterval = 2 * 3600
    /// A cluster with less sleep than this is a nap or a stray sample, not the day's sleep.
    static let minAsleep: TimeInterval = 30 * 60
    /// The server rejects a night longer than 24 hours; a longer cluster is not one night.
    static let maxSession: TimeInterval = 20 * 3600

    // MARK: - Dates

    static func dateKey(_ date: Date, calendar: Calendar) -> String {
        let f = DateFormatter()
        f.calendar = calendar
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = calendar.timeZone
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    static func localTimestamp(_ date: Date, calendar: Calendar) -> String {
        let f = DateFormatter()
        f.calendar = calendar
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = calendar.timeZone
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return f.string(from: date)
    }

    private static let isoFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    // MARK: - Interval helpers

    struct Span: Equatable {
        var start: Date
        var end: Date
        var length: TimeInterval { end.timeIntervalSince(start) }
    }

    /// The parts of `span` not inside `covered` (sorted, non-overlapping).
    static func subtract(_ span: Span, covered: [Span]) -> [Span] {
        var pieces: [Span] = []
        var cursor = span.start
        for c in covered {
            if c.end <= cursor { continue }
            if c.start >= span.end { break }
            if c.start > cursor { pieces.append(Span(start: cursor, end: c.start)) }
            cursor = max(cursor, c.end)
            if cursor >= span.end { break }
        }
        if cursor < span.end { pieces.append(Span(start: cursor, end: span.end)) }
        return pieces
    }

    static func merge(_ spans: [Span]) -> [Span] {
        var merged: [Span] = []
        for s in spans.sorted(by: { $0.start < $1.start }) {
            if let last = merged.last, s.start <= last.end {
                merged[merged.count - 1].end = max(last.end, s.end)
            } else {
                merged.append(s)
            }
        }
        return merged
    }

    static func unionLength(_ spans: [Span]) -> TimeInterval {
        merge(spans).reduce(0) { $0 + $1.length }
    }

    struct StageSegment: Equatable {
        let span: Span
        let stage: SleepStageKind
    }

    // MARK: - Sleep

    /// De-duplicate overlapping stage samples from several sources. Apple Watch
    /// samples claim their time first; a sample from any other source only
    /// keeps the parts of its interval that nothing already claimed, so the
    /// same minute is never counted twice. "In bed" samples carry no stage and
    /// are only used for the time-in-bed span.
    static func resolveSegments(
        _ samples: [SleepSampleInput]
    ) -> (stages: [StageSegment], inBed: [Span]) {
        let valid = samples.filter { $0.end > $0.start }
        let inBed = valid.filter { $0.stage == .inBed }.map { Span(start: $0.start, end: $0.end) }
        let staged = valid.filter { $0.stage != .inBed }.sorted { a, b in
            if a.isAppleWatch != b.isAppleWatch { return a.isAppleWatch }
            if a.start != b.start { return a.start < b.start }
            return a.end < b.end
        }
        var covered: [Span] = []
        var segments: [StageSegment] = []
        for sample in staged {
            let pieces = subtract(Span(start: sample.start, end: sample.end), covered: covered)
            for piece in pieces {
                segments.append(StageSegment(span: piece, stage: sample.stage))
            }
            if !pieces.isEmpty { covered = merge(covered + pieces) }
        }
        return (segments, inBed)
    }

    private static func ms(_ seconds: TimeInterval) -> Int {
        Int((seconds * 1000).rounded())
    }

    /// One night per wake-up date (the longest, when a nap ends the same day).
    static func nights(from samples: [SleepSampleInput], calendar: Calendar) -> [String: SleepNight] {
        let (stages, inBed) = resolveSegments(samples)
        let all = (inBed + stages.map { $0.span }).sorted { $0.start < $1.start }
        guard let first = all.first else { return [:] }

        var clusters: [[Span]] = []
        var current = [first]
        var currentEnd = first.end
        for span in all.dropFirst() {
            if span.start.timeIntervalSince(currentEnd) <= sessionGap {
                current.append(span)
                currentEnd = max(currentEnd, span.end)
            } else {
                clusters.append(current)
                current = [span]
                currentEnd = span.end
            }
        }
        clusters.append(current)

        var byDate: [String: SleepNight] = [:]
        for cluster in clusters {
            guard let start = cluster.map({ $0.start }).min(),
                  let end = cluster.map({ $0.end }).max(),
                  end.timeIntervalSince(start) <= maxSession
            else { continue }

            var light: TimeInterval = 0
            var deep: TimeInterval = 0
            var rem: TimeInterval = 0
            for seg in stages where seg.span.start >= start && seg.span.end <= end {
                switch seg.stage {
                case .light, .unspecified: light += seg.span.length
                case .deep: deep += seg.span.length
                case .rem: rem += seg.span.length
                case .awake, .inBed: break
                }
            }
            let asleep = light + deep + rem
            guard asleep >= minAsleep else { continue }

            // Time in bed is everything the sleep samples cover; whatever of it
            // is not asleep (explicit awake time, in-bed-only time) is awake.
            let inBedSeconds = max(unionLength(cluster), asleep)
            let night = SleepNight(
                date: dateKey(end, calendar: calendar),
                start: start,
                end: end,
                inBedMs: ms(inBedSeconds),
                lightMs: ms(light),
                deepMs: ms(deep),
                remMs: ms(rem),
                awakeMs: max(0, ms(inBedSeconds) - ms(light) - ms(deep) - ms(rem))
            )
            if let existing = byDate[night.date], existing.asleepMs >= night.asleepMs { continue }
            byDate[night.date] = night
        }
        return byDate
    }

    // MARK: - Quantities

    private static func mean(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }

    /// Apple Watch readings win when the window has any; otherwise whatever there is.
    private static func preferWatch(_ samples: [QuantitySampleInput]) -> [QuantitySampleInput] {
        let watch = samples.filter { $0.isAppleWatch }
        return watch.isEmpty ? samples : watch
    }

    /// Mean of the readings taken during the night, falling back to the
    /// calendar day's readings when none fall inside it (or there is no night).
    static func windowMean(
        _ samples: [QuantitySampleInput],
        night: SleepNight?,
        dayStart: Date,
        dayEnd: Date
    ) -> Double? {
        if let night {
            let inNight = preferWatch(samples.filter { $0.start >= night.start && $0.start <= night.end })
            if let m = mean(inNight.map { $0.value }) { return m }
        }
        let inDay = preferWatch(samples.filter { $0.start >= dayStart && $0.start < dayEnd })
        return mean(inDay.map { $0.value })
    }

    /// The day's latest reading (HealthKit stores one resting heart rate per day).
    static func latestValue(
        _ samples: [QuantitySampleInput],
        dayStart: Date,
        dayEnd: Date
    ) -> Double? {
        let inDay = preferWatch(samples.filter { $0.end >= dayStart && $0.end < dayEnd })
        return inDay.max(by: { $0.end < $1.end })?.value
    }

    private static func round1(_ v: Double) -> Double { (v * 10).rounded() / 10 }

    // MARK: - Days

    /// One record per local calendar day from `from` through `through`
    /// (inclusive) that has any data. Days with nothing are left out.
    static func buildDays(
        _ inputs: HealthDailyInputs,
        from: Date,
        through: Date,
        calendar: Calendar
    ) -> [HealthKitIngestDailyMetrics] {
        let nightsByDate = nights(from: inputs.sleep, calendar: calendar)
        var days: [HealthKitIngestDailyMetrics] = []
        var dayStart = calendar.startOfDay(for: from)
        let last = calendar.startOfDay(for: through)
        while dayStart <= last {
            guard let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) else { break }
            let key = dateKey(dayStart, calendar: calendar)
            let night = nightsByDate[key]

            let sleep = night.map { n in
                HealthKitIngestSleep(
                    start: isoFormatter.string(from: n.start),
                    end: isoFormatter.string(from: n.end),
                    startLocal: localTimestamp(n.start, calendar: calendar),
                    endLocal: localTimestamp(n.end, calendar: calendar),
                    inBedMs: n.inBedMs,
                    lightMs: n.lightMs,
                    deepMs: n.deepMs,
                    remMs: n.remMs,
                    awakeMs: n.awakeMs
                )
            }
            let hrv = windowMean(inputs.hrv, night: night, dayStart: dayStart, dayEnd: dayEnd)
            let resting = latestValue(inputs.restingHeartRate, dayStart: dayStart, dayEnd: dayEnd)
            let respiratory = windowMean(inputs.respiratoryRate, night: night, dayStart: dayStart, dayEnd: dayEnd)
            let spo2 = windowMean(inputs.oxygenSaturation, night: night, dayStart: dayStart, dayEnd: dayEnd)
            let energy = inputs.activeEnergyKcalByDay[key]
            let avgHr = inputs.averageHeartRateByDay[key]
            let maxHr = inputs.maxHeartRateByDay[key]

            let day = HealthKitIngestDailyMetrics(
                date: key,
                sleep: sleep,
                hrvSdnnMs: hrv.map(round1),
                restingHr: resting.map { Int($0.rounded()) },
                respiratoryRate: respiratory.map(round1),
                // HealthKit reports a 0...1 fraction; the server stores percent.
                spo2Pct: spo2.map { round1($0 <= 1.0 ? $0 * 100 : $0) },
                activeEnergyKcal: energy.flatMap { $0 > 0 ? Int($0.rounded()) : nil },
                avgHr: avgHr.map { Int($0.rounded()) },
                maxHr: maxHr.map { Int($0.rounded()) }
            )
            if !day.isEmpty { days.append(day) }
            dayStart = dayEnd
        }
        return days
    }
}
