import SwiftUI
import UIKit

/// The design system's geometry (`docs/design/coach-design-system.md`,
/// "Geometry"): every pane has exactly two text edges, and nothing crosses the
/// fold band.
///
/// | Pose | Size | Text edges |
/// |---|---|---|
/// | Inner, landscape | 952 × 670 | left page 32…431, fold band 455…495, right page 519…855, rail 867…952 |
/// | Inner, portrait | 662 × 941 | 36…626, two columns 36…319 and 343…626 |
/// | Outer (folded) | 458 × 667 | 24…362, then the rail |
///
/// All coordinates are in the measured container's space: the area beside the
/// system rail (867 pt wide in landscape, 386 folded), which is what
/// `measuresFold()` reports. Build one with `resolve`, or read the one
/// `measuresFold()` publishes in `\.paneGeometry`.
struct PaneGeometry: Equatable, Sendable {
    enum Pose: Equatable, Sendable {
        /// Inner display, held landscape: a vertical fold with a page each side.
        case landscape
        /// Inner display, held portrait: a horizontal fold with a page above and below.
        case portrait
        /// Outer display, or any compact width: one column.
        case folded
    }

    var pose: Pose
    var size: CGSize
    /// The fold band along the pose's axis: x extent in landscape, y extent in
    /// portrait. Nil when folded.
    var band: ClosedRange<CGFloat>?
    /// The page the text starts on: the left page in landscape, the whole
    /// text width in portrait and folded.
    var leftPage: ClosedRange<CGFloat>
    /// Landscape's right page.
    var rightPage: ClosedRange<CGFloat>?
    /// The type density the pane is set at (`Theme.Density`). A dense pane
    /// keeps every text edge and tightens the vertical rhythm to its smaller type.
    var density: Theme.Density = .standard
    /// Height of a system bar floating over the pane's bottom edge (an
    /// iPhone's tab bar), measured from the display's bottom. Zero beside
    /// iPhone Duo's rail and on iPad, where no bar covers the page's foot.
    var bottomBar: CGFloat = 0
    /// Whether the page starts under a phone's top bar, not at the display's
    /// top beside iPhone Duo's rail: a navigation bar (its glass buttons in a
    /// row of their own), or a tab's status bar once the tab has hidden its
    /// navigation bar and draws its buttons in the title's row. The bar's own
    /// height already clears the title, so the title sits closer under it.
    var underToolbar = false

    // MARK: Spec constants

    /// Leading text edge in landscape.
    static let landscapeLeading: CGFloat = 32
    /// Clearance between a page's text and the fold band.
    static let pageGap: CGFloat = 24
    /// Trailing inset of the right page in landscape. The container ends at
    /// 867, but the floating rail's glass starts at 880, so 12 pt here leaves
    /// 25 pt of air to the rail and a 336 pt right page (519…855).
    static let landscapeTrailing: CGFloat = 12
    static let portraitInset: CGFloat = 36
    static let foldedInset: CGFloat = 24
    /// Gap between the two text columns in portrait.
    static let columnGap: CGFloat = 24
    /// Width of the fold band when the display reports none (iPad, previews).
    static let assumedBand: CGFloat = 40
    /// The primary capsule sits this far above the pane bottom.
    static let capsuleBottomInset: CGFloat = 32
    /// The capsule (50), 14 pt, and its one link line (18): the slot every
    /// page reserves, so the capsule sits at the same height with or without a link.
    static let actionsHeight: CGFloat = 82

    /// Top of the capsule slot: the capsule, its 14 pt and its link line end
    /// 32 pt above the pane bottom, so a page's capsule sits at the same height
    /// with or without a link (y 556 of 670 in landscape). Under a bottom bar
    /// the slot ends 16 pt above the bar instead of beneath its glass.
    var capsuleTop: CGFloat {
        let inset = bottomBar > 0 ? bottomBar + Theme.Spacing.md : Self.capsuleBottomInset
        return size.height - inset - Self.actionsHeight
    }

