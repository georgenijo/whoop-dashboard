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

    /// A sheet that only shows something: "Done" in the sheet's own bar.
    func sheetDone(identifier: String, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        modifier(SheetActions(confirm: .init(title: "Done", identifier: identifier, enabled: enabled, action: action)))
    }

    /// A sheet that takes input: "Cancel" on the bar's leading edge and the
    /// verb that commits ("Connect", "Save") on its trailing edge.
    func sheetActions(confirm: SheetActions.Action, cancel: SheetActions.Action) -> some View {
        modifier(SheetActions(confirm: confirm, cancel: cancel))
    }
}

/// A sheet's buttons, the same on every sheet: system bar items with words
/// for labels, in the bar of the sheet's own `NavigationStack`. The system
/// places them (`.confirmationAction` trailing, `.cancellationAction`
/// leading), so they are where iOS puts them on every device; on iPhone Duo a
/// worded item stays in the sheet's bar, attached to the sheet it acts on,
/// where a symbol would move to the side rail beside a sheet it doesn't look
/// part of. A sheet never draws its own Done or Cancel in its content.
///
/// Beside a Cancel, the verb that commits ("Connect", "Save") is the sheet's
/// one prominent button, so the two are told apart at a glance. "Done" on a
/// sheet that only shows something stands alone and stays plain.
struct SheetActions: ViewModifier {
    struct Action {
        var title: String
        var identifier: String
        var enabled = true
        /// The action is running: the button says so and can't be pressed again.
        var busyTitle: String?
        let action: () -> Void
    }

    let confirm: Action
    var cancel: Action?

    func body(content: Content) -> some View {
        content.toolbar {
            if let cancel {
                ToolbarItem(placement: .cancellationAction) {
                    Button(cancel.title, role: .cancel, action: cancel.action)
                        .disabled(!cancel.enabled)
                        .accessibilityIdentifier(cancel.identifier)
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(confirm.busyTitle ?? confirm.title, action: confirm.action)
                    .modifier(CommitProminence(prominent: Self.isProminent(hasCancel: cancel != nil)))
                    .disabled(!confirm.enabled || confirm.busyTitle != nil)
                    .accessibilityIdentifier(confirm.identifier)
            }
        }
    }
}

extension SheetActions {
    /// The confirming button is prominent only when it commits something a
    /// Cancel beside it would throw away.
    static func isProminent(hasCancel: Bool) -> Bool { hasCancel }
}

private struct CommitProminence: ViewModifier {
    let prominent: Bool

    func body(content: Content) -> some View {
        if prominent, #available(iOS 26.0, *) {
            content.buttonStyle(.glassProminent)
        } else if prominent {
            content.buttonStyle(.borderedProminent)
        } else {
            content
        }
    }
}

/// Reports whether the view is inside a presented sheet. A page that can be
/// pushed both onto a tab's stack and inside a sheet (a provider's key page,
/// opened from Settings or from the model sheet) reads it to stand on the
/// sheet's surface instead of the canvas.
struct SheetProbe: UIViewRepresentable {
    let onChange: (Bool) -> Void

    func makeUIView(context: Context) -> ProbeView { ProbeView(onChange: onChange) }
    func updateUIView(_ view: ProbeView, context: Context) { view.onChange = onChange }

    final class ProbeView: UIView {
        var onChange: (Bool) -> Void
        private var reported: Bool?

        init(onChange: @escaping (Bool) -> Void) {
            self.onChange = onChange
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            isHidden = true
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return }
            var responder: UIResponder? = next
            var presented = false
            while let current = responder {
                if var controller = current as? UIViewController {
                    // The controller that was presented is the top of this one's parents.
                    while let parent = controller.parent { controller = parent }
                    presented = SheetProbe.isSheet(presenting: controller.presentingViewController != nil,
                                                   style: controller.modalPresentationStyle)
                    break
                }
                responder = current.next
            }
            guard presented != reported else { return }
            reported = presented
            let onChange = onChange
            DispatchQueue.main.async { onChange(presented) }
        }
    }

    /// A presented controller is a sheet unless it covers the whole screen.
    static func isSheet(presenting: Bool, style: UIModalPresentationStyle) -> Bool {
        guard presenting else { return false }
        switch style {
        case .fullScreen, .overFullScreen, .currentContext, .overCurrentContext: return false
        default: return true
        }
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

    /// Where a role's capitals start below the top of its first line's frame:
    /// half the role's extra leading, then the font's ascender less its cap
    /// height.
    static func capTop(_ role: Theme.TypeRole, _ dynamicTypeSize: DynamicTypeSize) -> CGFloat {
        let font = role.uiFont(pointSize: role.scaledSize(dynamicTypeSize))
        return role.extraLeading(dynamicTypeSize) / 2 + font.ascender - font.capHeight
    }

    /// How far the trailing page moves down so its first line's capitals start
    /// level with the leading page's. Two frames with level tops put a small
    /// heading's capitals above a large title's.
    static func capDrop(leading: Theme.TypeRole, trailing: Theme.TypeRole, _ dynamicTypeSize: DynamicTypeSize) -> CGFloat {
        capTop(leading, dynamicTypeSize) - capTop(trailing, dynamicTypeSize)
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
/// The leading page is for reading only: a title and its captions. While it
/// is pinned it takes no touches, so a flick that starts on it scrolls the
/// list, and a button or link placed there would not respond on the open
/// display. Controls go on the trailing page or in the toolbar.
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
    /// The type roles of each page's first line. Side by side, the trailing
    /// page is set so the two lines' capitals start level.
    var firstLines: (leading: Theme.TypeRole, trailing: Theme.TypeRole)?
    /// Whether a short leading page stays put while the trailing one scrolls.
    /// A pinned page is drawn over the scroll view and takes no touches, so a
    /// leading page with controls in it turns this off and scrolls instead.
    var pinsLeading = true
    @ViewBuilder var leading: () -> Leading
    @ViewBuilder var trailing: () -> Trailing

    @State private var fold = SheetFold.Measure()
    @State private var viewport: CGFloat = 0
    @State private var leadingHeight: CGFloat = 0
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let columns = SheetFold.columns(fold)
        let pinned = pinsLeading && SheetFold.pinsLeading(height: leadingHeight, viewport: viewport)
        let capDrop = firstLines.map { SheetFold.capDrop(leading: $0.leading, trailing: $0.trailing, dynamicTypeSize) } ?? 0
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
                            .padding(.top, capDrop - trailingRise)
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
            .environment(\.sheetPagesSideBySide, columns != nil)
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

extension EnvironmentValues {
    /// True inside a `SheetPages` whose two pages sit side by side (the open
    /// iPhone Duo), so a page can use the room it has. A sheet's own size
    /// class stays compact there, so it can't tell.
    @Entry var sheetPagesSideBySide = false
}

extension View {
    /// Makes one of two side-by-side pages a group VoiceOver reads whole, the
    /// first page before the second.
    func readAsOnePage(first: Bool) -> some View {
        accessibilityElement(children: .contain)
            .accessibilitySortPriority(first ? 1 : 0)
    }
}
