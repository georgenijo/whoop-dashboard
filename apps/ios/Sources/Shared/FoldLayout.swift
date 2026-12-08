import SwiftUI

// MARK: - iPhone Duo / wide-layout support
//
// The app has one information hierarchy at every size. On a compact width
// (any iPhone, and iPhone Duo's outer display) each screen is a single
// column. On a regular width (iPhone Duo's inner display) the same content
// splits into two columns, and the split is placed on the hinge: the inner
// display reports the fold as a `.division` reserved region, and the gutter
// between columns is sized to exactly that region so no card, chart, or line
// of text runs across the crease.
//
// Inactive regions are included on purpose. The fold region is only *active*
// while the device is partly folded; laying out around it in every pose keeps
// the layout identical as people open and fold the device, instead of
// re-flowing content mid-gesture (HIG: "Avoid extreme layout changes as
// people fold the device").

/// Where the hinge sits within the measured scroll container, in that
/// container's own coordinate space.
struct FoldGeometry: Equatable, Sendable {
    var width: CGFloat = 0
    /// Horizontal extent of the fold (including the system's interactive
    /// margins), or nil when the display has no vertical fold.
    var hinge: ClosedRange<CGFloat>?
    var height: CGFloat = 0
    /// Vertical extent of a horizontal fold band (the inner display held in
    /// portrait), or nil when there is none.
    var band: ClosedRange<CGFloat>?

    static let none = FoldGeometry()

    /// The vertical fold among `regions` (frames in the container's own
    /// coordinates) that crosses a container `width` wide, in the container's
    /// coordinates once it is at rest.
    ///
    /// The fold is a fact of the window, but the regions are reported in the
    /// container's space, so a container that is displaced sideways (a pushed
    /// screen sliding in or out, a back swipe) sees the fold move the other
    /// way. `originX` is the container's x in the window; adding it back puts
    /// the fold where it sits when the container rests at the window's leading
    /// edge, whatever the displacement, so nothing reflows mid-transition. A
    /// container that rests at the window's leading edge (every pane here: the
    /// system rail is on the trailing side) is therefore measured the same
    /// wherever it is.
    static func hinge(regions: [CGRect], width: CGFloat, originX: CGFloat = 0) -> ClosedRange<CGFloat>? {
        let band = regions
            .map { $0.offsetBy(dx: originX, dy: 0) }
            .filter { $0.height > $0.width && $0.maxX > 0 && $0.minX < width }
            .min { abs($0.midX - width / 2) < abs($1.midX - width / 2) }
        guard let band else { return nil }
        return band.minX ... band.maxX
    }

    static func hinge(in proxy: GeometryProxy) -> ClosedRange<CGFloat>? {
        guard #available(iOS 27.1, *) else { return nil }
        let regions = proxy.reservedRegions(kind: .division, options: .includeInactive).map(\.frame)
        return hinge(regions: regions, width: proxy.size.width, originX: proxy.frame(in: .global).minX)
    }

    /// The horizontal division band that crosses this container, if any.
    static func band(in proxy: GeometryProxy) -> ClosedRange<CGFloat>? {
        guard #available(iOS 27.1, *) else { return nil }
        let height = proxy.size.height
        let band = proxy
            .reservedRegions(kind: .division, options: .includeInactive)
            .map(\.frame)
            .filter { $0.width > $0.height && $0.maxY > 0 && $0.minY < height }
            .min { abs($0.midY - height / 2) < abs($1.midY - height / 2) }
        guard let band else { return nil }
        return band.minY ... band.maxY
    }

    /// The container's size and both kinds of fold, measured in one pass.
    static func measure(_ proxy: GeometryProxy) -> FoldGeometry {
        FoldGeometry(width: proxy.size.width, hinge: hinge(in: proxy),
                     height: proxy.size.height, band: band(in: proxy))
    }
}

private struct FoldGeometryKey: EnvironmentKey {
    static let defaultValue = FoldGeometry.none
}

extension EnvironmentValues {
    var foldGeometry: FoldGeometry {
        get { self[FoldGeometryKey.self] }
        set { self[FoldGeometryKey.self] = newValue }
    }
}

extension View {
    /// Measures this view (normally a screen's ScrollView, which spans the
    /// full content width) and publishes where the hinge falls inside it, so
    /// `FoldColumns` further down can align its gutter to the fold.
    func measuresFold() -> some View {
        modifier(MeasuresFold())
    }
}

private struct MeasuresFold: ViewModifier {
    @State private var geometry = FoldGeometry.none
    /// A geometry supplied from above (previews and render tests) seeds the
    /// layout until the first real measurement arrives.
    @Environment(\.foldGeometry) private var inherited
    @Environment(\.horizontalSizeClass) private var sizeClass

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: FoldGeometry.self) { proxy in
                FoldGeometry.measure(proxy)
            } action: { newValue in
                geometry = newValue
            }
            .environment(\.foldGeometry, resolved)
            .environment(\.paneGeometry, resolved.width > 0
                ? PaneGeometry.resolve(fold: resolved, isRegular: sizeClass == .regular) : nil)
    }

    private var resolved: FoldGeometry {
        guard geometry.width > 0 else { return inherited }
        if geometry.hinge == nil, geometry.band == nil, inherited.hinge != nil || inherited.band != nil {
            return inherited
        }
        return geometry
    }
}

