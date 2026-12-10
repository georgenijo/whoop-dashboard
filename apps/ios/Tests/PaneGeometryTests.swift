import XCTest
@testable import Coach

final class PaneGeometryTests: XCTestCase {
    /// The spec's geometry table, measured as `measuresFold()` sees it.
    private let landscape = PaneGeometry.resolve(size: CGSize(width: 867, height: 670), hinge: 455 ... 495, isRegular: true)
    private let portrait = PaneGeometry.resolve(size: CGSize(width: 662, height: 941), band: 451 ... 491, isRegular: true)
    private let folded = PaneGeometry.resolve(size: CGSize(width: 386, height: 667), isRegular: false)

    func testLandscapeTextEdges() {
        XCTAssertEqual(landscape.pose, .landscape)
        XCTAssertEqual(landscape.leftPage, 32 ... 431)
        XCTAssertEqual(landscape.rightPage, 519 ... 855)
        XCTAssertEqual(landscape.band, 455 ... 495)
        XCTAssertEqual(landscape.leftWidth, 399)
        XCTAssertEqual(landscape.rightWidth, 336)
    }

    func testNothingCrossesTheFoldInLandscape() {
        let band = landscape.band!
        XCTAssertLessThan(landscape.leftPage.upperBound, band.lowerBound)
        XCTAssertGreaterThan(landscape.rightPage!.lowerBound, band.upperBound)
        XCTAssertEqual(landscape.bleedTrailing, 455, "a landform stops at the fold band")
        XCTAssertEqual(landscape.leadingEdge, 32)
        XCTAssertEqual(landscape.trailingEdge, 855)
    }

    func testRightPageEndsTwelvePointsShortOfTheContainer() {
        XCTAssertEqual(PaneGeometry.landscapeTrailing, 12)
        XCTAssertEqual(landscape.size.width - landscape.trailingEdge, 12)
        // The floating rail's glass starts at 880 in this container's space.
        XCTAssertEqual(880 - landscape.trailingEdge, 25, "25 pt of air to the rail")
        XCTAssertEqual(landscape.rightPage!.lowerBound - landscape.band!.upperBound, PaneGeometry.pageGap,
                       "the fold side keeps its 24 pt gap")
    }

    func testPortraitFoldSafetyEdges() {
        XCTAssertEqual(portrait.portraitUpperMaxY, 441, "10 pt above the fold band")
        XCTAssertEqual(portrait.portraitLowerTopY, 509, "18 pt under the fold band")
        XCTAssertLessThan(portrait.portraitUpperMaxY, portrait.band!.lowerBound)
        XCTAssertGreaterThan(portrait.portraitLowerTopY, portrait.band!.upperBound)
    }

    func testPortraitFoldSafetyEdgesWithoutAReportedBand() {
        // A folded pane has no band; the edges fall back to 48% and 52% of the height.
        let pane = PaneGeometry(pose: .portrait, size: CGSize(width: 600, height: 1000), band: nil,
                                leftPage: 36 ... 564, rightPage: nil)
        XCTAssertEqual(pane.portraitUpperMaxY, 470)
        XCTAssertEqual(pane.portraitLowerTopY, 538)
    }

    func testPortraitHeroSizeFollowsTheFigureLength() {
        XCTAssertEqual(portrait.portraitHeroSize(characterCount: 0), 168)
        XCTAssertEqual(portrait.portraitHeroSize(characterCount: "52%".count), 168)
        XCTAssertEqual(portrait.portraitHeroSize(characterCount: "140".count), 168)
        XCTAssertEqual(portrait.portraitHeroSize(characterCount: "16.4".count), 144)
        XCTAssertEqual(portrait.portraitHeroSize(characterCount: "31.9".count), 144)
        XCTAssertEqual(portrait.portraitHeroSize(characterCount: "8,000".count), 144)
        XCTAssertEqual(portrait.portraitHeroSize(characterCount: "10,412".count), 124)
        XCTAssertEqual(portrait.portraitHeroSize(characterCount: 12), 124)
    }

    func testPortraitTextEdgesAndColumns() throws {
        XCTAssertEqual(portrait.pose, .portrait)
        XCTAssertEqual(portrait.leftPage, 36 ... 626)
        let columns = try XCTUnwrap(portrait.columns)
        XCTAssertEqual(columns.leading, 36 ... 319)
        XCTAssertEqual(columns.trailing, 343 ... 626)
        XCTAssertEqual(portrait.lowerPageTop, 507, "16 pt under the fold band")
        XCTAssertEqual(portrait.upperPageBottom, 451)
        XCTAssertEqual(portrait.bleedTrailing, 662, "no vertical fold: the landform runs the full width")
    }

    func testFoldedTextEdges() {
        XCTAssertEqual(folded.pose, .folded)
        XCTAssertEqual(folded.leftPage, 24 ... 362)
        XCTAssertNil(folded.rightPage)
        XCTAssertNil(folded.band)
        XCTAssertNil(folded.columns)
    }

    func testPoseFollowsTheFoldTheDisplayReports() {
        // A vertical fold always means landscape; a horizontal one means portrait.
        XCTAssertEqual(PaneGeometry.resolve(size: CGSize(width: 662, height: 941), hinge: 300 ... 340, isRegular: true).pose, .landscape)
        XCTAssertEqual(PaneGeometry.resolve(size: CGSize(width: 867, height: 670), band: 300 ... 340, isRegular: true).pose, .portrait)
    }

