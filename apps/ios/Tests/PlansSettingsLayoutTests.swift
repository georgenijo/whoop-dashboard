import XCTest
@testable import Coach

/// The vertical rhythm and column splits of Plans, a plan's detail and Settings
/// on the three poses, checked as numbers rather than renders.
final class PlansSettingsLayoutTests: XCTestCase {
    private let portrait = PaneGeometry.resolve(size: CGSize(width: 662, height: 941), band: 451 ... 491, isRegular: true)
    private let folded = PaneGeometry.resolve(size: CGSize(width: 386, height: 667), isRegular: false)

    private func plan(days: String) throws -> WorkoutPlan {
        let json = """
        {"id":1,"title":"Plan","tag":"strength","description":null,"created_by":"coach","is_active":true,
         "plan":{"days":[\(days)],"why":null},"recovery_context":null,
         "created_at":"2026-11-02T08:00:00.000Z","updated_at":"2026-11-09T08:00:00.000Z"}
        """
        return try JSONDecoder().decode(WorkoutPlan.self, from: Data(json.utf8))
    }

    private func day(_ name: String, _ intensity: String) -> String {
        """
        {"name":"\(name)","focus":null,"intensity":"\(intensity)","exercises":[]}
        """
    }

    // MARK: Plans

    func testSavedPlansStartAtTheSentencesCapHeightWithNoHeadReserved() {
        XCTAssertEqual(PlansLayout.landscapeRightTop(hasPlans: true), PaneGeometry.landscapeRowsTop)
        XCTAssertLessThan(PlansLayout.landscapeRightTop(hasPlans: true), PaneGeometry.landscapeHeadTop)
    }

    func testEmptyHeadIsLiftedLevelWithTheSentence() {
        XCTAssertEqual(PlansLayout.landscapeRightTop(hasPlans: false), PaneGeometry.landscapeHeadTop - 34)
        XCTAssertLessThan(PlansLayout.landscapeRightTop(hasPlans: false), PlansLayout.landscapeRightTop(hasPlans: true))
    }

    func testPortraitBuildOnSplitBalancesTheColumns() {
        let three = PlansLayout.buildOnSplit(["a", "b", "c"])
        XCTAssertEqual(three.leading, ["a", "b"])
        XCTAssertEqual(three.trailing, ["c"])
        let one = PlansLayout.buildOnSplit(["a"])
        XCTAssertEqual(one.leading, ["a"])
        XCTAssertTrue(one.trailing.isEmpty)
        XCTAssertTrue(PlansLayout.buildOnSplit([String]()).leading.isEmpty)
    }

    func testPortraitCapsuleSitsInTodaysSlotBelowTheFold() throws {
        let top = PlansLayout.portraitActionsTop(portrait)
        XCTAssertEqual(top, 507 + 2.5 * 58 + 22)
        XCTAssertGreaterThan(top, try XCTUnwrap(portrait.lowerPageTop))
        XCTAssertLessThan(top + PaneGeometry.actionsHeight, portrait.size.height - PaneGeometry.capsuleBottomInset)
    }

    func testPortraitSentenceIsLargerAndCenteredInTheUpperPage() throws {
        XCTAssertEqual(PlansLayout.sentence(.portrait).size, 64)
        XCTAssertGreaterThan(PlansLayout.sentence(.portrait).size, PlansLayout.sentence(.landscape).size)
        XCTAssertEqual(PlansLayout.sentence(.landscape).size, 56)
        XCTAssertEqual(PlansLayout.sentence(.folded).size, 48)
        // Under the title and ending above the fold band, with room to spare.
        let region = PlansLayout.portraitHeroRegion(portrait)
        XCTAssertEqual(region, 451 - 40 - (28 + 64))
        XCTAssertLessThan(portrait.titleTop + 64 + region, try XCTUnwrap(portrait.upperPageBottom))
    }

    func testFoldedFirstScreenTriesTwoRowsOfEvidenceThenOne() {
        XCTAssertEqual(PlansLayout.foldedBuildOnCounts(available: 3), [2, 1])
        XCTAssertEqual(PlansLayout.foldedBuildOnCounts(available: 2), [2, 1])
        XCTAssertEqual(PlansLayout.foldedBuildOnCounts(available: 1), [1])
        XCTAssertEqual(PlansLayout.foldedBuildOnCounts(available: 0), [0], "the head alone")
        // With no recovery reading there is no ground: the column has the
        // page down to its foot, not down to a ridge that is not drawn.
        let duo = PaneGeometry.resolve(size: CGSize(width: 466, height: 678), isRegular: false)
        XCTAssertEqual(PlansLayout.foldedWindow(duo, hasGround: false), 678 - PlansLayout.foldedRidgeClearance)
        XCTAssertEqual(PlansLayout.foldedWindow(duo, hasGround: true),
                       LandformShape.Layout.ridgeTop(duo) - PlansLayout.foldedRidgeClearance)
        var barred = PaneGeometry.resolve(size: CGSize(width: 402, height: 874), isRegular: false)
        barred.bottomBar = 83
        XCTAssertEqual(PlansLayout.foldedWindow(barred, hasGround: false), 874 - 83 - PlansLayout.foldedRidgeClearance)
        // The column ends a full step above the lifted ridge of a phone with a tab bar.
        var phone = PaneGeometry.resolve(size: CGSize(width: 402, height: 874), isRegular: false)
        let bare = LandformShape.Layout.ridgeTop(phone)
        phone.bottomBar = PaneGeometry.bottomBar(83)
        XCTAssertEqual(LandformShape.Layout.ridgeTop(phone), bare - phone.groundLift)
        XCTAssertGreaterThanOrEqual(PlansLayout.foldedRidgeClearance, 16)
    }

