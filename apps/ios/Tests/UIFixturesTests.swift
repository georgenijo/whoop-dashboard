#if DEBUG
import XCTest
@testable import Coach

/// The offline fixtures the UI tests launch with must keep decoding through the
/// real models; a payload change that breaks them should fail here, not as a
/// blank screen in a UI run.
final class UIFixturesTests: XCTestCase {
    private func decode<T: Decodable>(_ type: T.Type, _ path: String) throws -> T {
        let json = try XCTUnwrap(UIFixtures.body(for: path), "no fixture for \(path)")
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = APIDateDecoding.strategy()
        return try decoder.decode(T.self, from: Data(json.utf8))
    }

    func testDashboardFixtureDecodes() throws {
        let payload = try decode(DashboardPayload.self, "/api/ios/dashboard")
        XCTAssertEqual(payload.recoveryHero.score, 71)
        XCTAssertEqual(payload.recoveryTrend.count, 7)
    }

    func testActivityFixtureDecodes() throws {
        let payload = try decode(ActivityPayload.self, "/api/ios/activity")
        XCTAssertEqual(payload.weeks.count, 3)
        XCTAssertEqual(payload.runDistanceByWeek.count, 12)
        XCTAssertNil(payload.nextBefore)
    }

    func testCoachFixturesDecode() throws {
        let threads = try decode([ChatThread].self, "/api/threads")
        XCTAssertEqual(threads.first?.title, "Easy week plan")
        let detail = try decode(ChatThreadDetail.self, "/api/threads/1")
        XCTAssertEqual(detail.messages.count, 2)
        _ = try decode(PlansResponse.self, "/api/plans")
        _ = try decode(FeatureFlagList.self, "/api/feature-flags")
        let settings = try decode(InstructionSettings.self, "/api/settings")
        XCTAssertEqual(settings.distanceUnit, "mi")
    }

    func testUnknownRoutesAre404() {
        XCTAssertNil(UIFixtures.body(for: "/api/nope"))
    }
}
#endif
