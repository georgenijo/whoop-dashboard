import XCTest
@testable import Coach

final class FeatureFlagsTests: XCTestCase {
    private let payload = #"""
    {"flags":[
      {"key":"TRAINING_LOAD","label":"Training load","description":"The /load page.","group":"page",
       "enabled":true,"source":"override","env_default":false,"override":true},
      {"key":"WEEKLY_REVIEW","label":"Weekly review","description":"The /weekly page.","group":"page",
       "enabled":false,"source":"env","env_default":false,"override":null},
      {"key":"SLEEP_PLAN","label":"Sleep plan","description":"Tonight's card.","group":"card",
       "enabled":true,"source":"env","env_default":true,"override":null}
    ]}
    """#

    private func flags() throws -> [FeatureFlag] {
        try JSONDecoder().decode(FeatureFlagList.self, from: Data(payload.utf8)).flags
    }

    func testDecodesServerPayload() throws {
        let list = try flags()
        XCTAssertEqual(list.map(\.key), ["TRAINING_LOAD", "WEEKLY_REVIEW", "SLEEP_PLAN"])
        XCTAssertTrue(list[0].isOverride)
        XCTAssertEqual(list[0].override, true)
        XCTAssertFalse(list[0].envDefault)
        XCTAssertFalse(list[1].isOverride)
        XCTAssertNil(list[1].override)
    }

    func testUpdateEncodesServerOverrideValues() throws {
        func encoded(_ o: FeatureFlagOverride) throws -> [String: String] {
            let data = try JSONEncoder().encode(FeatureFlagUpdate(key: "TRAINING_LOAD", override: o))
            return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: String])
        }
        XCTAssertEqual(try encoded(.on), ["key": "TRAINING_LOAD", "override": "on"])
        XCTAssertEqual(try encoded(.off)["override"], "off")
        XCTAssertEqual(try encoded(.reset)["override"], "default")
    }

    func testGroupsPagesFirstAndDropsEmptyGroups() throws {
        let groups = FeatureFlagsPresentation.groups(try flags())
        XCTAssertEqual(groups.map(\.title), ["Pages", "Cards and tools"])
        XCTAssertEqual(groups[0].flags.map(\.key), ["TRAINING_LOAD", "WEEKLY_REVIEW"])
        let pagesOnly = FeatureFlagsPresentation.groups(Array(try flags().prefix(2)))
        XCTAssertEqual(pagesOnly.map(\.title), ["Pages"])
    }

    func testSourceLabelAndSummary() throws {
        let list = try flags()
        XCTAssertEqual(FeatureFlagsPresentation.sourceLabel(list[0]), "Override · default off")
        XCTAssertEqual(FeatureFlagsPresentation.sourceLabel(list[1]), "Env default")
        XCTAssertEqual(FeatureFlagsPresentation.summary(list), "2 of 3 on · 1 override")
        XCTAssertEqual(FeatureFlagsPresentation.summary(Array(list.dropFirst())), "1 of 2 on · 0 overrides")
    }

    func testReplacingSwapsOnlyTheMatchingFlag() throws {
        let list = try flags()
        let reset = try JSONDecoder().decode(FeatureFlag.self, from: Data(#"""
        {"key":"TRAINING_LOAD","label":"Training load","description":"The /load page.","group":"page",
         "enabled":false,"source":"env","env_default":false,"override":null}
        """#.utf8))
        let updated = FeatureFlagsPresentation.replacing(list, with: reset)
        XCTAssertEqual(updated[0], reset)
        XCTAssertEqual(Array(updated.dropFirst()), Array(list.dropFirst()))
    }

    func testOnly404And403MeanNotAdmin() {
        XCTAssertTrue(FeatureFlagsPresentation.isNotAdmin(APIError.serverError(404)))
        XCTAssertTrue(FeatureFlagsPresentation.isNotAdmin(APIError.serverError(403)))
        XCTAssertFalse(FeatureFlagsPresentation.isNotAdmin(APIError.serverError(500)))
        XCTAssertFalse(FeatureFlagsPresentation.isNotAdmin(APIError.unauthorized))
        XCTAssertFalse(FeatureFlagsPresentation.isNotAdmin(APIError.badResponse))
    }

    func testReloadIsDroppedWhenAWriteOverlapsIt() {
        XCTAssertTrue(FeatureFlagsPresentation.shouldApplyReload(startedAt: 2, current: 2, writeInFlight: false))
        XCTAssertFalse(FeatureFlagsPresentation.shouldApplyReload(startedAt: 2, current: 3, writeInFlight: false))
        XCTAssertFalse(FeatureFlagsPresentation.shouldApplyReload(startedAt: 2, current: 2, writeInFlight: true))
    }
}
