import SwiftUI
import XCTest
@testable import Coach

/// The palette's contrast and elevation ladder, and the type density of a
/// short regular-width window (iPhone Duo's inner display).
final class ThemeTests: XCTestCase {
    // MARK: Palette

    private func resolved(_ color: Color, _ style: UIUserInterfaceStyle) -> (r: Double, g: Double, b: Double, a: Double) {
        let ui = UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: style))
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        return (Double(r), Double(g), Double(b), Double(a))
    }

    /// WCAG relative luminance of `color` drawn over `backdrop`.
    private func luminance(_ color: Color, over backdrop: Color, _ style: UIUserInterfaceStyle) -> Double {
        let top = resolved(color, style)
        let under = resolved(backdrop, style)
        func channel(_ value: Double) -> Double {
            value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        func blend(_ a: Double, _ b: Double) -> Double { a * top.a + b * (1 - top.a) }
        return 0.2126 * channel(blend(top.r, under.r)) + 0.7152 * channel(blend(top.g, under.g))
            + 0.0722 * channel(blend(top.b, under.b))
    }

    private func contrast(_ color: Color, on backdrop: Color, _ style: UIUserInterfaceStyle) -> Double {
        let a = luminance(color, over: backdrop, style)
        let b = luminance(backdrop, over: backdrop, style)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    func testDarkCanvasIsSoftGrayNotBlack() {
        let canvas = resolved(Theme.Palette.canvas, .dark)
        for channel in [canvas.r, canvas.g, canvas.b] {
            XCTAssertGreaterThan(channel, 0.08, "pure black was the complaint")
            XCTAssertLessThan(channel, 0.13, "still a dark page")
        }
        XCTAssertEqual(resolved(Theme.Palette.canvas, .light).r, 1, accuracy: 0.001, "light mode keeps its white page")
    }

    func testDarkSurfacesClimbOneLadder() {
        let ladder = [Theme.Palette.canvas, Theme.Palette.plate, Theme.Palette.ground, Theme.Palette.raised]
        let levels = ladder.map { luminance($0, over: $0, .dark) }
        XCTAssertEqual(levels, levels.sorted(), "canvas < plate < ground < raised")
        XCTAssertEqual(Set(levels).count, levels.count, "each step is its own gray")
    }

    func testBodyTextMeetsAAOnEverySurface() {
        for style in [UIUserInterfaceStyle.light, .dark] {
            for surface in [Theme.Palette.canvas, Theme.Palette.plate, Theme.Palette.ground, Theme.Palette.raised] {
                XCTAssertGreaterThanOrEqual(contrast(Theme.Palette.ink, on: surface, style), 7, "ink, style \(style.rawValue)")
                XCTAssertGreaterThanOrEqual(contrast(Theme.Palette.ink2, on: surface, style), 4.5, "ink2, style \(style.rawValue)")
            }
            XCTAssertGreaterThanOrEqual(contrast(Theme.Palette.buttonInk, on: Theme.Palette.button, style), 7)
            XCTAssertGreaterThanOrEqual(contrast(Theme.Palette.runText, on: Theme.Palette.canvas, style), 4.5)
        }
    }

    func testMarksAndSeparatorsStayVisibleButQuiet() {
        for style in [UIUserInterfaceStyle.light, .dark] {
            // A meaningful graphic (a dotted average line) needs 3:1.
            XCTAssertGreaterThanOrEqual(contrast(Theme.Palette.ink3, on: Theme.Palette.canvas, style), 3)
            // A hairline is decoration: visible, and quieter than a data mark.
            let separator = contrast(Theme.Palette.separator, on: Theme.Palette.ground, style)
            XCTAssertGreaterThan(separator, 1.15)
            XCTAssertLessThan(separator, contrast(Theme.Palette.ink3, on: Theme.Palette.ground, style))
        }
    }

    // MARK: Density

    func testOnlyAShortRegularWindowIsDense() {
        let resolve = Theme.Density.resolve
        XCTAssertEqual(resolve(true, CGSize(width: 951, height: 669)), .dense, "iPhone Duo, open")
        XCTAssertEqual(resolve(false, CGSize(width: 466, height: 678)), .standard, "iPhone Duo, folded")
        XCTAssertEqual(resolve(false, CGSize(width: 402, height: 874)), .standard, "an iPhone")
        XCTAssertEqual(resolve(true, CGSize(width: 1133, height: 744)), .standard, "the smallest iPad, landscape")
        XCTAssertEqual(resolve(true, CGSize(width: 669, height: 951)), .standard, "the inner display held upright")
        XCTAssertEqual(resolve(true, .zero), .standard, "not measured yet")
    }

    func testDenseSizesStepDownAndKeepTheFloor() {
        let dense = Theme.Density.dense
        XCTAssertEqual(dense.size(34), 30)
        XCTAssertEqual(dense.size(28), 25)
        XCTAssertEqual(dense.size(22), 19)
        XCTAssertEqual(dense.size(17), 15)
        XCTAssertEqual(dense.size(15), 13)
        XCTAssertEqual(dense.size(13), 12, "never under the 12 pt floor")
        XCTAssertEqual(dense.size(11.5), 11.5, "a size already under the floor is kept, not shrunk again")
        XCTAssertEqual(Theme.Density.standard.size(17), 17)
        let sizes: [CGFloat] = [13, 15, 17, 22, 28, 34]
        XCTAssertEqual(sizes.map(dense.size), sizes.map(dense.size).sorted(), "the hierarchy holds")
    }

    func testTypeRolesFollowDensityAndDynamicType() {
        let label = Theme.TypeRole.rowLabel
        XCTAssertEqual(label.scaledSize(.large, density: .standard), 17)
        XCTAssertEqual(label.scaledSize(.large, density: .dense), 15)
        XCTAssertGreaterThan(label.scaledSize(.accessibility2, density: .dense), label.scaledSize(.large, density: .dense),
                             "Dynamic Type still scales dense type")
        // A hero figure's size comes from the pane, which is already dense.
        XCTAssertEqual(Theme.TypeRole.heroFigure(size: 120).scaledSize(.large, density: .dense), 120)
    }

    func testLegacyStylesDropTheirLiftWhenDense() {
        XCTAssertEqual(Theme.FontStyle.readable(15, density: .standard), 17)
        XCTAssertEqual(Theme.FontStyle.readable(15, density: .dense), 15, "the same size its type role has")
        XCTAssertEqual(Theme.FontStyle.readable(9, density: .dense), Theme.FontStyle.minimumSize)
        XCTAssertEqual(Theme.FontStyle.readable(64, density: .dense), 56)
    }

    // MARK: Pane

    private let open = CGSize(width: 867, height: 669)
    private let hinge: ClosedRange<CGFloat> = 455 ... 495

    func testDensePaneKeepsItsEdgesAndTightensItsRhythm() {
        let standard = PaneGeometry.resolve(size: open, hinge: hinge, isRegular: true, density: .standard)
        let dense = PaneGeometry.resolve(size: open, hinge: hinge, isRegular: true, density: .dense)
        XCTAssertEqual(dense.leftPage, standard.leftPage)
        XCTAssertEqual(dense.rightPage, standard.rightPage)
        XCTAssertEqual(dense.band, standard.band)

        XCTAssertEqual(standard.heroFigureSize, 140)
        XCTAssertEqual(dense.heroFigureSize, 120)
        XCTAssertEqual(standard.heroTop, PaneGeometry.landscapeHeroTop)
        XCTAssertEqual(standard.rowsTop, PaneGeometry.landscapeRowsTop)
        // 40 pt of air between the title block and the figure, against 46 at phone sizes.
        XCTAssertEqual(dense.heroTop - (dense.titleTop + dense.titleBlockHeight),
                       standard.heroTop - (standard.titleTop + standard.titleBlockHeight) - 6, accuracy: 0.001)
        XCTAssertLessThan(dense.rowsTop, standard.rowsTop)
        XCTAssertEqual(dense.rowMinHeight, 56, "the row pitch stays on the 8 pt grid")
        XCTAssertEqual(dense.rowsTop.truncatingRemainder(dividingBy: 8), 0)
        XCTAssertEqual(standard.rowMinHeight, 58)
        XCTAssertEqual(standard.titleBlockHeight, 64)
        XCTAssertEqual(standard.lensBlockHeight, 76)
    }

    func testFoldedPaneIsNeverDense() {
        let folded = PaneGeometry.resolve(size: CGSize(width: 386, height: 667), isRegular: false, density: .standard)
        XCTAssertEqual(folded.heroFigureSize, 108)
        XCTAssertEqual(folded.rowMinHeight, 56)
    }

    func testTopInsetIsKeptUnderAStatusBarAndReclaimedOnlyBesideTheRail() {
        XCTAssertEqual(PaneGeometry.keptTopInset(106, besideRail: false), 106, "an iPhone: status bar and navigation bar")
        XCTAssertEqual(PaneGeometry.keptTopInset(74, besideRail: false), 74, "an iPad under a navigation bar")
        XCTAssertEqual(PaneGeometry.keptTopInset(24, besideRail: false), 24, "an iPad's status bar alone is kept")
        XCTAssertEqual(PaneGeometry.keptTopInset(23, besideRail: true), 0, "iPhone Duo: an empty bar beside the rail")
        XCTAssertEqual(PaneGeometry.keptTopInset(56, besideRail: true), 56, "a real bar beside the rail is kept")
        XCTAssertEqual(PaneGeometry.keptTopInset(0, besideRail: true), 0)
    }

    func testADenseGroundStandsTallerInTheRoomItsTypeGaveBack() {
        let standard = PaneGeometry.resolve(size: open, hinge: hinge, isRegular: true, density: .standard)
        let dense = PaneGeometry.resolve(size: open, hinge: hinge, isRegular: true, density: .dense)
        let tall = LandformShape.Layout.pane(dense, frame: open)
        XCTAssertGreaterThan(tall.band, LandformShape.Layout.pane(standard, frame: open).band)
        // Still under a two-line caption with air to spare.
        let captionBottom = dense.heroTop + dense.heroFigureSize + dense.heroCaptionGap + 2 * 20
        XCTAssertGreaterThanOrEqual(LandformShape.Layout.ridgeTop(dense) - captionBottom, 64)
    }

    func testADenseCapsuleFollowsShortRowsAndStopsAtItsSlot() {
        let standard = PaneGeometry.resolve(size: open, hinge: hinge, isRegular: true, density: .standard)
        let dense = PaneGeometry.resolve(size: open, hinge: hinge, isRegular: true, density: .dense)
        XCTAssertEqual(standard.capsuleTop(underRowsEndingAt: 300), standard.capsuleTop, "other panes keep the slot")
        XCTAssertEqual(dense.capsuleTop(underRowsEndingAt: 0), dense.capsuleTop, "not measured yet")
        XCTAssertEqual(dense.capsuleTop(underRowsEndingAt: 440), 472, "32 pt under the rows, on the grid")
        XCTAssertEqual(dense.capsuleTop(underRowsEndingAt: 444), 480)
        XCTAssertEqual(dense.capsuleTop(underRowsEndingAt: 600), dense.capsuleTop, "long rows scroll above the slot")
    }

    func testAGroundAndItsLabelsLiftClearOfABottomBar() {
        var phone = PaneGeometry.resolve(size: CGSize(width: 402, height: 768), isRegular: false, density: .standard)
        let bare = LandformShape.Layout.pane(phone, frame: phone.size)
        XCTAssertEqual(bare.labelLift, 0)
        XCTAssertEqual(PaneGeometry.bottomBar(34), 0, "a home indicator is not a bar")
        XCTAssertEqual(PaneGeometry.bottomBar(43), 0, "iPhone Duo's outer display, bars on the rail")
        phone.bottomBar = PaneGeometry.bottomBar(83)
        let lifted = LandformShape.Layout.pane(phone, frame: phone.size)
        // The labels' foot, 29 pt above the bottom unlifted, rests 8 pt above the bar.
        XCTAssertEqual(29 + lifted.labelLift, 83 + 8)
        XCTAssertEqual(lifted.band - bare.band, lifted.labelLift, "the ground rises with its labels")
        XCTAssertEqual(lifted.floor - bare.floor, lifted.labelLift)
    }

    func testTheFoldedLogRestsOnTheLastWholeRow() {
        XCTAssertEqual(WholeRows.restHeight(rowBottoms: [250, 306, 420, 476], available: 450), 420)
        XCTAssertEqual(WholeRows.restHeight(rowBottoms: [250, 306], available: 306), 306)
        XCTAssertEqual(WholeRows.restHeight(rowBottoms: [], available: 450), 450, "nothing measured yet")
        XCTAssertEqual(WholeRows.restHeight(rowBottoms: [500], available: 450), 450, "one row taller than the window")
    }

    // MARK: Figures

    func testAHeroFigureThatFitsKeepsItsSize() {
        XCTAssertEqual(PaneGeometry.fittedHeroSize(figure: "71", unit: "%", size: 136, width: 354), 136)
        XCTAssertEqual(PaneGeometry.fittedHeroSize(figure: "5.2", unit: "mi", size: 136, width: 354), 136)
    }

    func testALongHeroFigureStepsDownUntilItsUnitIsOnThePage() {
        let width: CGFloat = 354   // a 402 pt phone's text column
        let size = PaneGeometry.fittedHeroSize(figure: "16.15", unit: "mi", size: 136, width: width)
        XCTAssertLessThan(size, 136)
        XCTAssertGreaterThanOrEqual(size, (136 * 0.6).rounded())
        XCTAssertLessThanOrEqual(PaneGeometry.heroWidth(figure: "16.15", unit: "mi", size: size), width)
        // No smaller than it has to be: one point larger would not fit.
        XCTAssertGreaterThan(PaneGeometry.heroWidth(figure: "16.15", unit: "mi", size: size + 1), width)
    }

    func testARowFigureKeepsAGutterBeforeTheLabel() {
        XCTAssertEqual(MarginRow.figureGutter, Theme.Spacing.xs)
    }

    func testPlansRightPageFollowsThePaneRhythm() {
        let dense = PaneGeometry.resolve(size: open, hinge: hinge, isRegular: true, density: .dense)
        XCTAssertEqual(PlansLayout.landscapeRightTop(hasPlans: true, pane: dense), dense.rowsTop)
        // The head's capitals sit level with the sentence's.
        let head = PlansLayout.landscapeRightTop(hasPlans: false, pane: dense)
        XCTAssertEqual(head + PlansLayout.headCapInset(.dense), PlansLayout.landscapeSentenceCapTop(dense), accuracy: 0.5)
        let standard = PaneGeometry.resolve(size: open, hinge: hinge, isRegular: true, density: .standard)
        XCTAssertEqual(PlansLayout.landscapeRightTop(hasPlans: false, pane: standard), 128)
        XCTAssertEqual(PlansLayout.sentence(.landscape, density: .dense).size, 48)
        XCTAssertEqual(PlansLayout.sentence(.landscape).size, 56)
    }
}
