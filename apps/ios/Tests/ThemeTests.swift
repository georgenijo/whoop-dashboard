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

    func testWhiteReadsOnThePasteButtonFill() {
        // The system draws the Paste button's label in white.
        for style in [UIUserInterfaceStyle.light, .dark] {
            XCTAssertGreaterThanOrEqual(contrast(.white, on: Theme.Palette.pasteFill, style), 4.5, "style \(style.rawValue)")
        }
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
        let ladder = [Theme.Palette.canvas, Theme.Palette.plate, SheetSurface.color, Theme.Palette.ground, Theme.Palette.raised]
        let levels = ladder.map { luminance($0, over: $0, .dark) }
        XCTAssertEqual(levels, levels.sorted(), "canvas < plate < sheet < ground < raised")
        XCTAssertEqual(Set(levels).count, levels.count, "each step is its own gray")
    }

    func testBodyTextMeetsAAOnEverySurface() {
        for style in [UIUserInterfaceStyle.light, .dark] {
            for surface in [Theme.Palette.canvas, Theme.Palette.plate, SheetSurface.color, Theme.Palette.ground, Theme.Palette.raised] {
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

    func testARangesHuesReadAsMarksOnEverythingTheyAreDrawnOn() {
        for style in [UIUserInterfaceStyle.light, .dark] {
            for hue in [Theme.Palette.rangeSleep, Theme.Palette.rangeStrain] {
                // The mark beside a reading is on the canvas; a ridge's line and its dot are on the neutrals.
                for surface in [Theme.Palette.canvas, Theme.Palette.ground, Theme.Palette.groundNear, Theme.Palette.groundFar] {
                    XCTAssertGreaterThanOrEqual(contrast(hue, on: surface, style), 3, "style \(style.rawValue)")
                }
            }
        }
    }

    func testIncreaseContrastStrengthensTextMarksAndGround() {
        func contrast(_ color: Color, on backdrop: Color, _ traits: UITraitCollection) -> Double {
            func rgba(_ color: Color) -> (Double, Double, Double, Double) {
                var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
                UIColor(color).resolvedColor(with: traits).getRed(&r, green: &g, blue: &b, alpha: &a)
                return (Double(r), Double(g), Double(b), Double(a))
            }
            func channel(_ value: Double) -> Double {
                value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
            }
            let top = rgba(color), under = rgba(backdrop)
            func luminance(_ c: (Double, Double, Double, Double), alpha: Double) -> Double {
                0.2126 * channel(c.0 * alpha + under.0 * (1 - alpha)) + 0.7152 * channel(c.1 * alpha + under.1 * (1 - alpha))
                    + 0.0722 * channel(c.2 * alpha + under.2 * (1 - alpha))
            }
            let a = luminance(top, alpha: top.3), b = luminance(under, alpha: 1)
            return (max(a, b) + 0.05) / (min(a, b) + 0.05)
        }
        for style in [UIUserInterfaceStyle.light, .dark] {
            let normal = UITraitCollection(userInterfaceStyle: style)
            let high = normal.modifyingTraits { $0.accessibilityContrast = .high }
            for token in [Theme.Palette.ink2, Theme.Palette.ink3, Theme.Palette.separator, Theme.Palette.ground] {
                XCTAssertGreaterThan(contrast(token, on: Theme.Palette.canvas, high),
                                     contrast(token, on: Theme.Palette.canvas, normal), "style \(style.rawValue)")
            }
            XCTAssertGreaterThanOrEqual(contrast(Theme.Palette.ink2, on: Theme.Palette.ground, high), 7)
        }
    }

    func testWhiteChromeGlyphsReadOverAScrimmedFillInDarkMode() {
        // A ground's fill under the tab bar or the rail, dimmed toward the canvas.
        let canvas = resolved(Theme.Palette.canvas, .dark)
        let k = PaneGeometry.chromeScrimOpacity
        func channel(_ value: Double) -> Double {
            value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        for fill in [Theme.Palette.stateHigh, Theme.Palette.stateModerate, Theme.Palette.stateLow, Theme.Palette.run] {
            let c = resolved(fill, .dark)
            let dimmed = 0.2126 * channel(c.r * (1 - k) + canvas.r * k) + 0.7152 * channel(c.g * (1 - k) + canvas.g * k)
                + 0.0722 * channel(c.b * (1 - k) + canvas.b * k)
            XCTAssertGreaterThanOrEqual(1.05 / (dimmed + 0.05), 4.5)
            let bare = 0.2126 * channel(c.r) + 0.7152 * channel(c.g) + 0.0722 * channel(c.b)
            XCTAssertLessThan(1.05 / (bare + 0.05), 4.5 + (fill == Theme.Palette.run ? 1 : 0), "the fill alone is too light for white glyphs")
        }
    }

    func testTheDimBehindAFloatingBarIsTheBarsFootprintNotABand() {
        // An iPhone 18 Pro: 402 x 874 with an 83 pt bottom inset.
        let bar = PaneGeometry.floatingBarFrame(in: CGSize(width: 402, height: 874), bottomBar: 83)
        XCTAssertEqual(bar, CGRect(x: 21, y: 791, width: 360, height: 62))
        XCTAssertGreaterThan(bar.minX, PaneGeometry.chromeScrimSoftness, "the ground keeps its colour beside the bar")
        XCTAssertLessThan(bar.maxY + PaneGeometry.chromeScrimSoftness, 874, "and below it")
    }

    func testTheRailFadeIsEasedAndLeavesTheGroundMostOfItsColour() {
        let stops = PaneGeometry.railScrimStops
        XCTAssertEqual(stops.first?.opacity, 0)
        XCTAssertEqual(stops.last?.opacity ?? 0, PaneGeometry.railScrimOpacity, accuracy: 0.0001)
        XCTAssertEqual(stops.map(\.opacity), stops.map(\.opacity).sorted())
        // Eased at both ends: the first and last steps are the smallest.
        let steps = zip(stops.dropFirst(), stops).map { $0.opacity - $1.opacity }
        XCTAssertLessThan(steps.first ?? 1, steps[steps.count / 2])
        XCTAssertLessThan(steps.last ?? 1, steps[steps.count / 2])
        XCTAssertGreaterThanOrEqual(PaneGeometry.railScrimFade, 48)
        // The rail carries glyphs only: white on the dimmed fill passes 3:1.
        let canvas = resolved(Theme.Palette.canvas, .dark)
        let k = PaneGeometry.railScrimOpacity
        func channel(_ value: Double) -> Double {
            value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        let c = resolved(Theme.Palette.stateHigh, .dark)
        let dimmed = 0.2126 * channel(c.r * (1 - k) + canvas.r * k) + 0.7152 * channel(c.g * (1 - k) + canvas.g * k)
            + 0.0722 * channel(c.b * (1 - k) + canvas.b * k)
        XCTAssertGreaterThanOrEqual(1.05 / (dimmed + 0.05), 3)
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
        // Across the fold, the figure's cap height is level with the first row label's capitals.
        XCTAssertEqual(dense.heroTop + PaneGeometry.heroCapInset(size: dense.heroFigureSize),
                       dense.rowsTop + PaneGeometry.rowLabelCapInset(.dense), accuracy: 0.5)
        XCTAssertLessThan(dense.heroTop, standard.heroTop)
        XCTAssertGreaterThanOrEqual(dense.heroTop - (dense.titleTop + dense.titleBlockHeight), 32, "air under the title block")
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
        // A pinned capsule's slot ends above the bar too, not beneath its glass.
        XCTAssertEqual(phone.capsuleTop + PaneGeometry.actionsHeight, phone.size.height - 83 - 16)
    }

    func testTheFoldedLogRestsOnTheLastWholeRow() {
        XCTAssertEqual(WholeRows.restHeight(rowBottoms: [250, 306, 420, 476], available: 450, rowPitch: 56), 420)
        XCTAssertEqual(WholeRows.restHeight(rowBottoms: [250, 306], available: 306, rowPitch: 56), 306)
        XCTAssertEqual(WholeRows.restHeight(rowBottoms: [], available: 450, rowPitch: 56), 450, "nothing measured yet")
        XCTAssertEqual(WholeRows.restHeight(rowBottoms: [500], available: 450, rowPitch: 56), 450, "one row taller than the window")
    }

    func testTheFoldedLogNeverGivesUpMoreThanOneRow() {
        // A phone with a tab bar: one row, a week's heading, then a row that
        // does not fit. Resting on the first row left 165 pt empty.
        XCTAssertEqual(WholeRows.restHeight(rowBottoms: [362, 520, 600], available: 640, rowPitch: 58), 600)
        XCTAssertEqual(WholeRows.restHeight(rowBottoms: [362, 520, 700], available: 640, rowPitch: 58), 640,
                       "the heading is too far up: the window keeps its height and fades")
        XCTAssertEqual(WholeRows.restHeight(rowBottoms: [362, 600, 700], available: 640, rowPitch: 58), 600,
                       "a heading's bottom is a resting place")
        XCTAssertTrue(WholeRows.cutsContent(rowBottoms: [362, 520, 700], height: 640, available: 640))
        XCTAssertFalse(WholeRows.cutsContent(rowBottoms: [362, 600, 700], height: 600, available: 640))
        XCTAssertFalse(WholeRows.cutsContent(rowBottoms: [362, 640], height: 640, available: 640))
        XCTAssertFalse(WholeRows.cutsContent(rowBottoms: [362], height: 640, available: 640), "nothing below the window")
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