    /// Top of the capsule under a landscape page's rows, which end at
    /// `rowsBottom`. A dense pane's smaller type leaves a short page well
    /// short of the pinned slot, and a capsule held down there left a hole in
    /// the middle of the page: it follows the rows instead, 32 pt under them
    /// on the 8 pt grid, and stops at the slot once the rows reach that far
    /// (they then scroll above it). Other panes keep the slot.
    func capsuleTop(underRowsEndingAt rowsBottom: CGFloat) -> CGFloat {
        guard isDenseLandscape, rowsBottom > 0 else { return capsuleTop }
        let following = ((rowsBottom + Theme.Spacing.xxl) / 8).rounded(.up) * 8
        return min(capsuleTop, following)
    }

    /// How far a pane-high ground and its axis labels are lifted so the
    /// labels sit clear above a bottom bar instead of under its glass. The
    /// labels' foot is normally 29 pt above the pane bottom; over a bar it
    /// rests 8 pt above the bar. The fill still bleeds under the bar.
    var groundLift: CGFloat {
        bottomBar > 0 ? max(0, bottomBar + Self.groundBarClearance - Self.groundLabelFoot) : 0
    }
    /// A ground's foot labels end this far above the pane's bottom with no bar.
    static let groundLabelFoot: CGFloat = 29
    /// A ground's foot labels end this far above a bar over the pane's foot.
    static let groundBarClearance: CGFloat = 8

    /// Room a folded page's scroll content keeps under its last line: the
    /// 32 pt every page keeps, plus the height of a bar floating over the
    /// pane's foot, so the last control scrolls clear of an iPhone's tab bar
    /// instead of resting under its glass.
    var scrollEndInset: CGFloat { Self.capsuleBottomInset + bottomBar }

    /// Where a folded page's first line starts. A page that draws its own
    /// title starts it at `titleTop(compact:)`: 20 pt down a compact display,
    /// 22 otherwise, and closer under a phone's navigation bar. Under a title
    /// the system bar draws (`pageTitle(_:)`), the page starts with a little
    /// air under that title.
    func foldedContentTop(drawsTitle: Bool = true) -> CGFloat {
        guard drawsTitle else { return Theme.Spacing.xxs }
        return titleTop(compact: size.height < 700)
    }

    /// The system bar's large title starts 16 pt from a compact display's
    /// edge and 20 pt from a regular one's (the bar's own layout margins).
    static let systemTitleInset: CGFloat = 16
    static let regularSystemTitleInset: CGFloat = 20

    /// A page under a title the system bar draws takes that title's own
    /// edges, so the page's first line starts where its title does: one
    /// column on a phone, and the inner display held portrait, whose bars run
    /// along the top too. Where the page draws the title (iPhone Duo's side
    /// rail) nothing moves.
    func underSystemTitle(_ systemDrawsTitle: Bool) -> PaneGeometry {
        guard systemDrawsTitle, pose != .landscape else { return self }
        let inset = pose == .folded ? Self.systemTitleInset : Self.regularSystemTitleInset
        var pane = self
        pane.leftPage = inset ... max(inset, size.width - inset)
        return pane
    }

    /// Where a page's first line starts in any pose: the folded rule
    /// (`foldedContentTop`), or on the inner display the title's own top, or a
    /// little air under a title the system bar draws.
    func contentTop(drawsTitle: Bool) -> CGFloat {
        if pose == .folded { return foldedContentTop(drawsTitle: drawsTitle) }
        return drawsTitle ? titleTop : Theme.Spacing.xxs
    }

    /// The fold band's top on the portrait page the spec was drawn for
    /// (662 × 941, with the page starting at the display's top edge).
    static let portraitSpecBandTop: CGFloat = 451

    /// Top of portrait's hero. A page that draws its title starts at the
    /// display's top and puts the hero at 206. Under a system bar the page
    /// starts lower and the fold band is that much nearer its top, so the
    /// hero keeps its distance above the band instead (the same place on the
    /// display), never closer than a date line under the page's first line.
    /// At 206 from a page that starts under the bar the rows after it began
    /// inside the fold band.
    func portraitHeroTop(drawsTitle: Bool) -> CGFloat {
        guard !drawsTitle, pose == .portrait, let band else { return Self.portraitHeroTop }
        let lifted = Self.portraitHeroTop - max(0, Self.portraitSpecBandTop - band.lowerBound)
        return max(contentTop(drawsTitle: false) + 56, lifted)
    }

    /// A right page's head ("No plans yet", the session's name) starts here in
    /// landscape, and its rows from `landscapeBodyTop`, level with the left
    /// page's rows.
    static let landscapeHeadTop: CGFloat = 162
    static let landscapeBodyTop: CGFloat = 232

