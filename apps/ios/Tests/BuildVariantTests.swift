import XCTest
@testable import Coach

final class BuildVariantTests: XCTestCase {
    func testCoachKeepsServerFlagValue() {
        XCTAssertFalse(BuildVariant.effectiveFlag("MULTI_DEVICE", serverValue: false, isLab: false))
        XCTAssertTrue(BuildVariant.effectiveFlag("MULTI_DEVICE", serverValue: true, isLab: false))
    }

    func testLabForcesMultiDeviceOn() {
        XCTAssertTrue(BuildVariant.effectiveFlag("MULTI_DEVICE", serverValue: false, isLab: true))
    }

    func testLabLeavesOtherFlagsAlone() {
        XCTAssertFalse(BuildVariant.effectiveFlag("SOME_OTHER_FLAG", serverValue: false, isLab: true))
        XCTAssertTrue(BuildVariant.effectiveFlag("SOME_OTHER_FLAG", serverValue: true, isLab: true))
    }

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
