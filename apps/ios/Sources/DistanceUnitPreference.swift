import Foundation

/// Which unit distances are written in. The server keeps the saved choice
/// (Coach uses it for every distance it writes); this decides what to show
/// when nothing is saved, and remembers the last known choice on the device so
/// screens that don't fetch settings (Plans) write distances the same way.
enum DistanceUnitPreference {
    static let defaultsKey = "coach.distanceUnit"

    /// What an unset preference reads as: miles in the United States, kilometres elsewhere.
    static func localeDefault(_ locale: Locale = .current) -> CoachDistanceUnit {
        locale.measurementSystem == .us ? .miles : .kilometers
    }

    /// The unit to show: the saved one, or the locale default when nothing was saved.
    /// - Parameters:
    ///   - serverValue: the server's `distance_unit` ("km" or "mi"); it always has one, resolved to km when unset.
    ///   - isSet: the server's `distance_unit_set`. An older server doesn't send it, and its value is taken as saved.
    static func effective(serverValue: String?, isSet: Bool?, locale: Locale = .current) -> CoachDistanceUnit {
        if isSet == false { return localeDefault(locale) }
        return serverValue.flatMap(CoachDistanceUnit.init(rawValue:)) ?? localeDefault(locale)
    }

    /// The last unit seen on this device, or the locale default.
    static func current(defaults: UserDefaults = .standard, locale: Locale = .current) -> CoachDistanceUnit {
        defaults.string(forKey: defaultsKey).flatMap(CoachDistanceUnit.init(rawValue:)) ?? localeDefault(locale)
    }

    static func remember(_ unit: CoachDistanceUnit, defaults: UserDefaults = .standard) {
        defaults.set(unit.rawValue, forKey: defaultsKey)
    }

    /// Whether distances read in miles.
    static func usesMiles(defaults: UserDefaults = .standard, locale: Locale = .current) -> Bool {
        current(defaults: defaults, locale: locale) == .miles
    }
}