    func testNoFoldReportedFallsBackToAnAssumedBandAtTheCentre() {
        let wide = PaneGeometry.resolve(size: CGSize(width: 1000, height: 700), isRegular: true)
        XCTAssertEqual(wide.pose, .landscape)
        XCTAssertEqual(wide.band, 480 ... 520)
        XCTAssertEqual(wide.leftPage, 32 ... 456)
        XCTAssertEqual(wide.rightPage, 544 ... 988)
        let tall = PaneGeometry.resolve(size: CGSize(width: 700, height: 1000), isRegular: true)
        XCTAssertEqual(tall.pose, .portrait)
        XCTAssertEqual(tall.band, 480 ... 520)
    }

    func testCompactWidthIsAlwaysFolded() {
        let phone = PaneGeometry.resolve(size: CGSize(width: 402, height: 874), hinge: nil, isRegular: false)
        XCTAssertEqual(phone.pose, .folded)
        XCTAssertEqual(phone.leftPage, 24 ... 378)
        XCTAssertEqual(phone.heroFigureSize, 136, "a tall phone isn't the compact first screen")
    }

    func testHeroFigureSizesFollowThePose() {
        XCTAssertEqual(landscape.heroFigureSize, 140)
        XCTAssertEqual(portrait.heroFigureSize, 168)
        XCTAssertEqual(folded.heroFigureSize, 108, "the outer display's first screen is compact")
    }

    func testRowMetricsFollowThePose() {
        XCTAssertEqual(landscape.figureColumn, 96)
        XCTAssertEqual(portrait.figureColumn, 92)
        XCTAssertEqual(folded.figureColumn, 96)
        XCTAssertEqual(landscape.dayFigureColumn, 52)
        XCTAssertEqual(portrait.dayFigureColumn, 48)
        XCTAssertEqual(folded.dayFigureColumn, 52)
        XCTAssertEqual(landscape.rowMinHeight, 58)
        XCTAssertEqual(folded.rowMinHeight, 56)
        XCTAssertEqual([landscape.titleTop, portrait.titleTop, folded.titleTop], [28, 28, 22])
    }

    /// A phone's page starts under its navigation bar, which already clears
    /// the title; the Duo's folded page starts at the display's top beside
    /// the rail and keeps 22.
    func testTitleSitsCloserUnderAPhoneToolbar() {
        var phone = PaneGeometry.resolve(size: CGSize(width: 402, height: 762), isRegular: false)
        phone.bottomBar = 83
        phone.underToolbar = true
        XCTAssertEqual(phone.titleTop, PaneGeometry.underToolbarTitleTop)
        XCTAssertLessThan(phone.titleTop, folded.titleTop)
        XCTAssertEqual(phone.titleTop(compact: true), PaneGeometry.underToolbarTitleTop,
                       "a compact display never pushes the title back down to 20")
        XCTAssertEqual(folded.titleTop(compact: true), 20)
        XCTAssertEqual(folded.titleTop(compact: false), 22)
    }

    // MARK: A phone tab's buttons sit in the title's row

    func testTabButtonsGoInTheTitleRowOnlyOnAPhonesTopBar() {
        XCTAssertTrue(TabActionsPlacement.inTitleRow(onSideRail: false, regularWidth: false, isPad: false),
                      "a phone: the bar would hold nothing but the buttons")
        XCTAssertFalse(TabActionsPlacement.inTitleRow(onSideRail: true, regularWidth: false, isPad: false),
                       "iPhone Duo folded: the buttons go to the side rail")
        XCTAssertFalse(TabActionsPlacement.inTitleRow(onSideRail: false, regularWidth: true, isPad: false),
                       "the open inner display keeps its bar")
        XCTAssertFalse(TabActionsPlacement.inTitleRow(onSideRail: false, regularWidth: false, isPad: true))
    }

    func testTitleRowButtonsAreCentredOnTheTitlesCapitals() {
        var phone = PaneGeometry.resolve(size: CGSize(width: 402, height: 812), isRegular: false)
        phone.bottomBar = 83
        phone.underToolbar = true
        let center = PaneGeometry.titleCapCenter(.large)
        XCTAssertGreaterThan(center, 15)
        XCTAssertLessThan(center, 26, "the middle of a 34 pt title's capitals, under its top")
        let top = phone.titleRowActionsTop(.large)
        XCTAssertEqual(top + PaneGeometry.titleRowActionsHeight / 2, phone.titleTop + center, accuracy: 0.01)
        XCTAssertGreaterThanOrEqual(top, 0, "the buttons start under the status bar, not over it")
        XCTAssertGreaterThan(PaneGeometry.titleCapCenter(.accessibility5), center,
                             "a larger title moves the buttons down with its capitals")
    }

    // MARK: The Coach list sits on the hinge

    func testCoachListSitsOnTheHingeWhenThereIsOne() throws {
        let metrics = try XCTUnwrap(CoachSidebarLayout.Metrics(container: 867, hinge: 455 ... 495))
        XCTAssertEqual(metrics.defaultWidth, 495, "the conversation starts where the fold ends")
        XCTAssertEqual(metrics.range.upperBound, 495, "a wider sidebar would lay its rows across the crease")
    }
}
