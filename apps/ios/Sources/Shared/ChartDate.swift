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

    private struct TZKey: Hashable {
        let string: String
        let tzId: String
    }

    private static var tzParseCache: [TZKey: Date] = [:]
    private static var tzFormatters: [String: DateFormatter] = [:]

    static func parse(_ string: String, timeZone: TimeZone) -> Date? {
        if timeZone.identifier == TimeZone.current.identifier {
            return parse(string)
        }
        let tzId = timeZone.identifier
        let key = TZKey(string: string, tzId: tzId)
        lock.lock()
        defer { lock.unlock() }
        if let hit = tzParseCache[key] { return hit }
        let f: DateFormatter
        if let cached = tzFormatters[tzId] {
            f = cached
        } else {
            let created = DateFormatter()
            created.locale = Locale(identifier: "en_US_POSIX")
            created.calendar = Calendar(identifier: .gregorian)
            created.timeZone = timeZone
            created.dateFormat = "yyyy-MM-dd"
            if tzFormatters.count > 32 { tzFormatters.removeAll(keepingCapacity: true) }
            tzFormatters[tzId] = created
            f = created
        }
        guard let date = f.date(from: string) else { return nil }
        if tzParseCache.count > 1024 { tzParseCache.removeAll(keepingCapacity: true) }
        tzParseCache[key] = date
        return date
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
