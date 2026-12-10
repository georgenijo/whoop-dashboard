import XCTest
@testable import Coach

final class BuildVariantTests: XCTestCase {
    func testSettingsLabelOnlyInLab() {
        XCTAssertNil(BuildVariant.label(build: "42", isLab: false))
        XCTAssertEqual(BuildVariant.label(build: "42", isLab: true), "Coach Lab · build 42")
    }

    func testLabSkipsRemotePush() {
        XCTAssertTrue(BuildVariant.registersForRemoteNotifications(isLab: false))
        XCTAssertFalse(BuildVariant.registersForRemoteNotifications(isLab: true))
    }

    func testCoachTestTargetIsNotLab() {
        XCTAssertFalse(BuildVariant.isLab)
    }
}