    /// Resolves the pose and text edges for a container.
    /// - Parameters:
    ///   - fold: width, height and fold bands of the container.
    ///   - isRegular: whether the horizontal size class is regular. Compact is always `.folded`.
    static func resolve(fold: FoldGeometry, isRegular: Bool,
                        density: Theme.Density = Theme.TypeScale.shared.density) -> PaneGeometry {
        var pane = resolveEdges(fold: fold, isRegular: isRegular)
        pane.density = density
        return pane
    }

    private static func resolveEdges(fold: FoldGeometry, isRegular: Bool) -> PaneGeometry {
        let size = CGSize(width: fold.width, height: fold.height)
        guard isRegular else {
            return PaneGeometry(
                pose: .folded, size: size, band: nil,
                leftPage: foldedInset ... max(foldedInset, size.width - foldedInset), rightPage: nil)
        }
        let landscape: Bool
        if fold.hinge != nil { landscape = true }
        else if fold.band != nil { landscape = false }
        else { landscape = size.width >= size.height }

        if landscape {
            let band = fold.hinge ?? assumedBand.centered(in: size.width)
            let left = landscapeLeading ... max(landscapeLeading, band.lowerBound - pageGap)
            let right = (band.upperBound + pageGap) ... max(band.upperBound + pageGap, size.width - landscapeTrailing)
            return PaneGeometry(pose: .landscape, size: size, band: band, leftPage: left, rightPage: right)
        }
        let band = fold.band ?? assumedBand.centered(in: size.height)
        return PaneGeometry(
            pose: .portrait, size: size, band: band,
            leftPage: portraitInset ... max(portraitInset, size.width - portraitInset), rightPage: nil)
    }

    static func resolve(size: CGSize, hinge: ClosedRange<CGFloat>? = nil, band: ClosedRange<CGFloat>? = nil,
                        isRegular: Bool, density: Theme.Density = Theme.TypeScale.shared.density) -> PaneGeometry {
        resolve(fold: FoldGeometry(width: size.width, hinge: hinge, height: size.height, band: band),
                isRegular: isRegular, density: density)
    }

    // MARK: Derived edges

    /// The width of text in the pane's first column.
    var leftWidth: CGFloat { leftPage.upperBound - leftPage.lowerBound }
    var rightWidth: CGFloat? { rightPage.map { $0.upperBound - $0.lowerBound } }

    /// Portrait's two text columns, 24 apart across the text width.
    var columns: (leading: ClosedRange<CGFloat>, trailing: ClosedRange<CGFloat>)? {
        guard pose == .portrait else { return nil }
        let width = (leftWidth - Self.columnGap) / 2
        let first = leftPage.lowerBound ... leftPage.lowerBound + width
        let second = (first.upperBound + Self.columnGap) ... leftPage.upperBound
        return (first, second)
    }

    /// Portrait's lower page starts this far down (16 pt under the fold band).
    var lowerPageTop: CGFloat? {
        guard pose == .portrait, let band else { return nil }
        return band.upperBound + 16
    }

    /// Where the upper page ends in portrait: the top of the fold band.
    var upperPageBottom: CGFloat? { pose == .portrait ? band?.lowerBound : nil }

    // MARK: Portrait fold safety

    /// Nothing on portrait's upper page may reach below this: 10 pt above the
    /// fold band (441 on iPhone Duo). Without a reported band, 48% down the pane.
    var portraitUpperMaxY: CGFloat { (band?.lowerBound ?? size.height * 0.48) - 10 }

    /// Portrait's lower-page rows start here: 18 pt under the fold band (509 on
    /// iPhone Duo, never inside 451…491). Without a reported band, 52% down.
    var portraitLowerTopY: CGFloat { (band?.upperBound ?? size.height * 0.52) + 18 }

    /// Portrait hero figure size by the figure's length, so a short figure
    /// fills the upper page instead of leaving a void above the fold:
    /// 168 for up to 3 characters ("52%", "140"), 144 for 4–5 ("16.4",
    /// "5.20"), 124 for 6 and more ("10,412").
    func portraitHeroSize(characterCount: Int) -> CGFloat {
        switch characterCount {
        case ...3: return 168
        case 4 ... 5: return 144
        default: return 124
        }
    }