    // MARK: Plan detail

    func testDetailLandscapeHeadSitsAboveTheOldSlotAndLevelWithWhy() {
        XCTAssertEqual(PlansLayout.detailLandscapeHeadTop, 116)
        XCTAssertLessThan(PlansLayout.detailLandscapeHeadTop, PaneGeometry.landscapeHeadTop)
        XCTAssertEqual(PlansLayout.detailLandscapeSessionGap, 32)
    }

    func testExercisesSplitOnlyWhenThereAreMoreThanTwo() {
        XCTAssertEqual(PlansLayout.exerciseSplit([1, 2]).leading, [1, 2])
        XCTAssertTrue(PlansLayout.exerciseSplit([1, 2]).trailing.isEmpty)
        XCTAssertEqual(PlansLayout.exerciseSplit([1, 2, 3]).leading, [1, 2])
        XCTAssertEqual(PlansLayout.exerciseSplit([1, 2, 3]).trailing, [3])
        let four = PlansLayout.exerciseSplit([1, 2, 3, 4])
        XCTAssertEqual(four.leading, [1, 2])
        XCTAssertEqual(four.trailing, [3, 4])
        let five = PlansLayout.exerciseSplit([1, 2, 3, 4, 5])
        XCTAssertEqual(five.leading.count, 3)
        XCTAssertEqual(five.trailing.count, 2)
        XCTAssertTrue(PlansLayout.exerciseSplit([Int]()).leading.isEmpty)
    }

    func testSessionSpacingFillsThePageWithinBounds() {
        for count in 1...10 {
            let spacing = PlansLayout.sessionSpacing(count: count, pane: portrait)
            XCTAssertGreaterThanOrEqual(spacing, 8)
            XCTAssertLessThanOrEqual(spacing, 28)
        }
        XCTAssertEqual(PlansLayout.sessionSpacing(count: 4, pane: portrait), 28)
        XCTAssertEqual(PlansLayout.sessionSpacing(count: 10, pane: portrait), 8)
        XCTAssertEqual(PlansLayout.sessionSpacing(count: 0, pane: portrait), 0)
    }

    func testDetailCapsuleIsBottomAlignedAndKeepsAboveGround() {
        // Without ground it is 32 pt above the bottom, as the spec has it.
        let bare = PlansLayout.detailActionsTop(portrait, hasGround: false)
        XCTAssertEqual(bare + PaneGeometry.actionsHeight, portrait.size.height - PaneGeometry.capsuleBottomInset)
        // With ground it rises to clear the ridge, never below the pinned slot.
        let grounded = PlansLayout.detailActionsTop(portrait, hasGround: true)
        XCTAssertLessThan(grounded, bare)
        XCTAssertLessThanOrEqual(grounded + PaneGeometry.actionsHeight, portrait.size.height - PlansLayout.groundBand)
        // The folded pane pins the same way.
        XCTAssertEqual(folded.capsuleTop + PaneGeometry.actionsHeight, folded.size.height - PaneGeometry.capsuleBottomInset)
    }

    func testEffortGroundIsThePlansOwnWeek() throws {
        let lifting = try plan(days: [day("A", "hard"), day("B", "moderate"), day("C", "reduced"), day("D", "rest")].joined(separator: ","))
        let built = try XCTUnwrap(PlanEffort.build(plan: lifting))
        XCTAssertEqual(built.values, [3, 2, 1, 0])
        XCTAssertEqual(built.caption, "Effort, day by day")
    }

    func testNoEffortGroundWithoutEnoughOrVaryingDays() throws {
        let short = try plan(days: [day("A", "hard"), day("B", "rest")].joined(separator: ","))
        XCTAssertNil(PlanEffort.build(plan: short))
        let flat = try plan(days: [day("A", "hard"), day("B", "hard"), day("C", "hard")].joined(separator: ","))
        XCTAssertNil(PlanEffort.build(plan: flat))
    }

    // MARK: Settings

    func testPortraitSettingsLowerPageStartsBelowTheFoldBand() throws {
        let band = try XCTUnwrap(portrait.band)
        let top = SettingsContent.lowerPageTop(portrait)
        XCTAssertEqual(top, 511)
        XCTAssertGreaterThan(top, band.upperBound)
        // The fold band is 451…491: nothing starts inside it.
        XCTAssertFalse(band.contains(top))
    }

    func testSettingsLowerPageUsesTheAssumedBandWhenTheDisplayReportsNone() {
        let bare = PaneGeometry.resolve(size: CGSize(width: 662, height: 941), isRegular: true)
        XCTAssertEqual(bare.pose, .portrait)
        // The assumed 40 pt band is centered in 941: 450.5…490.5.
        XCTAssertEqual(SettingsContent.lowerPageTop(bare), 510.5)
    }
}
