import CoreGraphics
import Foundation

/// What a ground can say about the unit (a day, or a week) under a finger:
/// the reading itself, not the smoothed ridge. Pure, so snapping and wording
/// can be tested without a view.
struct LandformReadings: Equatable {
    struct Reading: Equatable {
        /// Index in the window, 0 the oldest.
        var unit: Int
        /// The raw value as a figure: "63", "8.4", "41".
        var figure: String
        /// "%", "mi", "ms"; nil for a bare count.
        var unitText: String?
        /// The day ("Thu, Nov 26") or the week ("Nov 23 to 29").
        var title: String

        /// "63%", "8.4 mi", "41 ms", "6,240".
        var valueText: String {
            guard let unitText else { return figure }
            return unitText == "%" ? figure + unitText : "\(figure) \(unitText)"
        }
    }

    /// Length of the window the ground is drawn over.
    var days: Int
    /// One reading per unit that has one, oldest first.
    var readings: [Reading]
    private var byUnit: [Int: Reading]

    init(days: Int, readings: [Reading]) {
        self.days = days
        let sorted = readings.sorted { $0.unit < $1.unit }
        self.readings = sorted
        self.byUnit = Dictionary(uniqueKeysWithValues: sorted.map { ($0.unit, $0) })
    }

    static func == (lhs: LandformReadings, rhs: LandformReadings) -> Bool {
        lhs.days == rhs.days && lhs.readings == rhs.readings
    }

    /// O(1) exact lookup for a unit's reading.
    func reading(forUnit unit: Int) -> Reading? {
        byUnit[unit]
    }

    /// The unit whose point is nearest `x` on a ground laid out as `layout`
    /// (the oldest unit at `startX`, the newest at `nowX`).
    static func unit(atX x: CGFloat, days: Int, layout: LandformShape.Layout) -> Int {
        guard days > 1 else { return 0 }
        let step = (layout.nowX - layout.startX) / CGFloat(days - 1)
        guard step > 0, x.isFinite else { return 0 }
        let raw = ((x - layout.startX) / step).rounded()
        return Int(min(max(raw, 0), CGFloat(days - 1)))
    }

    /// X of a unit's point.
    static func x(ofUnit unit: Int, days: Int, layout: LandformShape.Layout) -> CGFloat {
        let step = (layout.nowX - layout.startX) / CGFloat(max(days - 1, 1))
        return layout.startX + CGFloat(unit) * step
    }

    /// The reading on `unit`, or when that unit has none (a gap in the data)
    /// the nearest one; the newer of two equally near.
    func reading(nearestToUnit unit: Int) -> Reading? {
        readings.min { a, b in
            let da = abs(a.unit - unit), db = abs(b.unit - unit)
            return da != db ? da < db : a.unit > b.unit
        }
    }

    func reading(atX x: CGFloat, layout: LandformShape.Layout) -> Reading? {
        reading(nearestToUnit: Self.unit(atX: x, days: days, layout: layout))
    }

    // MARK: Wording

    /// "63", "8.4", "6,240": `digits` fraction digits in the locale's separators.
    static func number(_ value: Double, digits: Int, locale: Locale) -> String {
        LocalizedNumberFormatterCache.string(from: value, minDigits: digits, maxDigits: digits, grouping: true, locale: locale)
    }

    /// Daily readings over a window of `days` ending on `lastDay`: the raw
    /// value, never the smoothed ridge, and the date ("Thu, Nov 26").
    static func daily(_ samples: [LandformShape.Sample], days: Int, lastDay: Date, unit: String?, digits: Int = 0,
                      calendar: Calendar, locale: Locale) -> LandformReadings {
        let byUnit = Dictionary(samples.map { ($0.day, $0.value) }, uniquingKeysWith: { _, new in new })
        let readings = byUnit.compactMap { unitIndex, value -> Reading? in
            guard (0..<days).contains(unitIndex), value.isFinite,
                  let date = calendar.date(byAdding: .day, value: unitIndex - (days - 1), to: lastDay) else { return nil }
            return Reading(unit: unitIndex, figure: number(value, digits: digits, locale: locale), unitText: unit,
                           title: format(date, template: "EEEMMMd", calendar: calendar, locale: locale))
        }
        return LandformReadings(days: days, readings: readings)
    }

