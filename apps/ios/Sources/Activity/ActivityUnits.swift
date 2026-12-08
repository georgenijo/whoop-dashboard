import Foundation

/// Distance, pace and climb in the user's unit. Pure, so every rule is tested.
///
/// The unit is the Coach distance unit (`CoachDistanceUnit`, saved in
/// Settings). When none is saved it follows the device's measurement system:
/// the US reads miles, everywhere else kilometres.
struct ActivityUnits: Equatable {
    var usesMiles: Bool
    var locale: Locale = Locale(identifier: "en_US")

    static let metersPerMile = 1609.344

    /// `serverValue` is the saved `distance_unit` ("mi" or "km"); anything
    /// else (unset, unknown) falls back to the locale.
    init(serverValue: String?, locale: Locale = .current) {
        switch serverValue.flatMap(CoachDistanceUnit.init(rawValue:)) {
        case .miles: usesMiles = true
        case .kilometers: usesMiles = false
        case nil: usesMiles = locale.measurementSystem == .us
        }
        self.locale = locale
    }

    init(usesMiles: Bool, locale: Locale = Locale(identifier: "en_US")) {
        self.usesMiles = usesMiles
        self.locale = locale
    }

    /// "mi" or "km".
    var distanceLabel: String { usesMiles ? "mi" : "km" }
    /// "/mi" or "/km".
    var paceLabel: String { usesMiles ? "/mi" : "/km" }
    /// Meters in one distance unit.
    var unitMeters: Double { usesMiles ? Self.metersPerMile : 1000 }

    func distance(meters: Double) -> Double { meters / unitMeters }

    /// "5.85", "19.8": `fractionDigits` digits, the locale's separators.
    func distanceText(meters: Double, fractionDigits: Int = 2) -> String {
        distance(meters: meters).formatted(.number.precision(.fractionLength(fractionDigits)).locale(locale))
    }

    /// "5.85 mi".
    func distanceWithUnit(meters: Double, fractionDigits: Int = 2) -> String {
        "\(distanceText(meters: meters, fractionDigits: fractionDigits)) \(distanceLabel)"
    }

    /// Seconds per mile or per km, from seconds per km.
    func paceSeconds(secPerKm: Double) -> Double { usesMiles ? secPerKm * Self.metersPerMile / 1000 : secPerKm }

    /// Seconds per unit from a time and a distance; nil when either is unusable.
    func paceSeconds(durationSec: Double, meters: Double) -> Double? {
        guard durationSec > 0, meters > 0 else { return nil }
        return durationSec / distance(meters: meters)
    }

    /// "13:56": minutes and seconds per unit.
    static func paceText(_ secondsPerUnit: Double) -> String {
        guard secondsPerUnit.isFinite, secondsPerUnit > 0 else { return "—" }
        let total = Int(secondsPerUnit.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    /// Climb as "281 ft" or "86 m".
    func climbText(meters: Double) -> String {
        usesMiles ? "\(Int((meters * 3.28084).rounded())) ft" : "\(Int(meters.rounded())) m"
    }
}

/// Words for durations and counts in the log's sentences.
enum ActivityWords {
    /// "1 h 28 min", "38 min", "2 h 00 min": minutes are padded once there are hours.
    static func duration(seconds: Double) -> String {
        let minutes = Int((max(0, seconds) / 60).rounded())
        let h = minutes / 60
        let m = minutes % 60
        return h > 0 ? String(format: "%d h %02d min", h, m) : "\(m) min"
    }

    /// "1h 28m", "45m", "2h": the short form for the log's scannable lines.
    static func compactDuration(seconds: Double) -> String {
        let minutes = Int((max(0, seconds) / 60).rounded())
        let h = minutes / 60
        let m = minutes % 60
        if h == 0 { return "\(m)m" }
        return m == 0 ? "\(h)h" : "\(h)h \(m)m"
    }

    /// "5 sessions", "1 run": a count with its noun, in digits.
    static func count(_ n: Int, _ one: String, _ many: String) -> String {
        "\(n) \(n == 1 ? one : many)"
    }

    private static let small = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten",
                                "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen",
                                "eighteen", "nineteen", "twenty"]

    /// "six", up to twenty; digits after that.
    static func number(_ n: Int) -> String { (0...20).contains(n) ? small[n] : String(n) }

    /// "Six", for the start of a sentence.
    static func capitalizedNumber(_ n: Int) -> String {
        let word = number(n)
        return word.prefix(1).uppercased() + word.dropFirst()
    }

    private static let ordinals = ["first", "second", "third", "fourth", "fifth", "sixth", "seventh", "eighth",
                                   "ninth", "tenth"]

    /// "third": the 1-based position, in words up to tenth and "12th" after that.
    static func ordinal(_ position: Int) -> String {
        (1...ordinals.count).contains(position) ? ordinals[position - 1] : "\(position)th"
    }
}
