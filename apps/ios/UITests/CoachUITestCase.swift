import XCTest

/// Shared setup for the tab-switching UI tests: launch with fixtures, find the
/// real tab buttons, switch tabs, read the main-thread stall probe.
class CoachUITestCase: XCTestCase {
    /// The value of `-COACH_UI_FIXTURES`: `1` for the small fixtures, `scale`
    /// for a long-time user's volume of data (see `UIFixturesScale.swift`).
    var fixtures: String { "1" }

    static let tabs = ["Today", "Coach", "Activity", "Plans"]

    override func setUp() {
        continueAfterFailure = false
        // The system's notification prompt must not stop a tap.
        addUIInterruptionMonitor(withDescription: "system alerts") { alert in
            for label in ["Allow", "OK", "Don’t Allow"] where alert.buttons[label].exists {
                alert.buttons[label].tap()
                return true
            }
            return false
        }
    }

    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
    }

    /// Reads the app's stall probe (`ui-stall`, fixtures only): the worst gap in
    /// the main thread's answers over the last four seconds, in milliseconds.
    func stallLabel(in app: XCUIApplication) -> XCUIElement {
        let label = app.staticTexts["ui-stall"]
        XCTAssertTrue(label.waitForExistence(timeout: 10), "the stall probe is missing")
        return label
    }

    func worstStall(_ label: XCUIElement) -> Int {
        let digits = label.label.split(separator: " ").first.map { $0.drop(while: { !$0.isNumber }) } ?? ""
        return Int(digits) ?? 0
    }

    func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-COACH_UI_FIXTURES", fixtures, "-COACH_UI_PROBES", "1", "-COACH_DEBUG_TOKEN", "ui-test-fixture",
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        XCTAssertNotNil(waitForTab("Today", in: app, timeout: 30), "the tab bar never appeared")
        // Which pose this run is in: the window's size says compact or regular.
        print("POSE window=\(app.windows.firstMatch.frame.size)")
        return app
    }

    /// The real tab button: a tab bar's, or a rail's. The hidden keyboard-
    /// shortcut buttons share the labels but have no size, so only a button
    /// that is on screen counts.
    func tabButton(_ name: String, in app: XCUIApplication) -> XCUIElement {
        let bar = app.tabBars.buttons[name]
        if bar.exists { return bar }
        let candidates = app.buttons.matching(NSPredicate(format: "label == %@", name)).allElementsBoundByIndex
        return candidates.first { $0.frame.width > 1 && $0.frame.height > 1 } ?? candidates.first ?? app.buttons[name]
    }

    /// Waits for the real tab button to be on screen.
    func waitForTab(_ name: String, in app: XCUIApplication, timeout: TimeInterval = 10) -> XCUIElement? {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            let button = tabButton(name, in: app)
            if button.exists, button.frame.width > 1 { return button }
            Thread.sleep(forTimeInterval: 0.25)
        } while Date() < deadline
        return nil
    }

    /// Opens the fixture conversation titled `title` from the Coach tab and
    /// reports whether its row was found. Coach opens on a blank conversation:
    /// the list is beside it on a regular width, and on a compact one it is a
    /// drawer the threads button opens.
    @discardableResult
    func openThread(_ title: String, in app: XCUIApplication) -> Bool {
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
        if !row.waitForExistence(timeout: 2) {
            let threads = app.buttons["coach-threads"].firstMatch
            // As long as CoachDrawerUITests waits: a first visit on a loaded
            // simulator can take longer than 5 s to put the rail's items up.
            guard threads.waitForExistence(timeout: 10) else { return false }
            threads.tap()
        }
        guard row.waitForExistence(timeout: 5) else { return false }
        row.tap()
        return true
    }

    func press(_ name: String, in app: XCUIApplication, by keys: Bool, round: Int) {
        if keys {
            let number = (Self.tabs.firstIndex(of: name) ?? 0) + 1
            app.typeKey("\(number)", modifierFlags: .command)
        } else {
            let button = waitForTab(name, in: app)
            XCTAssertNotNil(button, "no \(name) tab in round \(round)")
            button?.tap()
        }
        XCTAssertEqual(app.state, .runningForeground, "the app died switching to \(name) in round \(round)")
    }
}
