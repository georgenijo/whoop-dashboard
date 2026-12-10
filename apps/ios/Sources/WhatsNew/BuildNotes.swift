import Foundation

/// The changes in this build, written at archive time by
/// `ci_scripts/build_notes.py` (Xcode Cloud's Beta workflow only) into the
/// bundled `BuildNotes.json`. A build without the file (local runs, Verify)
/// has no notes, and the app shows none.
struct BuildNotes: Decodable, Equatable {
    struct Change: Decodable, Equatable, Identifiable {
        let sha: String
        let title: String
        /// ISO 8601 commit date, with the committer's offset.
        let date: String

        var id: String { sha }
    }

    let build: String
    let commit: String
    /// Newest first.
    let changes: [Change]

    /// Notes from JSON, or nil when they're unreadable or list no changes.
    static func decode(_ data: Data) -> BuildNotes? {
        guard let notes = try? JSONDecoder().decode(BuildNotes.self, from: data), !notes.changes.isEmpty else {
            return nil
        }
        return notes
    }

    /// The notes bundled with this build, if any.
    static let bundled: BuildNotes? = {
        #if DEBUG
        if UIFixtures.isOn { return UIFixtures.buildNotes }
        #endif
        guard let url = Bundle.main.url(forResource: "BuildNotes", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return decode(data)
    }()
}

/// What the "What's new" sheet lists, and why.
struct WhatsNew: Identifiable, Equatable {
    enum Kind: Equatable {
        /// The changes since the newest one this person has seen.
        case sinceLastSeen
        /// The last-seen change isn't in this build's list (first run with
        /// notes, or a long gap): the newest few.
        case recent
        /// Everything in this build's notes, opened from Settings.
        case all
    }

    let build: String
    let kind: Kind
    let changes: [BuildNotes.Change]

    var id: String { "\(build)-\(kind)-\(changes.first?.sha ?? "")" }

    /// How many changes `.recent` shows.
    static let recentCount = 6

    /// What to show when the app opens, or nil when there's nothing new.
    static func onLaunch(_ notes: BuildNotes?, lastSeen: String?) -> WhatsNew? {
        guard let notes, let newest = notes.changes.first, newest.sha != lastSeen else { return nil }
        if let lastSeen, let seen = notes.changes.firstIndex(where: { $0.sha == lastSeen }) {
            return WhatsNew(build: notes.build, kind: .sinceLastSeen, changes: Array(notes.changes[..<seen]))
        }
        return WhatsNew(build: notes.build, kind: .recent, changes: Array(notes.changes.prefix(recentCount)))
    }

    /// The full list, for Settings → About.
    static func all(_ notes: BuildNotes) -> WhatsNew {
        WhatsNew(build: notes.build, kind: .all, changes: notes.changes)
    }

    /// The sheet's title. The build number is not part of it: an internal
    /// number is not the largest thing a person should read.
    static let title = "What’s new"

    /// "Version 1.0 (265)", set small under the title: the running app's
    /// own version, in the words of Settings' Version row, so the two can
    /// never disagree. Nil when the bundle has none.
    static func versionCaption(info: [String: Any]? = Bundle.main.infoDictionary) -> String? {
        SettingsFormat.version(info: info).map { "Version \($0)" }
    }

    var subtitle: String {
        switch kind {
        case .sinceLastSeen:
            return changes.count == 1
                ? "1 change since the last build you opened."
                : "\(changes.count) changes since the last build you opened."
        case .recent: return "Recent changes to the app."
        case .all: return "The latest changes to the app, newest first."
        }
    }

    /// One day's changes under its heading.
    struct Day: Equatable, Identifiable {
        let heading: String
        let changes: [BuildNotes.Change]
        var id: String { heading }
    }

    /// The changes grouped by the day they landed, newest day first: "Today",
    /// "Yesterday", then "Dec 8" (with the year when it isn't this year). A
    /// change with an unreadable date joins the day above it.
    func days(now: Date = .now, calendar: Calendar = .current, locale: Locale = .current) -> [Day] {
        var days: [Day] = []
        for change in changes {
            let heading = Self.dayHeading(change.date, now: now, calendar: calendar, locale: locale)
                ?? days.last?.heading ?? "Earlier"
            if let last = days.last, last.heading == heading {
                days[days.count - 1] = Day(heading: heading, changes: last.changes + [change])
            } else {
                days.append(Day(heading: heading, changes: [change]))
            }
        }
        return days
    }

    static func dayHeading(_ iso: String, now: Date, calendar: Calendar, locale: Locale) -> String? {
        guard let date = parse(iso) else { return nil }
        if calendar.isDate(date, inSameDayAs: now) { return "Today" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday) { return "Yesterday" }
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.setLocalizedDateFormatFromTemplate(sameYear ? "MMMd" : "yMMMd")
        return formatter.string(from: date)
    }

    private static func parse(_ iso: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        if let date = formatter.date(from: iso) { return date }
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: iso)
    }
}

/// Remembers the newest change this person has been shown, so each update's
/// notes appear once.
struct WhatsNewMemory {
    static let lastSeenKey = "whatsNew.lastSeenChange"

    var defaults: UserDefaults = .standard

    var lastSeen: String? { defaults.string(forKey: Self.lastSeenKey) }

    func markSeen(_ notes: BuildNotes) {
        guard let newest = notes.changes.first else { return }
        defaults.set(newest.sha, forKey: Self.lastSeenKey)
    }

    /// Whether the launch sheet may show at all. Never under the UI-test
    /// fixtures, whose tests would meet it, unless a DEBUG run asks for it
    /// with `-COACH_WHATS_NEW 1` (to preview the sheet on fixture data).
    static var launchSheetAllowed: Bool {
        #if DEBUG || COACH_LAB
        if DemoSession.isActive { return false }  // the walk-through starts at onboarding
        #endif
        #if DEBUG
        if UIFixtures.isOn {
            let override = ProcessInfo.processInfo.environment["COACH_WHATS_NEW"]
                ?? UserDefaults.standard.string(forKey: "COACH_WHATS_NEW")
            return override == "1"
        }
        #endif
        return true
    }
}
