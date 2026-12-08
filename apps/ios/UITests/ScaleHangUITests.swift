import XCTest

/// The same tab switching, against a long-time user's volume of data
/// (`-COACH_UI_FIXTURES scale`: about 950 workouts, 35 long conversations; see
/// `UIFixturesScale.swift`). The small fixtures never showed the 10 second
/// main-thread hang the iPhone Duo hit on TestFlight build 180 (a watchdog
/// kill, `0x8BADF00D`, in a SwiftUI layout pass), because a cost that grows
/// with history is invisible on a few rows.
///
/// The app's stall probe (`ui-stall`, fixtures only) reports the worst gap in
/// the main thread's answers over the last four seconds. Every step below
/// waits for the previous one to age out of that window, acts, waits for the
/// loads it starts, and reads the probe. Nothing may hold the main thread for
/// more than `budgetMs`: the tab bar's selection animation needs the main
/// thread to finish, and a held thread leaves its bubble stuck.
///
/// Poses: the Duo's inner display in landscape and portrait; run the same
/// tests on a compact-width simulator for the folded (outer-display) layout.
///
///     xcodebuild test -scheme CoachUI -destination 'id=<simulator>' -only-testing CoachUITests/ScaleHangUITests
final class ScaleHangUITests: CoachUITestCase {
    override var fixtures: String { "scale" }

    /// A frame is 8 to 17 ms; a second is a stuck tab bar. The device hang was 10 s.
    static let budgetMs = 1000

    private var results: [String] = []
    private var overall = 0

    override func setUp() {
        super.setUp()
        results = []
        overall = 0
    }

    /// Waits out the previous step, runs `action`, waits for what it starts (the
    /// probe reports the last four seconds, so `settle` stays under that),
    /// and records the worst main-thread gap it caused.
    private func measure(_ name: String, in app: XCUIApplication, label: XCUIElement, settle: TimeInterval = 2.5,
                         _ action: () -> Void) {
        Thread.sleep(forTimeInterval: 4.5)   // let the previous step age out of the probe's window
        action()
        XCTAssertEqual(app.state, .runningForeground, "the app died during: \(name)")
        Thread.sleep(forTimeInterval: settle)
        let ms = worstStall(label)
        overall = max(overall, ms)
        results.append("\(name): worst main-thread gap \(ms) ms")
    }

    /// Switches by keyboard, or by tapping the tab where the keyboard command
    /// did nothing (the Duo's folded layout ignores ⌘1 to ⌘4 in a simulator),
    /// and checks the switch happened: a tab that never changed measures nothing.
    private func go(_ name: String, in app: XCUIApplication) {
        func selected(within seconds: TimeInterval) -> Bool {
            let deadline = Date().addingTimeInterval(seconds)
            repeat {
                if tabButton(name, in: app).isSelected { return true }
                Thread.sleep(forTimeInterval: 0.1)
            } while Date() < deadline
            return false
        }
        press(name, in: app, by: true, round: 0)
        if selected(within: 1.5) { return }
        tabButton(name, in: app).tap()
        if !selected(within: 8) { XCTFail("the \(name) tab never became selected") }
    }

    private func finish() {
        let report = results.joined(separator: "\n")
        print("STALLS\n\(report)\nMAX \(overall) ms (budget \(Self.budgetMs) ms)")
        let attachment = XCTAttachment(string: report)
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTAssertLessThan(overall, Self.budgetMs, "a step held the main thread:\n\(report)")
    }

    private func visitEveryTab(_ app: XCUIApplication, label: XCUIElement, visits: [String]) {
        for visit in visits {
            for name in ["Coach", "Activity", "Plans", "Today"] {
                measure("\(visit) visit to \(name)", in: app, label: label) {
                    go(name, in: app)
                }
            }
        }
    }

    // MARK: Tab switches

    func testScaleTabSwitchesInLandscape() {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = launch()
        let label = stallLabel(in: app)
        visitEveryTab(app, label: label, visits: ["first", "again"])
        finish()
    }

    func testScaleTabSwitchesInPortrait() {
        XCUIDevice.shared.orientation = .portrait
        let app = launch()
        let label = stallLabel(in: app)
        visitEveryTab(app, label: label, visits: ["first", "again"])
        finish()
    }

