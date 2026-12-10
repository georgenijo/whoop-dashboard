import XCTest
@testable import Coach

/// The model sheet once resized itself a point a frame until the watchdog
/// killed the app (build 328). These pin that a fitted height is decided per
/// state of the content and can never follow the sheet's own movement.
final class FittedDetentTests: XCTestCase {
    func testFirstMeasurementForAStateIsTheHeight() {
        var fit = FittedDetent<String>()
        XCTAssertEqual(fit.propose(500.2, for: "anthropic"), 501, "rounded up, so the last row is never cut")
        XCTAssertEqual(fit.height, 501)
    }

    func testTheSheetsOwnCreepIsNeverFollowed() {
        var fit = FittedDetent<String>()
        _ = fit.propose(500, for: "chatgpt")
        // What the loop looked like: each resize nudged the insets by a
        // point, which asked for another resize (501, 502, 503, ...).
        for nudge in stride(from: CGFloat(0.25), to: FittedDetent<String>.tolerance - 1, by: 0.25) {
            XCTAssertNil(fit.propose(500 + nudge, for: "chatgpt"),
                         "a change under the tolerance is the sheet moving, not new content")
        }
        XCTAssertEqual(fit.height, 500)
    }

    func testOneStateTakesABoundedNumberOfDecisions() {
        var fit = FittedDetent<String>()
        var decisions = 0
        // Readings that swing far each time still end.
        for step in 0 ..< 1_000 {
            if fit.propose(step.isMultiple(of: 2) ? 400 : 600, for: "older") != nil { decisions += 1 }
        }
        XCTAssertEqual(decisions, 1 + FittedDetent<String>.maxCorrections)
    }

    func testAReadingTakenBeforeTheBarsSettleIsCorrected() {
        var fit = FittedDetent<String>()
        _ = fit.propose(414, for: "cursor")          // before the search bar's inset
        XCTAssertEqual(fit.propose(500, for: "cursor"), 500)
    }

    func testNewContentGetsANewHeightAndAFreshBudget() {
        var fit = FittedDetent<String>()
        _ = fit.propose(400, for: "latest")
        _ = fit.propose(600, for: "latest")
        _ = fit.propose(400, for: "latest")
        XCTAssertEqual(fit.propose(700, for: "older"), 700, "tapping older is new content")
        XCTAssertEqual(fit.propose(400, for: "latest"), 400, "and folding it again is too")
    }

    func testNothingMeasuredDecidesNothing() {
        var fit = FittedDetent<String>()
        XCTAssertNil(fit.propose(0, for: "anthropic"))
        XCTAssertNil(fit.height)
    }
}
