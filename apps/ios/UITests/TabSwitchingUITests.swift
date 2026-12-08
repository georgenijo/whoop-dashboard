import XCTest

/// Switches between the four tabs as fast as XCUITest can, against the
/// in-process fixtures (`-COACH_UI_FIXTURES 1`, see `UIFixtures.swift`), and
/// fails if the app dies or stops answering. Regression test for the crash on
/// fast Today -> Coach -> Activity switching.
///
/// Tabs are switched with the hardware-keyboard commands (⌘1 to ⌘4), which
/// need no tab-bar lookup (the Duo draws a rail, an iPhone a bar), plus a
/// variant that taps the tab buttons themselves.
///
/// Poses: the Duo's inner display in landscape and portrait, and the same
/// tests on a compact-width simulator for the folded (outer-display) layout.
///
///     xcodebuild test -scheme CoachUI -destination 'id=<simulator>'
final class TabSwitchingUITests: CoachUITestCase {
    private func switchFast(_ app: XCUIApplication, rounds: Int, keys: Bool) {
        for round in 0..<rounds {
            // Forward and back, with no waiting in between.
            for name in (round % 2 == 0 ? Self.tabs : Self.tabs.reversed()) {
                press(name, in: app, by: keys, round: round)
            }
            // Today -> Coach -> Activity, the order that crashed on the device.
            for name in ["Today", "Coach", "Activity", "Coach", "Today", "Activity"] {
                press(name, in: app, by: keys, round: round)
            }
        }
        // Still answering: a switch lands and the tab reports it.
        press("Today", in: app, by: keys, round: rounds)
        XCTAssertEqual(waitForTab("Today", in: app)?.isSelected, true, "the tab bar stopped answering")
    }

    func testFastKeyboardSwitchingInPortrait() {
        XCUIDevice.shared.orientation = .portrait
        switchFast(launch(), rounds: 30, keys: true)
    }

    func testFastKeyboardSwitchingInLandscape() {
        XCUIDevice.shared.orientation = .landscapeLeft
        switchFast(launch(), rounds: 30, keys: true)
    }

    func testFastTappingInLandscape() {
        XCUIDevice.shared.orientation = .landscapeLeft
        switchFast(launch(), rounds: 15, keys: false)
    }

    func testFastTappingInPortrait() {
        XCUIDevice.shared.orientation = .portrait
        switchFast(launch(), rounds: 15, keys: false)
    }

    /// Switching while screens are still loading, with the device turning.
    func testSwitchingDuringLaunchAndRotation() {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-COACH_UI_FIXTURES", "1", "-COACH_DEBUG_TOKEN", "ui-test-fixture"]
        app.launch()
        for round in 0..<10 {
            for name in ["Coach", "Activity", "Today", "Plans", "Coach", "Today"] {
                press(name, in: app, by: true, round: round)
            }
            XCUIDevice.shared.orientation = round % 2 == 0 ? .landscapeLeft : .portrait
        }
    }

    /// Opening a conversation, then leaving by tab: the pushed page goes away
    /// with its tab.
    func testSwitchingAwayFromAnOpenConversation() {
        let app = launch()
        for round in 0..<8 {
            press("Coach", in: app, by: true, round: round)
            let thread = app.staticTexts["Easy week plan"].firstMatch
            if thread.waitForExistence(timeout: 5) { thread.tap() }
            press("Activity", in: app, by: true, round: round)
            press("Today", in: app, by: true, round: round)
            press("Coach", in: app, by: true, round: round)
            press("Plans", in: app, by: true, round: round)
        }
    }

    /// A switch must not hold the main thread: the tab bar's selection
    /// animation needs it to finish, and a held thread leaves the bubble stuck.
    /// The app's stall probe (`ui-stall`, fixtures only) reports the worst gap
    /// in the main thread's answers over the last four seconds; read it after
    /// each switch, first visits and repeat visits both.
    func testSwitchingTabsDoesNotStallTheMainThread() throws {
        let app = launch()
        let label = app.staticTexts["ui-stall"]
        XCTAssertTrue(label.waitForExistence(timeout: 10), "the stall probe is missing")
        func worst() -> Int {
            let text = label.label
            let digits = text.split(separator: " ").first.map { $0.drop(while: { !$0.isNumber }) } ?? ""
            return Int(digits) ?? 0
        }
        var results: [String] = []
        var overall = 0
        for visit in ["first", "again"] {
            for name in ["Coach", "Activity", "Plans", "Today"] {
                Thread.sleep(forTimeInterval: 4.5)   // let the previous switch age out of the window
                press(name, in: app, by: true, round: 0)
                Thread.sleep(forTimeInterval: 2.5)   // the switch and the loads it starts
                let ms = worst()
                overall = max(overall, ms)
                results.append("\(visit) visit to \(name): worst main-thread gap \(ms) ms")
            }
        }
        let report = results.joined(separator: "\n")
        print("STALLS\n\(report)")
        let attachment = XCTAttachment(string: report)
        attachment.lifetime = .keepAlways
        add(attachment)
        // A frame is 8 to 17 ms; 250 ms is a visible freeze.
        XCTAssertLessThan(overall, 250, "a tab switch held the main thread:\n\(report)")
    }
}
