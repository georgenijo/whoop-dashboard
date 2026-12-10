import XCTest

/// The thread list as a drawer (compact width): everything in it can be
/// reached while it is open, and nothing of it while it is put away.
///
///     xcodebuild test -scheme CoachUI -only-testing:CoachUITests/CoachDrawerUITests -destination 'id=<simulator>'
final class CoachDrawerUITests: CoachUITestCase {
    func testTheDrawerIsReachableOpenAndOutOfReachClosed() throws {
        let app = launch()
        press("Coach", in: app, by: false, round: 0)
        let search = app.textFields["thread-search"]
        let newChat = app.buttons["thread-list-new-chat"]
        let settings = app.buttons["coach-sidebar-settings"]
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Easy week plan")).firstMatch
        let threads = app.buttons["coach-threads"].firstMatch
        try XCTSkipIf(search.waitForExistence(timeout: 3), "the list is a sidebar at this width")
        XCTAssertTrue(threads.waitForExistence(timeout: 10), "no threads button")

        for round in 0..<2 {
            threads.tap()
            XCTAssertTrue(search.waitForExistence(timeout: 5), "no search field in the open drawer, round \(round)")
            XCTAssertTrue(row.waitForExistence(timeout: 5), "no conversation in the open drawer, round \(round)")
            XCTAssertTrue(newChat.exists, "no New chat row, round \(round)")
            XCTAssertTrue(settings.exists, "no Settings row, round \(round)")
            let close = app.buttons["Close conversations"]
            XCTAssertTrue(close.exists, "nothing to close the drawer with, round \(round)")
            XCTAssertTrue(app.windows.firstMatch.frame.contains(close.frame), "the close area \(close.frame) leaves the screen")

            // The tree VoiceOver walks, not only what a query can find.
            let identifiers = Self.identifiers(in: try app.snapshot())
            for expected in ["thread-search", "thread-list-new-chat", "coach-sidebar-settings"] {
                XCTAssertTrue(identifiers.contains(expected), "\(expected) is missing from the tree, round \(round)")
            }

            close.tap()
            let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: search)
            XCTAssertEqual(XCTWaiter().wait(for: [gone], timeout: 5), .completed,
                           "the closed drawer's search field can still be reached, round \(round)")
            XCTAssertFalse(newChat.exists, "the closed drawer's New chat row can still be reached, round \(round)")
            XCTAssertFalse(row.exists, "the closed drawer's conversations can still be reached, round \(round)")
            XCTAssertFalse(settings.exists, "the closed drawer's Settings row can still be reached, round \(round)")
            let closed = Self.identifiers(in: try app.snapshot())
            XCTAssertFalse(closed.contains("thread-search"), "the closed drawer is still in the tree, round \(round)")
        }
    }

    private static func identifiers(in snapshot: XCUIElementSnapshot) -> Set<String> {
        var found: Set<String> = snapshot.identifier.isEmpty ? [] : [snapshot.identifier]
        for child in snapshot.children { found.formUnion(identifiers(in: child)) }
        return found
    }
}