    /// The first text edge of the whole pane.
    var leadingEdge: CGFloat { leftPage.lowerBound }
    /// The last text edge of the whole pane.
    var trailingEdge: CGFloat { rightPage?.upperBound ?? leftPage.upperBound }

    /// Where a full-bleed shape (a `Landform`) must stop: the fold band in
    /// landscape, the pane's width otherwise.
    var bleedTrailing: CGFloat {
        pose == .landscape ? (band?.lowerBound ?? size.width) : size.width
    }

    // MARK: Today's vertical rhythm

    /// Top of the page title on the inner display.
    static let landscapeTitleTop: CGFloat = 28
    /// Top of the page title: 28 on the inner display, 22 folded, and 4 under
    /// a phone's navigation bar, where 22 more left a band of empty page
    /// between the bar's buttons and the title.
    var titleTop: CGFloat {
        guard pose == .folded else { return Self.landscapeTitleTop }
        return underToolbar ? Self.underToolbarTitleTop : 22
    }
    static let underToolbarTitleTop: CGFloat = 4

    /// The title's top on a folded first screen: no lower than 20 on a
    /// compact display (shorter than 700 pt), where every point is needed.
    func titleTop(compact: Bool) -> CGFloat { compact ? min(20, titleTop) : titleTop }

    /// How far under a page title's top the middle of its capitals sits: half
    /// the role's extra leading, then the font's room above a capital, then
    /// half a capital.
    static func titleCapCenter(_ dynamicTypeSize: DynamicTypeSize = .large) -> CGFloat {
        let role = Theme.TypeRole.pageTitle
        let font = role.uiFont(pointSize: role.scaledSize(dynamicTypeSize))
        return role.extraLeading(dynamicTypeSize) / 2 + font.ascender - font.capHeight / 2
    }

    /// Height of the buttons a tab draws in its title's row (`TabActionsPlacement`).
    static let titleRowActionsHeight: CGFloat = 44

    /// Top of the buttons a tab draws in its title's row: centred on the
    /// title's capitals, so the two read as one line.
    func titleRowActionsTop(_ dynamicTypeSize: DynamicTypeSize = .large) -> CGFloat {
        titleTop(compact: pose == .folded && size.height < 700) + Self.titleCapCenter(dynamicTypeSize)
            - Self.titleRowActionsHeight / 2
    }
    /// Top of the hero figure in landscape.
    static let landscapeHeroTop: CGFloat = 138
    /// Top of the hero in portrait.
    static let portraitHeroTop: CGFloat = 206
    /// First row of the right page starts at the hero figure's cap height.
    static let landscapeRowsTop: CGFloat = 152

    /// Top of the hero figure in landscape: 138, or, in a dense pane, where
    /// its digits' cap height is level with the capitals of the right page's
    /// first row label (about 131).
    var heroTop: CGFloat {
        guard isDenseLandscape else { return Self.landscapeHeroTop }
        return (rowsTop + Self.rowLabelCapInset(density) - Self.heroCapInset(size: heroFigureSize)).rounded()
    }

    /// How far under a hero figure's frame its digits' cap height starts. The
    /// frame is one em tall and the taller line is centered in it.
    static func heroCapInset(size: CGFloat) -> CGFloat {
        let font = Theme.TypeRole.heroFigure(size: size).uiFont(pointSize: size)
        return font.ascender - font.capHeight - (font.lineHeight - size) / 2
    }

    /// How far under a `MarginRow`'s top its label's capitals start. The
    /// figure and the label share a first baseline, set by whichever line
    /// reaches higher above it.
    static func rowLabelCapInset(_ density: Theme.Density) -> CGFloat {
        func line(_ role: Theme.TypeRole) -> (baseline: CGFloat, capHeight: CGFloat) {
            let size = role.designSize(density)
            let font = role.uiFont(pointSize: size)
            let target = ((role.lineHeight ?? size) * size / role.size).rounded()
            return (max(0, target - font.lineHeight) / 2 + font.ascender, font.capHeight)
        }
        let figure = line(.rowFigure), label = line(.rowLabel)
        return max(figure.baseline, label.baseline) - label.capHeight
    }

