import SwiftUI
import UIKit

/// The page of every sheet: one surface, one margin, and one way around the
/// hinge.
///
/// A sheet painted in the page's own color has no edge. In Dark Mode the
/// dimming behind a sheet is invisible on a dark page, so unfolded, a form
/// sheet cut the page along a rectangle nobody could see. Every sheet takes
/// `sheetSurface()` on its root view instead of painting a background of its
/// own.
enum SheetSurface {
    /// The sheet's page. Light, it is the canvas, and depth comes from the
    /// dimming behind it. Dark, it is the canvas one step forward.
    static let color = Color(uiColor: UIColor { traits in
        let canvas = UIColor(Theme.Palette.canvas).resolvedColor(with: traits)
        guard traits.userInterfaceStyle == .dark else { return canvas }
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        canvas.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        let lifted = lift(RGB(red: red, green: green, blue: blue))
        return UIColor(red: lifted.red, green: lifted.green, blue: lifted.blue, alpha: 1)
    })

    /// Text inset from a sheet's edges: the edge of the system bar's own
    /// title and buttons, so a sheet has one leading edge from top to bottom.
    static let margin: CGFloat = 16

    struct RGB: Equatable {
        var red: CGFloat
        var green: CGFloat
        var blue: CGFloat
    }

    /// One step of the dark surface scale.
    static let step: CGFloat = 10 / 255
    /// The darkest a dark sheet gets (`#1A1918`): one step above pure black
    /// is still black to the eye.
    static let floor = RGB(red: 26 / 255, green: 25 / 255, blue: 24 / 255)

    /// A dark canvas, one step forward.
    static func lift(_ canvas: RGB) -> RGB {
        RGB(red: min(1, max(canvas.red + step, floor.red)),
            green: min(1, max(canvas.green + step, floor.green)),
            blue: min(1, max(canvas.blue + step, floor.blue)))
    }
}

extension View {
    /// Put on a sheet's root view. The sheet's content must not paint a
    /// background of its own, or it covers this one.
    func sheetSurface() -> some View {
        presentationBackground(SheetSurface.color)
    }
}

/// Where a sheet's text goes around a hinge.
enum SheetFold {
    /// A sheet's own width and where the hinge crosses it, if it does.
    struct Measure: Equatable {
        var width: CGFloat = 0
        var hinge: ClosedRange<CGFloat>?
    }

    /// Space between the hinge and the text on either side of it.
    static let hingeGap: CGFloat = 24
    /// Text inset from the edges of a sheet wide enough to hold two pages:
    /// the sheet margin, so the text edge is the same in every layout.
    static let pageMargin = SheetSurface.margin
    /// Narrower than this, a page is too tight to read; keep one column.
    static let minimumColumn: CGFloat = 220
    /// A readable measure when a sheet is wide and has no hinge.
    static let readableWidth: CGFloat = 560
    /// Above a sheet's first line, under the bar, and below its last.
    static let top: CGFloat = 4
    static let bottom: CGFloat = 32

    /// Whether the leading page stays put while the trailing one scrolls. It
    /// does whenever all of it fits in the sheet; a page taller than the sheet
    /// (large text at half height) scrolls with the other, or its end could
    /// never be reached.
    static func pinsLeading(height: CGFloat, viewport: CGFloat) -> Bool {
        top + height <= viewport
    }

    /// The two text columns either side of the hinge, in the sheet's
    /// coordinates, or nil for one column (no hinge, or a page too narrow).
    static func columns(_ fold: Measure) -> (leading: ClosedRange<CGFloat>, trailing: ClosedRange<CGFloat>)? {
        guard let hinge = fold.hinge, fold.width > 0 else { return nil }
        let leadingEnd = hinge.lowerBound - hingeGap
        let trailingStart = hinge.upperBound + hingeGap
        let trailingEnd = fold.width - pageMargin
        // Checked before the ranges exist: a range whose end precedes its start traps.
        guard leadingEnd - pageMargin >= minimumColumn, trailingEnd - trailingStart >= minimumColumn else { return nil }
        return (pageMargin ... leadingEnd, trailingStart ... trailingEnd)
    }