    /// The device's pattern: fast switching, no waiting, then a check that the
    /// app still answers and the last switch left no stall.
    func testScaleFastSwitching() {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = launch()
        let label = stallLabel(in: app)
        Thread.sleep(forTimeInterval: 3)
        // Keys where they work, taps where the keyboard command does nothing.
        press("Coach", in: app, by: true, round: 0)
        Thread.sleep(forTimeInterval: 1.5)
        let keys = tabButton("Coach", in: app).isSelected
        for round in 0..<12 {
            for name in ["Today", "Coach", "Activity", "Coach", "Today", "Activity", "Plans"] {
                press(name, in: app, by: keys, round: round)
            }
        }
        press("Today", in: app, by: keys, round: 12)
        XCTAssertEqual(waitForTab("Today", in: app)?.isSelected, true, "the tab bar stopped answering")
        Thread.sleep(forTimeInterval: 2.5)
        let ms = worstStall(label)
        results.append("fast switching, 84 switches: worst main-thread gap \(ms) ms")
        overall = ms
        finish()
    }

    // MARK: The screens that grow with history

    /// Scrolling the Activity log back through years of weeks (each page near
    /// the end loads another), then leaving and coming back.
    func testScaleActivityHistory() {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = launch()
        let label = stallLabel(in: app)
        go("Activity", in: app)
        for page in 0..<8 {
            measure("scroll the Activity log, page \(page + 1)", in: app, label: label, settle: 1.5) {
                for _ in 0..<4 { app.swipeUp(velocity: .fast) }
            }
        }
        measure("leave Activity for Today", in: app, label: label) { go("Today", in: app) }
        measure("return to Activity", in: app, label: label) { go("Activity", in: app) }
        let year = app.buttons["activity-year"]
        if year.waitForExistence(timeout: 5) {
            measure("open Year", in: app, label: label, settle: 3.5) { year.tap() }
            measure("leave Year by tab", in: app, label: label) { go("Today", in: app) }
        }
        finish()
    }

    /// The Coach tab with 35 conversations, one of them 60 long Markdown messages.
    func testScaleCoachThreads() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = launch()
        let label = stallLabel(in: app)
        measure("first visit to Coach", in: app, label: label) { go("Coach", in: app) }
        // The newest conversation is the 60-message one: the first row. Found
        // as a row of the list, or by its title where the list shows no rows to
        // the accessibility tree (a collapsed split view), and tapped by a point
        // inside the window, because a split view's sidebar can report a frame
        // that starts left of the screen.
        func firstRowFrame() -> CGRect? {
            let cell = app.cells.element(boundBy: 0)
            if cell.exists, cell.frame.width > 1 { return cell.frame }
            return app.descendants(matching: .any)
                .matching(NSPredicate(format: "label BEGINSWITH %@", "Easy week plan")).allElementsBoundByIndex
                .first { $0.frame.width > 1 && $0.frame.maxX > 0 }?.frame
        }
        let deadline = Date().addingTimeInterval(8)
        while firstRowFrame().map({ $0.minX < 0 }) ?? true, Date() < deadline { Thread.sleep(forTimeInterval: 0.25) }
        guard let row = firstRowFrame(), row.minX >= 0 else {
            // Regular width keeps the list in a sidebar that starts hidden, and
            // a simulator run has no way to open it that this test trusts. The
            // folded layout, where the list is the whole screen, runs the rest.
            finish()
            throw XCTSkip("the thread list is a hidden sidebar at this width; first visit measured, threads skipped")
        }
        func openLongThread() {
            guard let frame = firstRowFrame() else { return }
            let window = app.windows.firstMatch.frame
            let left = max(frame.minX, 0)
            let x = left + min(frame.maxX - left, 360) / 2
            app.windows.firstMatch.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: min(x, window.width - 10), dy: frame.midY)).tap()
        }
        measure("open the 60-message thread", in: app, label: label, settle: 3.5) { openLongThread() }
        let reply = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "What the last few weeks show")).firstMatch
        XCTAssertTrue(reply.waitForExistence(timeout: 10), "the conversation never opened:\n\(app.debugDescription.prefix(5000))")
        for page in 0..<4 {
            measure("scroll the thread, page \(page + 1)", in: app, label: label, settle: 1.5) {
                for _ in 0..<4 { app.swipeDown(velocity: .fast) }
            }
        }
        measure("leave the open thread for Activity", in: app, label: label) { go("Activity", in: app) }
        measure("return to Coach", in: app, label: label) { go("Coach", in: app) }
        finish()
    }
}
