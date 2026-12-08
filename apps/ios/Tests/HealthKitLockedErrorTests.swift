import HealthKit
import XCTest
@testable import Coach

final class HealthKitLockedErrorTests: XCTestCase {
    func testLockedDeviceErrorIsRecognised() {
        XCTAssertTrue(HealthKitService.isLockedDeviceError(HKError(.errorDatabaseInaccessible)))
    }

    func testOtherErrorsStillCount() {
        XCTAssertFalse(HealthKitService.isLockedDeviceError(HKError(.errorAuthorizationDenied)))
        XCTAssertFalse(HealthKitService.isLockedDeviceError(URLError(.timedOut)))
    }
}
