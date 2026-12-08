import SwiftUI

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
    /// with or without a link (y 556 of 670 in landscape).
    var capsuleTop: CGFloat { size.height - Self.capsuleBottomInset - Self.actionsHeight }

    /// A right page's head ("No plans yet", the session's name) starts here in
    /// landscape, and its rows from `landscapeBodyTop`, level with the left
    /// page's rows.
    static let landscapeHeadTop: CGFloat = 162
    static let landscapeBodyTop: CGFloat = 232

    /// Resolves the pose and text edges for a container.
    /// - Parameters:
    ///   - fold: width, height and fold bands of the container.
    ///   - isRegular: whether the horizontal size class is regular. Compact is always `.folded`.
    static func resolve(fold: FoldGeometry, isRegular: Bool) -> PaneGeometry {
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
                        isRegular: Bool) -> PaneGeometry {
        resolve(fold: FoldGeometry(width: size.width, hinge: hinge, height: size.height, band: band), isRegular: isRegular)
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

    /// Top of the page title.
    var titleTop: CGFloat { pose == .folded ? 22 : 28 }
    /// Top of the hero figure in landscape.
    static let landscapeHeroTop: CGFloat = 138
    /// Top of the hero in portrait.
    static let portraitHeroTop: CGFloat = 206
    /// First row of the right page starts at the hero figure's cap height.
    static let landscapeRowsTop: CGFloat = 152

    /// Hero figure point size: 140 landscape, 168 portrait, 136 folded, or 108
    /// on the compact folded first screen (a display shorter than 700 pt).
    var heroFigureSize: CGFloat {
        switch pose {
        case .landscape: return 140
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
    /// Minimum `MarginRow` height; 56 on the compact folded first screen.
    var rowMinHeight: CGFloat { (pose == .folded && size.height < 700) ? 56 : 58 }
}

private extension CGFloat {
    /// A band of this width centered in `length`.
    func centered(in length: CGFloat) -> ClosedRange<CGFloat> {
        let lower = (length - self) / 2
        return lower ... lower + self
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