    /// First row of landscape's right page, beside the hero figure's cap
    /// height: 152, or 136 dense.
    var rowsTop: CGFloat { isDenseLandscape ? 136 : Self.landscapeRowsTop }
    /// Height of a page title with its date line: 41 + 1 + 22, or 36 + 1 + 19 dense.
    var titleBlockHeight: CGFloat { density == .dense ? 56 : 64 }
    /// Height of a page title with a `Lens` under it. The lens row is a 44 pt
    /// tap target that reaches 10 pt up into the title's line box.
    var lensBlockHeight: CGFloat { (density == .dense ? 36 : 41) + 1 + 44 - 10 }

    private var isDenseLandscape: Bool { density == .dense && pose == .landscape }

    /// Between a hero figure's frame and its caption. The frame is one em
    /// tall and the digits' baseline sits inside it, so the folded column
    /// needs less than the inner display's pages.
    var heroCaptionGap: CGFloat { pose == .folded ? Theme.Spacing.xxs : Theme.Spacing.xs }

    /// Hero figure point size: 140 landscape (120 dense), 168 portrait, 136
    /// folded, or 108 on the compact folded first screen (a display shorter
    /// than 700 pt).
    var heroFigureSize: CGFloat {
        switch pose {
        case .landscape: return density == .dense ? 120 : 140
        case .portrait: return 168
        case .folded: return size.height < 700 ? 108 : 136
        }
    }

    /// Width of a `MarginRow`'s figure column.
    var figureColumn: CGFloat { pose == .portrait ? 92 : 96 }
    /// Width of a `MarginRow`'s stacked day column (`.day("6", "Sun")`): 48
    /// in portrait, 52 otherwise. The date block is 38 wide, so the label
    /// starts 14 pt after it (10 in portrait).
    var dayFigureColumn: CGFloat { pose == .portrait ? 48 : 52 }
    /// Minimum `MarginRow` height: 58, or 56 on the compact folded first
    /// screen and in a dense pane, where a label and its note are 6 pt
    /// shorter: the row pitch stays on the 8 pt grid.
    var rowMinHeight: CGFloat {
        if density == .dense { return 56 }
        return (pose == .folded && size.height < 700) ? 56 : 58
    }
}

private extension CGFloat {
    /// A band of this width centered in `length`.
    func centered(in length: CGFloat) -> ClosedRange<CGFloat> {
        let lower = (length - self) / 2
        return lower ... lower + self
    }
}

// MARK: - Reading the pane

extension PaneGeometry {
    /// Beside iPhone Duo's rail, a top inset shorter than a navigation bar is
    /// the band an inline bar reserves after its items have moved to the rail.
    static let emptyBarMaximumInset: CGFloat = 40
    /// A phone's top inset at least this tall holds a navigation bar under
    /// the status bar (a status bar alone is at most 62 pt).
    static let toolbarMinimumInset: CGFloat = 80

    /// How much of a top safe-area inset a page keeps clear. Under a status bar
    /// or a real navigation bar, all of it. Beside iPhone Duo's rail the status
    /// bar is on the rail and the bar is empty, so the page starts at the top of
    /// the display: without this, a tab with toolbar items sat 23 pt lower than
    /// one without. Only the rail reclaims it: an iPad's 24 pt status bar is kept.
    static func keptTopInset(_ safeAreaTop: CGFloat, besideRail: Bool) -> CGFloat {
        besideRail && safeAreaTop < emptyBarMaximumInset ? 0 : safeAreaTop
    }

    /// How far the page dims toward the canvas behind a floating tab bar in
    /// Dark Mode (`ChromeScrim`): enough for its white 10 pt labels to pass
    /// 4.5:1 over a ground's fill.
    static let chromeScrimOpacity: Double = 0.6
    /// The same beside iPhone Duo's rail, which carries glyphs only (3:1), so
    /// the ground keeps most of its colour there.
    static let railScrimOpacity: Double = 0.35
    /// A floating tab bar's distance from the display's side and bottom edges.
    static let floatingBarMargin: CGFloat = 21
    /// How far the dim behind a floating bar spreads past the bar's outline.
    static let chromeScrimSoftness: CGFloat = 6
    /// The length of the rail's fade, centred on the rail's leading edge.
    static let railScrimFade: CGFloat = 48