/// Two columns on a regular width, split at the fold; one column otherwise.
///
/// Place it inside a ScrollView that carries `.measuresFold()` and is padded
/// horizontally by `inset` (the screen's standard margin), so the column
/// widths can be computed in the scroll view's coordinate space.
struct FoldColumns<Leading: View, Trailing: View>: View {
    /// Which text edges the columns use.
    enum Edges: Equatable {
        /// The screen's own margin (`inset`) on both sides; the default for
        /// screens not yet rebuilt on the design system.
        case screenInset
        /// The design system's two text edges per pose (`PaneGeometry`).
        /// The container must still be padded by `inset`; the columns shift
        /// to the pane's edges from there.
        case pane
    }

    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.foldGeometry) private var fold

    var inset: CGFloat = Theme.Spacing.md
    var spacing: CGFloat = Theme.Spacing.sm
    var edges: Edges = .screenInset
    @ViewBuilder var leading: () -> Leading
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        if edges == .pane, let pane, let right = pane.rightPage {
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: spacing, content: leading)
                    .frame(width: pane.leftPage.upperBound - pane.leftPage.lowerBound, alignment: .topLeading)
                Spacer(minLength: 0)
                    .frame(width: right.lowerBound - pane.leftPage.upperBound)
                VStack(alignment: .leading, spacing: spacing, content: trailing)
                    .frame(width: right.upperBound - right.lowerBound, alignment: .topLeading)
            }
            .padding(.leading, pane.leftPage.lowerBound - inset)
            .frame(maxWidth: .infinity, alignment: .leading)
        } else if let split = split, split.alignsToHinge {
            HStack(alignment: .top, spacing: split.gutter) {
                VStack(alignment: .leading, spacing: spacing, content: leading)
                    .frame(width: split.leading, alignment: .topLeading)
                VStack(alignment: .leading, spacing: spacing, content: trailing)
                    .frame(width: split.trailing, alignment: .topLeading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else if let split = split {
            // No hinge to line up with (iPad): equal columns that take the
            // width actually offered, so a measurement that lags a resize
            // (a sheet settling, a Stage Manager drag) cannot overflow it.
            HStack(alignment: .top, spacing: split.gutter) {
                VStack(alignment: .leading, spacing: spacing, content: leading)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                VStack(alignment: .leading, spacing: spacing, content: trailing)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        } else {
            VStack(alignment: .leading, spacing: spacing) {
                leading()
                trailing()
            }
        }
    }

    private var split: FoldSplit? {
        guard sizeClass == .regular else { return nil }
        return FoldSplit.compute(fold: fold, inset: inset)
    }

    /// The landscape pane, when this container sits on a vertical fold.
    private var pane: PaneGeometry? {
        guard sizeClass == .regular, fold.hinge != nil else { return nil }
        let pane = PaneGeometry.resolve(fold: fold, isRegular: true)
        return pane.pose == .landscape ? pane : nil
    }
}

/// Column widths for a two-column layout, in points.
struct FoldSplit: Equatable {
    var leading: CGFloat
    var gutter: CGFloat
    var trailing: CGFloat
    /// True when the gutter is the hinge band and the columns must keep
    /// their exact widths; false for the equal columns of a fold-less display.
    var alignsToHinge = false

    /// Columns narrower than this read as cramped phone cards; below it the
    /// layout stays single-column even on a regular width.
    static let minimumColumn: CGFloat = 300
    /// Gutter used when the display has no fold.
    static let defaultGutter: CGFloat = Theme.Spacing.xl

    /// Splits `fold.width` (less `inset` on each side) into two columns. With
    /// a hinge, the gutter is exactly the hinge band so the crease falls
    /// between columns; the columns may differ in width because the side
    /// rail makes the content area asymmetric. Without one, two equal
    /// columns. Nil when either column would be under `minimumColumn`.
    static func compute(fold: FoldGeometry, inset: CGFloat) -> FoldSplit? {
        guard fold.width > 0 else { return nil }
        if let hinge = fold.hinge {
            let leading = hinge.lowerBound - inset
            let trailing = fold.width - inset - hinge.upperBound
            if leading >= minimumColumn, trailing >= minimumColumn {
                return FoldSplit(leading: leading, gutter: hinge.upperBound - hinge.lowerBound, trailing: trailing,
                                 alignsToHinge: true)
            }
        }
        let column = (fold.width - inset * 2 - defaultGutter) / 2
        guard column >= minimumColumn else { return nil }
        return FoldSplit(leading: column, gutter: defaultGutter, trailing: column)
    }
}

extension View {
    /// Keeps a lone card (an empty or error state) on the leading side of the
    /// fold instead of spanning the crease. Single-column on compact widths.
    /// Needs the same setup as `FoldColumns`: an enclosing `.measuresFold()`
    /// scroll view padded by `inset`.
    func inLeadingFoldColumn(inset: CGFloat = Theme.Spacing.md) -> some View {
        FoldColumns(inset: inset) { self } trailing: { EmptyView() }
    }
}

extension View {
    /// Places a lone empty or error card: on the leading side of a hinge (as
    /// `inLeadingFoldColumn`), centered at a readable width on a wide display
    /// without one (iPad), and full width on a compact width. A message
    /// pinned to the left half of an iPad screen reads as a broken layout.
    func foldAwareLoneCard(inset: CGFloat = Theme.Spacing.md) -> some View {
        modifier(FoldAwareLoneCard(inset: inset))
    }
}

private struct FoldAwareLoneCard: ViewModifier {
    let inset: CGFloat
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.foldGeometry) private var fold

    /// Readable width for a centered lone card.
    static let maxWidth: CGFloat = 560

    func body(content: Content) -> some View {
        if sizeClass == .regular, fold.hinge == nil, fold.width > 0 {
            content
                .frame(maxWidth: Self.maxWidth)
                .frame(maxWidth: .infinity)
        } else {
            content.inLeadingFoldColumn(inset: inset)
        }
    }
}