    /// The vertical fold crossing a sheet, in the sheet's own coordinates.
    static func measure(_ proxy: GeometryProxy) -> Measure {
        guard #available(iOS 27.1, *) else { return Measure(width: proxy.size.width) }
        let regions = proxy.reservedRegions(kind: .division, options: .includeInactive).map(\.frame)
        return Measure(width: proxy.size.width,
                       hinge: FoldGeometry.hinge(regions: regions, width: proxy.size.width))
    }
}

/// A sheet's scrolling content as two pages. On iPhone Duo's open inner
/// display, where a centred sheet straddles the hinge, `leading` sits on the
/// page before the crease and `trailing` on the page after it, so no line runs
/// across. The leading page stays where it is while the trailing one scrolls,
/// so a long list never leaves half the sheet empty. Anywhere else they stack
/// in one column at the sheet margin and scroll together.
///
/// It is the sheet's scroll view: place it directly in the sheet's
/// `NavigationStack`. It takes the full width and measures the hinge itself.
///
/// VoiceOver reads the leading page to its end before the trailing one, as
/// the stacked layout does; side by side it would otherwise read across both.
struct SheetPages<Leading: View, Trailing: View>: View {
    /// Space between the two when they stack.
    var spacing: CGFloat = 0
    /// How far the trailing page is pulled up beside the leading one, for
    /// content that opens with its own top spacing.
    var trailingRise: CGFloat = 0
    @ViewBuilder var leading: () -> Leading
    @ViewBuilder var trailing: () -> Trailing

    @State private var fold = SheetFold.Measure()
    @State private var viewport: CGFloat = 0
    @State private var leadingHeight: CGFloat = 0

    var body: some View {
        let columns = SheetFold.columns(fold)
        let pinned = SheetFold.pinsLeading(height: leadingHeight, viewport: viewport)
        ScrollView {
            Group {
                if let columns {
                    HStack(alignment: .top, spacing: 0) {
                        if pinned {
                            // The pinned page's place; the page itself is drawn over the scroll view.
                            Color.clear.frame(width: columns.leading.upperBound, height: 0)
                        } else {
                            leadingPage(columns.leading)
                        }
                        trailing()
                            .readAsOnePage(first: false)
                            .frame(width: columns.trailing.upperBound - columns.trailing.lowerBound, alignment: .leading)
                            .padding(.leading, columns.trailing.lowerBound - columns.leading.upperBound)
                            .padding(.top, -trailingRise)
                    }
                } else {
                    VStack(alignment: .leading, spacing: spacing) {
                        leading()
                        trailing()
                    }
                    .padding(.horizontal, SheetSurface.margin)
                    .frame(maxWidth: SheetFold.readableWidth, alignment: .leading)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, SheetFold.top)
            .padding(.bottom, SheetFold.bottom)
        }
        .scrollBounceBehavior(.basedOnSize)
        .overlay(alignment: .topLeading) {
            if let columns, pinned {
                leadingPage(columns.leading)
                    .padding(.top, SheetFold.top)
                    // A flick that starts on the pinned page still scrolls the list.
                    .allowsHitTesting(false)
            }
        }
        .onGeometryChange(for: SheetFold.Measure.self) { proxy in
            SheetFold.measure(proxy)
        } action: { fold = $0 }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { viewport = $0 }
    }

    private func leadingPage(_ column: ClosedRange<CGFloat>) -> some View {
        leading()
            .readAsOnePage(first: true)
            .frame(width: column.upperBound - column.lowerBound, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { leadingHeight = $0 }
            .padding(.leading, column.lowerBound)
    }
}

extension View {
    /// Makes one of two side-by-side pages a group VoiceOver reads whole, the
    /// first page before the second.
    func readAsOnePage(first: Bool) -> some View {
        accessibilityElement(children: .contain)
            .accessibilitySortPriority(first ? 1 : 0)
    }
}