    /// A date in `template` ("EEEMMMd" gives "Thu, Nov 26").
    static func format(_ date: Date, template: String, calendar: Calendar, locale: Locale) -> String {
        LocalizedDateFormatterCache.string(from: date, template: template, calendar: calendar, locale: locale)
    }
}

// MARK: A range under a finger

/// How the reading of a scrubbed range is set. Pure.
enum RangeScrubLayout {
    /// How the line of every hill's reading is set in the room it has.
    struct Line: Equatable {
        /// Whether the series in front is named too ("79% Recovery").
        var namesFront: Bool
        var spacing: CGFloat
        /// The day on a line of its own over the readings, which gives the
        /// line the width to name every hill.
        var dayAbove: Bool
    }

    /// The setting that names the most in the room there is, decided from
    /// the widest the line can be over the whole window, so it is the same
    /// on every day. One line that names every hill and ends in the day is
    /// taken where it fits. Otherwise the day goes above, if the page leaves
    /// the height (`tall`); with no height, the line gives up the front
    /// name, then its gaps, to keep the day on it. A width too narrow even
    /// for that puts the day above all the same.
    /// - Parameters:
    ///   - front: width of the series in front: its mark and widest reading.
    ///   - frontName: width of its name and the gap before it.
    ///   - behind: width of each hill behind: its mark, widest reading and name.
    ///   - day: width of the widest day.
    static func line(front: CGFloat, frontName: CGFloat, behind: [CGFloat], day: CGFloat, width: CGFloat,
                     tall: Bool) -> Line {
        func readings(_ named: Bool, _ spacing: CGFloat) -> CGFloat {
            front + (named ? frontName : 0) + behind.reduce(0) { $0 + spacing + $1 }
        }
        func oneLine(_ named: Bool, _ spacing: CGFloat) -> Bool { readings(named, spacing) + spacing + day <= width }
        let settings: [(Bool, CGFloat)] = [(true, 14), (true, 8), (false, 14), (false, 8)]
        if oneLine(true, 14) { return Line(namesFront: true, spacing: 14, dayAbove: false) }
        if !tall, let fits = settings.first(where: { oneLine($0.0, $0.1) }) {
            return Line(namesFront: fits.0, spacing: fits.1, dayAbove: false)
        }
        let fits = settings.first { readings($0.0, $0.1) <= width } ?? (false, 8)
        return Line(namesFront: fits.0, spacing: fits.1, dayAbove: true)
    }
}

/// The decision a touch makes: scrub, or leave it to the page's scrolling.
/// Held apart from UIKit so both directions can be tested.
struct LandformScrubTracker: Equatable {
    enum Phase: Equatable {
        /// Down, undecided.
        case waiting
        /// Scrubbing: follows the finger until it lifts.
        case scrubbing
        /// Not ours: a vertical drag or a lift before the press was long enough.
        case failed
    }

    /// How long a touch rests before it starts a scrub.
    static let hold: TimeInterval = 0.15
    /// Movement under this while waiting is still a rest.
    static let slop: CGFloat = 8
    /// A drag that starts this much more across than up or down scrubs at once.
    static let horizontalBias: CGFloat = 1.5

    private(set) var phase: Phase = .waiting
    let origin: CGPoint

    init(origin: CGPoint) { self.origin = origin }

    /// The finger moved to `point`.
    mutating func moved(to point: CGPoint) {
        guard phase == .waiting else { return }
        let dx = abs(point.x - origin.x), dy = abs(point.y - origin.y)
        guard hypot(dx, dy) > Self.slop else { return }
        phase = dx >= dy * Self.horizontalBias ? .scrubbing : .failed
    }

    /// `hold` has passed with the finger down.
    mutating func holdElapsed() {
        if phase == .waiting { phase = .scrubbing }
    }

    /// The finger lifted or the touch was taken.
    mutating func ended() {
        if phase == .waiting { phase = .failed }
    }
}
