import XCTest
@testable import Coach

/// The model button's mark and the sheet's folding of older versions.
final class ModelLogoTests: XCTestCase {
    private func option(_ label: String, _ id: String, _ provider: CoachModelProvider) -> CoachModelOption {
        CoachModelOption(id: id, label: label, detail: nil, provider: provider)
    }

    func testMarksFollowTheMakerNotTheProvider() {
        XCTAssertEqual(ModelLogo(option("Claude Opus 5.5", "anthropic:claude-opus-5-5", .anthropic)), .claude)
        XCTAssertEqual(ModelLogo(option("Claude Opus 5.5", "cursor:claude-opus-5-5", .cursor)), .claude)
        XCTAssertEqual(ModelLogo(option("Gemini 4 Neon", "cursor:gemini-4-neon", .cursor)), .antigravity)
        XCTAssertEqual(ModelLogo(option("GPT-6.2 Sol", "cursor:gpt-6.2-sol", .cursor)), .openAI)
        XCTAssertEqual(ModelLogo(option("Grok 4.7", "cursor:grok-4-7", .cursor)), .grok)
        XCTAssertEqual(ModelLogo(option("Composer 2.5", "cursor:composer-2-5", .cursor)), .cursor)
        XCTAssertEqual(ModelLogo(option("Auto", "cursor:auto", .cursor)), .cursor)
    }

    func testAModelWithNoKnownMakerKeepsItsName() {
        XCTAssertNil(ModelLogo(option("Muse Spark 1.2", "cursor:muse-spark-1-2", .cursor)))
    }

    func testEveryMarkIsInTheAssetCatalog() {
        for logo in ModelLogo.allCases {
            XCTAssertNotNil(UIImage(named: logo.rawValue, in: Bundle(for: CoachModelStore.self), with: nil),
                            "\(logo.rawValue) is missing from Assets.xcassets")
        }
    }

    func testFamilyIsTheNameWithoutItsVersion() {
        XCTAssertEqual(ModelFamilies.family("Claude Opus 4.8"), "Claude Opus")
        XCTAssertEqual(ModelFamilies.family("Gemini 4 Neon"), "Gemini Neon")
        XCTAssertEqual(ModelFamilies.family("GPT-6.2 Sol"), "Sol")
        XCTAssertEqual(ModelFamilies.family("Auto"), "Auto")
    }

    func testOlderVersionsFoldButTheSelectedOneStays() {
        let catalog = [
            option("Claude Fable 5.2", "anthropic:claude-fable-5-2", .anthropic),
            option("Claude Opus 5.5", "anthropic:claude-opus-5-5", .anthropic),
            option("Claude Fable 5.1", "anthropic:claude-fable-5-1", .anthropic),
            option("Claude Opus 4.8", "anthropic:claude-opus-4-8", .anthropic),
        ]
        let split = ModelFamilies.split(catalog, selected: "anthropic:claude-opus-4-8")

        XCTAssertEqual(split.latest.map(\.id),
                       ["anthropic:claude-fable-5-2", "anthropic:claude-opus-5-5", "anthropic:claude-opus-4-8"])
        XCTAssertEqual(split.older.map(\.id), ["anthropic:claude-fable-5-1"])
    }
}
