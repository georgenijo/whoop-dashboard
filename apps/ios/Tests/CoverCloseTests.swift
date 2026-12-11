import XCTest
@testable import Coach

/// Where a full-screen flow's close button goes (`CoverClosePlacement`): the
/// same rule as a tab's buttons.
final class CoverCloseTests: XCTestCase {
    func testAPhoneDrawsTheCloseButtonInTheTitleRow() {
        XCTAssertTrue(CoverClosePlacement.inTitleRow(onSideRail: false, regularWidth: false, isPad: false))
    }

    func testTheRailTheOpenDisplayAndIPadUseTheSystemBar() {
        XCTAssertFalse(CoverClosePlacement.inTitleRow(onSideRail: true, regularWidth: false, isPad: false), "iPhone Duo's rail")
        XCTAssertFalse(CoverClosePlacement.inTitleRow(onSideRail: true, regularWidth: true, isPad: false), "iPhone Duo open")
        XCTAssertFalse(CoverClosePlacement.inTitleRow(onSideRail: false, regularWidth: true, isPad: false), "a regular width")
        XCTAssertFalse(CoverClosePlacement.inTitleRow(onSideRail: false, regularWidth: false, isPad: true), "iPad")
    }

    func testItAgreesWithTheTabButtons() {
        for rail in [false, true] {
            for regular in [false, true] {
                for pad in [false, true] {
                    XCTAssertEqual(CoverClosePlacement.inTitleRow(onSideRail: rail, regularWidth: regular, isPad: pad),
                                   TabActionsPlacement.inTitleRow(onSideRail: rail, regularWidth: regular, isPad: pad))
                }
            }
        }
    }

    func testAFirstStepWithABarSitsWhereAPushedStepDoes() {
        XCTAssertEqual(CoverClosePlacement.firstStepTop(inTitleRow: true), DevicePagesLayout.firstStepTop)
        XCTAssertEqual(CoverClosePlacement.firstStepTop(inTitleRow: false), DevicePagesLayout.pushedStepTop)
    }
}
