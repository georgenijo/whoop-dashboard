import XCTest
@testable import Coach

/// Which of a build's notes the "What's new" sheet shows, and when.
final class WhatsNewTests: XCTestCase {
    private func change(_ n: Int, date: String = "2026-12-09T10:00:00-05:00") -> BuildNotes.Change {
        BuildNotes.Change(sha: "sha\(n)", title: "Change \(n)", date: date)
    }

    /// Ten changes, newest (sha10) first.
    private var notes: BuildNotes {
        BuildNotes(build: "265", commit: "sha10", changes: (1...10).reversed().map { change($0) })
    }

    func testShowsOnlyTheChangesNewerThanTheLastSeen() throws {
        let shown = try XCTUnwrap(WhatsNew.onLaunch(notes, lastSeen: "sha7"))
        XCTAssertEqual(shown.kind, .sinceLastSeen)
        XCTAssertEqual(shown.changes.map(\.sha), ["sha10", "sha9", "sha8"])
        XCTAssertEqual(WhatsNew.title, "What’s new")
        XCTAssertEqual(WhatsNew.versionCaption(info: ["CFBundleShortVersionString": "1.4", "CFBundleVersion": "265"]),
                       "Version 1.4 (265)")
        XCTAssertEqual(shown.subtitle, "3 changes since the last build you opened.")
    }

    func testOneNewChangeIsSingular() throws {
        let shown = try XCTUnwrap(WhatsNew.onLaunch(notes, lastSeen: "sha9"))
        XCTAssertEqual(shown.changes.map(\.sha), ["sha10"])
        XCTAssertEqual(shown.subtitle, "1 change since the last build you opened.")
    }

    func testNothingNewShowsNothing() {
        XCTAssertNil(WhatsNew.onLaunch(notes, lastSeen: "sha10"))
    }

    func testFirstRunOrAnUnknownShaShowsTheNewestFewAsRecent() throws {
        for lastSeen in [nil, "gone-from-the-list"] {
            let shown = try XCTUnwrap(WhatsNew.onLaunch(notes, lastSeen: lastSeen))
            XCTAssertEqual(shown.kind, .recent)
            XCTAssertEqual(shown.changes.map(\.sha), ["sha10", "sha9", "sha8", "sha7", "sha6", "sha5"])
            XCTAssertEqual(shown.subtitle, "Recent changes to the app.")
        }
    }

    func testNoNotesShowNothing() {
        XCTAssertNil(WhatsNew.onLaunch(nil, lastSeen: nil))
        XCTAssertNil(BuildNotes.decode(Data(#"{"build":"1","commit":"c","changes":[]}"#.utf8)))
        XCTAssertNil(BuildNotes.decode(Data("not json".utf8)))
    }

    func testSettingsListsEverything() {
        let all = WhatsNew.all(notes)
        XCTAssertEqual(all.kind, .all)
        XCTAssertEqual(all.changes.count, 10)
    }

    func testTheSheetAndTheVersionRowReadTheSameVersion() {
        let info: [String: Any] = ["CFBundleShortVersionString": "1.4", "CFBundleVersion": "265"]
        XCTAssertEqual(SettingsFormat.version(info: info), "1.4 (265)")
        XCTAssertEqual(WhatsNew.versionCaption(info: info), "Version 1.4 (265)")
        // The running app's own: whatever one says, the other says.
        XCTAssertEqual(WhatsNew.versionCaption(), SettingsFormat.version().map { "Version \($0)" })
        XCTAssertEqual(SettingsFormat.version(info: ["CFBundleShortVersionString": "1.4"]), "1.4")
        XCTAssertNil(SettingsFormat.version(info: [:]))
        XCTAssertNil(WhatsNew.versionCaption(info: nil))
    }

    func testDecodesTheGeneratorsFile() throws {
        let json = #"""
        {"build": "265", "commit": "abc", "changes": [
          {"sha": "abc", "title": "Clearer send errors", "date": "2026-12-09T10:31:02-05:00"}]}
        """#
        let decoded = try XCTUnwrap(BuildNotes.decode(Data(json.utf8)))
        XCTAssertEqual(decoded.build, "265")
        XCTAssertEqual(decoded.changes.first?.title, "Clearer send errors")
    }

    func testMarkingSeenRemembersTheNewestChange() throws {
        let suite = "WhatsNewTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let memory = WhatsNewMemory(defaults: defaults)
        XCTAssertNil(memory.lastSeen)
        memory.markSeen(notes)
        XCTAssertEqual(memory.lastSeen, "sha10")
        XCTAssertNil(WhatsNew.onLaunch(notes, lastSeen: memory.lastSeen))
    }

    // MARK: Layout around the hinge

    func testASheetStraddlingTheHingeSplitsIntoAPageEachSide() throws {
        let columns = try XCTUnwrap(SheetFold.columns(.init(width: 650, hinge: 310...340)))
        XCTAssertEqual(columns.leading, 16...286)
        XCTAssertEqual(columns.trailing, 364...634)
        XCTAssertLessThan(columns.leading.upperBound, 310)
        XCTAssertGreaterThan(columns.trailing.lowerBound, 340)
    }

    func testNoHingeOrATightPageKeepsOneColumn() {
        XCTAssertNil(SheetFold.columns(.init(width: 466, hinge: nil)))
        XCTAssertNil(SheetFold.columns(.init(width: 0, hinge: 310...340)))
        // The hinge near an edge: one side is too narrow to read (and must not trap).
        XCTAssertNil(SheetFold.columns(.init(width: 650, hinge: 10...40)))
        XCTAssertNil(SheetFold.columns(.init(width: 650, hinge: 600...640)))
        XCTAssertNil(SheetFold.columns(.init(width: 650, hinge: 700...730)))
    }

    func testChangesGroupUnderTheDayTheyLanded() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        let now = ISO8601DateFormatter().date(from: "2026-12-09T18:00:00-05:00")!
        let shown = WhatsNew(build: "265", kind: .all, changes: [
            change(5, date: "2026-12-09T10:00:00-05:00"),
            change(4, date: "2026-12-09T08:00:00-05:00"),
            change(3, date: "2026-12-08T23:00:00-05:00"),
            change(2, date: "not a date"),
            change(1, date: "2025-11-30T12:00:00-05:00"),
        ])
        let days = shown.days(now: now, calendar: calendar, locale: Locale(identifier: "en_US"))
        XCTAssertEqual(days.map(\.heading), ["Today", "Yesterday", "Nov 30, 2025"])
        XCTAssertEqual(days.map { $0.changes.map(\.sha) }, [["sha5", "sha4"], ["sha3", "sha2"], ["sha1"]])
        let thisYear = WhatsNew(build: "1", kind: .all, changes: [change(1, date: "2026-12-01T12:00:00-05:00")])
        XCTAssertEqual(thisYear.days(now: now, calendar: calendar, locale: Locale(identifier: "en_US")).map(\.heading),
                       ["Dec 1"])
    }

    func testLaunchSheetIsAsTallAsItsListRoundedUp() {
        XCTAssertEqual(WhatsNewLayout.fittedHeight(content: 300.2, topInset: 70), 371)
        XCTAssertEqual(WhatsNewLayout.fittedHeight(content: 300, topInset: 70), 370)
    }
}
