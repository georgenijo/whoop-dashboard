import XCTest

/// Every step of a full-screen flow has a close button (`CoverClose`): the
/// first step of Fuel's targets and of device setup, which hide their bar on
/// a phone, used to be left only by a quiet text link. Device setup has no
/// path in the offline fixtures (its Settings row needs a real second device),
/// so it is covered by `CoverCloseTests` and by the renders.
final class CoverCloseUITests: CoachUITestCase {
    private func element(_ id: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Today → Fuel → "Change targets" opens the targets cover.
    private func openTargets(in app: XCUIApplication) {
        let fuel = element("today-fuel", in: app)
        XCTAssertTrue(fuel.waitForExistence(timeout: 15), "no Fuel cell on Today")
        fuel.tap()
        // The page's own identifier covers its buttons, so find the link by its words.
        let change = app.buttons["Change targets"]
        XCTAssertTrue(change.waitForExistence(timeout: 15), "Fuel has no targets link")
        change.tap()
        XCTAssertTrue(element("fuel-onboarding", in: app).waitForExistence(timeout: 10), "the targets cover did not open")
    }

    func testFuelTargetsCloseButtonLeavesFromTheFirstStep() throws {
        let app = launch()
        openTargets(in: app)
        let close = element("fuel-onboarding-close", in: app)
        XCTAssertTrue(close.waitForExistence(timeout: 5), "the first step has no close button")
        XCTAssertEqual(close.label, "Close")
        XCTAssertTrue(close.isHittable, "the close button cannot be tapped")
        attach(app, "fuel-targets-first-step")
        close.tap()
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"),
                                             object: element("fuel-onboarding", in: app))
        XCTAssertEqual(XCTWaiter().wait(for: [gone], timeout: 8), .completed, "the cover is still open after Close")
        XCTAssertTrue(app.buttons["Change targets"].waitForExistence(timeout: 5), "did not return to Fuel")
    }

    func testFuelTargetsCloseButtonLeavesFromAPushedStep() throws {
        let app = launch()
        openTargets(in: app)
        let goal = element("fuel-goal-train", in: app)
        XCTAssertTrue(goal.waitForExistence(timeout: 5), "no goal to choose")
        goal.tap()
        XCTAssertTrue(element("fuel-amount-continue", in: app).waitForExistence(timeout: 10), "the amount step did not open")
        let close = element("fuel-onboarding-close", in: app)
        XCTAssertTrue(close.waitForExistence(timeout: 5), "the pushed step has no close button")
        XCTAssertTrue(app.buttons["BackButton"].exists || app.navigationBars.buttons.firstMatch.exists, "the pushed step lost Back")
        attach(app, "fuel-targets-pushed-step")
        close.tap()
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"),
                                             object: element("fuel-onboarding", in: app))
        XCTAssertEqual(XCTWaiter().wait(for: [gone], timeout: 8), .completed, "the cover is still open after Close")
    }
}
