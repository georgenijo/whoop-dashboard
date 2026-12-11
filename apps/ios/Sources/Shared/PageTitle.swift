import SwiftUI
import UIKit

/// Where the system draws a pushed page's bars, which decides who draws the
/// page's title.
///
/// - Bars along the top (any iPhone with a navigation bar, iPhone Duo's inner
///   display held portrait, iPad): the system draws the title. It is a large
///   title that collapses into the bar as the page scrolls, so the bar always
///   names the page and its scroll edge effect covers the rows passing under
///   Back.
/// - Bars on iPhone Duo's side rail: there is no bar over the page, so the
///   page draws its own title on its text edge and the bar keeps nothing.
@MainActor
@Observable
final class PageBars {
    static let shared = PageBars()

    /// The last pose measured, so a page opens in the right mode on its first
    /// frame instead of correcting itself on the second. Every tab's stack
    /// measures it (`settingsDestination`), as does every page with a title.
    private(set) var onSideRail = false

    fileprivate func measured(_ onSideRail: Bool) {
        if self.onSideRail != onSideRail { self.onSideRail = onSideRail }
    }

    static func isOnSideRail(insets: EdgeInsets, regularWidth: Bool) -> Bool {
        ChatLayoutRules.hasSideRail(insets: insets, regularWidth: regularWidth,
                                    isPad: UIDevice.current.userInterfaceIdiom == .pad)
    }
}

private struct DrawsPageTitleKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    /// Whether a page under `pageTitle(_:)` draws its own title. False where
    /// the system bar draws it; true on iPhone Duo's side rail, and for a
    /// view rendered on its own (previews, render tests).
    var drawsPageTitle: Bool {
        get { self[DrawsPageTitleKey.self] }
        set { self[DrawsPageTitleKey.self] = newValue }
    }
}

/// Keeps `PageBars.shared.onSideRail` current and hands each change to `action`.
private struct PageBarsProbe: View {
    var action: (Bool) -> Void = { _ in }
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        Color.clear
            .onGeometryChange(for: Bool.self) { proxy in
                PageBars.isOnSideRail(insets: proxy.safeAreaInsets, regularWidth: sizeClass == .regular)
            } action: { onSideRail in
                PageBars.shared.measured(onSideRail)
                action(onSideRail)
            }
            // The keyboard's inset is not a bar along the bottom edge.
            .ignoresSafeArea(.keyboard)
            .accessibilityHidden(true)
    }
}

/// A pushed page's title, drawn by whoever has the room for it (see
/// `PageBars`). The page reads `\.drawsPageTitle` and draws its own title
/// only when that is true; `PageTitleText` does both.
struct PageTitle: ViewModifier {
    let title: String
    /// The page draws its title wherever it is, because it shares the title's
    /// row with controls of its own (Fuel's day capsule).
    var alwaysDrawn = false
    @State private var onSideRail = PageBars.shared.onSideRail

    private var draws: Bool { alwaysDrawn || onSideRail }

    func body(content: Content) -> some View {
        content
            .environment(\.drawsPageTitle, draws)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(draws ? .inline : .large)
            .modifier(RemovesBarTitle(removes: draws))
            .background { PageBarsProbe { onSideRail = $0 } }
    }
}

/// Takes the title out of the bar where the page draws it. The side rail
/// exists from iOS 26, so an older system always keeps the bar's title.
private struct RemovesBarTitle: ViewModifier {
    let removes: Bool

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.toolbar(removing: removes ? .title : nil)
        } else {
            content
        }
    }
}

extension View {
    /// Names a pushed page. Where the bars are along the top the system draws
    /// the name as a large title that collapses into the bar; on iPhone Duo's
    /// side rail the page draws it (`PageTitleText`, or its own header behind
    /// `\.drawsPageTitle`).
    func pageTitle(_ title: String) -> some View {
        modifier(PageTitle(title: title))
    }

    /// A page that draws its own title in every pose, to share the title's
    /// row with its own controls. The bar keeps Back and no title.
    func drawnPageTitle(_ title: String) -> some View {
        modifier(PageTitle(title: title, alwaysDrawn: true))
    }

    /// Put on a tab's stack root, so the first page pushed from it already
    /// knows where the bars are.
    func measuresPageBars() -> some View {
        background { PageBarsProbe() }
    }
}

/// The page's own title, in the page-title role on the page's text edge.
/// Draws nothing where the system bar draws the title.
struct PageTitleText: View {
    let title: String
    @Environment(\.drawsPageTitle) private var drawsPageTitle

    init(_ title: String) { self.title = title }

    var body: some View {
        if drawsPageTitle {
            Text(title)
                .typeRole(.pageTitle)
                .foregroundStyle(Theme.Palette.ink)
                .accessibilityAddTraits(.isHeader)
        }
    }
}