    /// The footprint of a floating tab bar that holds `bottomBar` of a
    /// display's bottom edge: as far from the bottom as from the sides.
    static func floatingBarFrame(in size: CGSize, bottomBar: CGFloat) -> CGRect {
        let margin = min(floatingBarMargin, bottomBar / 2)
        return CGRect(x: margin, y: size.height - bottomBar,
                      width: max(0, size.width - 2 * margin), height: bottomBar - margin)
    }

    /// The rail fade's stops: a smoothstep from clear to `railScrimOpacity`,
    /// so neither end of the fade shows as an edge.
    static let railScrimStops: [(location: Double, opacity: Double)] = (0...8).map {
        let t = Double($0) / 8
        return (t, t * t * (3 - 2 * t) * railScrimOpacity)
    }

    /// The bar a bottom safe-area inset holds, if any: a floating tab bar is
    /// taller than a home indicator's inset (`ChatLayoutRules.bottomBarMinimumInset`).
    static func bottomBar(_ safeAreaBottom: CGFloat) -> CGFloat {
        safeAreaBottom >= ChatLayoutRules.bottomBarMinimumInset ? safeAreaBottom : 0
    }
}

/// Measures the pane a page is drawn in and hands it to `content`: from under
/// the status bar (or from the display's top edge beside iPhone Duo's rail,
/// see `keptTopInset`) down to the display's bottom edge, with the fold in its
/// coordinates. Every page of the design system starts from one of these, so
/// their titles and text edges agree.
struct PaneReader<Content: View>: View {
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// Whether the page draws tab buttons in its title's row (`TabActionsPlacement`).
    /// Reading the `Bool` instead of the `AnyView` prevents spurious invalidations.
    @Environment(\.hasTitleRowActions) private var hasTitleRowActions
    @ViewBuilder var content: (PaneGeometry) -> Content

    var body: some View {
        // The outer reader only reads the top inset; a reader that ignores the
        // safe area reports none.
        GeometryReader { safeArea in
            let insets = safeArea.safeAreaInsets
            let besideRail = ChatLayoutRules.hasSideRail(
                insets: insets, regularWidth: sizeClass == .regular,
                isPad: UIDevice.current.userInterfaceIdiom == .pad)
            let reclaimsTop = PaneGeometry.keptTopInset(insets.top, besideRail: besideRail) == 0
            GeometryReader { viewport in
                let fold = FoldGeometry.measure(viewport)
                // A tab that hid its bar for the title's row starts under the
                // status bar, where its buttons would have been: its title
                // takes the bar's place, at the same top as under a bar.
                let measured = pane(fold: fold, bottomBar: PaneGeometry.bottomBar(insets.bottom),
                                    underToolbar: hasTitleRowActions || (!reclaimsTop && !besideRail
                                        && insets.top >= PaneGeometry.toolbarMinimumInset))
                content(measured)
                    .environment(\.foldGeometry, fold)
                    .overlay(alignment: .topTrailing) {
                        if hasTitleRowActions {
                            TitleRowActionsOverlay(measured: measured, dynamicTypeSize: dynamicTypeSize)
                        }
                    }
            }
            .ignoresSafeArea(.container, edges: reclaimsTop ? [.top, .bottom] : .bottom)
            .overlay {
                ChromeScrim(bottomBar: PaneGeometry.bottomBar(insets.bottom),
                            rail: besideRail && sizeClass != .regular ? insets.trailing : 0)
            }
        }
    }
}

private struct TitleRowActionsOverlay: View {
    let measured: PaneGeometry
    let dynamicTypeSize: DynamicTypeSize
    @Environment(\.titleRowActions) private var titleRowActions

    var body: some View {
        if let titleRowActions {
            titleRowActions
                .padding(.top, measured.titleRowActionsTop(dynamicTypeSize))
                .padding(.trailing, measured.size.width - measured.leftPage.upperBound)
        }
    }
}

/// Keeps the system's glass legible over a ground in Dark Mode. A ground's
/// fill is light and runs under the tab bar and iPhone Duo's rail, whose
/// glyphs are white there: white on the green is 2.3:1. The page never gets a
/// band of colour beneath its controls: the dim is the bar's own footprint,
/// soft at the outline, so it reads as the glass's tint and the ground keeps
/// its colour beside and below the bar. Beside the rail, whose groups the
/// page cannot place, the ground eases a third of the way toward the canvas
/// over a long fade. Light Mode needs none: its glyphs are dark on the fill.
private struct ChromeScrim: View {
    @Environment(\.colorScheme) private var colorScheme
    /// Height of a bar over the display's bottom edge, or 0.
    let bottomBar: CGFloat
    /// Width of a rail over the display's trailing edge, or 0.
    let rail: CGFloat

