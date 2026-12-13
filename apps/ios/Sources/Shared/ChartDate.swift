import Foundation

/// Backend days are calendar dates ("yyyy-MM-dd"), not instants. Parse them
/// as local midnight so Swift Charts' axis and readout formatters — which use
/// the device time zone — print the same day the backend meant. Parsing as UTC
/// labelled every point one day early anywhere west of Greenwich.
enum ChartDate {
    private static let lock = NSLock()
    private static var lastTimeZoneId: String = ""
    private static var parseCache: [String: Date] = [:]
    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    // Re-read the zone on every call: a formatter that captured `.current`
    // once would keep parsing in the old zone after the device changes zones,
    // while display formatters follow the new one. Only mutate `formatter.timeZone`
    // and clear the cache when the zone identifier actually changes.
    private static func syncTimeZoneLocked() {
        let current = TimeZone.current
        let id = current.identifier
        if id != lastTimeZoneId {
            lastTimeZoneId = id
            formatter.timeZone = current
            parseCache.removeAll(keepingCapacity: true)
        }
    }

    static func parse(_ string: String) -> Date? {
        lock.lock()
        defer { lock.unlock() }
        syncTimeZoneLocked()
        if let hit = parseCache[string] { return hit }
        guard let date = formatter.date(from: string) else { return nil }
        if parseCache.count > 1024 { parseCache.removeAll(keepingCapacity: true) }
        parseCache[string] = date
        return date
    }

    static func key(_ date: Date) -> String {
        lock.lock()
        defer { lock.unlock() }
        syncTimeZoneLocked()
        return formatter.string(from: date)
    }
}