    var body: some View {
        if colorScheme == .dark, bottomBar > 0 || rail > 0 {
            GeometryReader { display in
                if bottomBar > 0 {
                    let bar = PaneGeometry.floatingBarFrame(in: display.size, bottomBar: bottomBar)
                    let pad = PaneGeometry.chromeScrimSoftness * 3
                    Capsule()
                        .fill(Theme.Palette.canvas.opacity(PaneGeometry.chromeScrimOpacity))
                        .frame(width: bar.width, height: bar.height)
                        .blur(radius: PaneGeometry.chromeScrimSoftness)
                        .padding(pad)
                        .drawingGroup()
                        .offset(x: bar.minX - pad, y: bar.minY - pad)
                }
                if rail > 0 {
                    let fade = PaneGeometry.railScrimFade
                    LinearGradient(
                        stops: PaneGeometry.railScrimStops.map {
                            .init(color: Theme.Palette.canvas.opacity($0.opacity),
                                  location: $0.location * fade / (rail + fade / 2))
                        },
                        startPoint: .leading, endPoint: .trailing)
                        .frame(width: rail + fade / 2, height: display.size.height)
                        .offset(x: display.size.width - rail - fade / 2)
                }
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

private extension PaneReader {
    func pane(fold: FoldGeometry, bottomBar: CGFloat, underToolbar: Bool) -> PaneGeometry {
        var pane = PaneGeometry.resolve(fold: fold, isRegular: sizeClass == .regular)
        pane.bottomBar = bottomBar
        pane.underToolbar = underToolbar && bottomBar > 0
        return pane
    }
}

/// Hands a pushed page the pane it draws in under `pageTitle(_:)`: the
/// measured pane, with one column's text edges moved to the system title's
/// where the system bar draws the title.
struct TitledPane<Content: View>: View {
    let pane: PaneGeometry
    @ViewBuilder var content: (PaneGeometry) -> Content
    @Environment(\.drawsPageTitle) private var drawsPageTitle

    var body: some View {
        content(pane.underSystemTitle(!drawsPageTitle))
    }
}

/// The accessibility-size page of the inner display: nothing is pinned and
/// the ground is left out. Landscape keeps its two pages, each scrolling on
/// its own, so the right page is not left empty beside one long column;
/// portrait is one scroll.
struct FlowingPane<Leading: View, Trailing: View>: View {
    let pane: PaneGeometry
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing

    var body: some View {
        if pane.pose == .landscape, let right = pane.rightPage {
            HStack(alignment: .top, spacing: 0) {
                page(width: pane.leftWidth) { leading }
                    .padding(.leading, pane.leftPage.lowerBound)
                page(width: right.upperBound - right.lowerBound) { trailing }
                    .padding(.leading, right.lowerBound - pane.leftPage.upperBound)
            }
            .frame(width: pane.size.width, height: pane.size.height, alignment: .topLeading)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.xl) {
                    leading
                    trailing
                }
                .padding(.leading, pane.leftPage.lowerBound)
                .padding(.trailing, pane.size.width - pane.leftPage.upperBound)
                .padding(.top, pane.titleTop)
                .padding(.bottom, pane.scrollEndInset)
                .frame(width: pane.size.width, alignment: .topLeading)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private func page<Page: View>(width: CGFloat, @ViewBuilder _ content: () -> Page) -> some View {
        ScrollView {
            content()
                .padding(.top, pane.titleTop)
                .padding(.bottom, PaneGeometry.capsuleBottomInset)
                .frame(width: width, alignment: .topLeading)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(width: width)
    }
}

private struct PaneGeometryKey: EnvironmentKey {
    static let defaultValue: PaneGeometry? = nil
}

extension EnvironmentValues {
    /// The pane geometry of the nearest `measuresFold()` container.
    var paneGeometry: PaneGeometry? {
        get { self[PaneGeometryKey.self] }
        set { self[PaneGeometryKey.self] = newValue }
    }
}
