import SwiftUI
import UIKit

/// Where a tab's own buttons (Settings, and Activity's Year) go.
///
/// - On a phone the system would give them a navigation bar of their own: a
///   54 pt row under the status bar with nothing in it but the buttons, and
///   the page's title a row below. There the bar is hidden and the buttons
///   are drawn in the title's row instead, centred on its first line and
///   ending on the page's trailing text edge (`PaneReader`).
/// - Beside iPhone Duo's side rail, on the open inner display and on iPad
///   they stay system bar items, which the system places on the rail or in a
///   bar that already holds more than them.
enum TabActionsPlacement {
    static func inTitleRow(onSideRail: Bool, regularWidth: Bool, isPad: Bool) -> Bool {
        !onSideRail && !regularWidth && !isPad
    }
}

private struct TitleRowActionsKey: EnvironmentKey {
    static let defaultValue: AnyView? = nil
}

private struct HasTitleRowActionsKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// The tab's buttons, when its page draws them in the title's row. Set on
    /// a tab's root page only, so a page pushed from it never draws them.
    var titleRowActions: AnyView? {
        get { self[TitleRowActionsKey.self] }
        set { self[TitleRowActionsKey.self] = newValue }
    }

    /// Equatable flag indicating whether title-row actions are present. Views
    /// that only need layout reservation read this instead of `titleRowActions`
    /// so un-equatable `AnyView` instances never trigger spurious redraws.
    var hasTitleRowActions: Bool {
        get { self[HasTitleRowActionsKey.self] }
        set { self[HasTitleRowActionsKey.self] = newValue }
    }
}

/// Puts a tab's buttons in the title's row or the system bar (`TabActionsPlacement`).
private struct TabActions<Extra: View>: ViewModifier {
    var enabled: Bool
    let openSettings: () -> Void
    @ViewBuilder var extra: () -> Extra

    @Environment(\.horizontalSizeClass) private var sizeClass

    private var inTitleRow: Bool {
        enabled && TabActionsPlacement.inTitleRow(
            onSideRail: PageBars.shared.onSideRail, regularWidth: sizeClass == .regular,
            isPad: UIDevice.current.userInterfaceIdiom == .pad)
    }

    func body(content: Content) -> some View {
        content
            .environment(\.hasTitleRowActions, inTitleRow)
            .environment(\.titleRowActions, inTitleRow ? AnyView(TitleRowActionsView(openSettings: openSettings, extra: extra)) : nil)
            .toolbar(inTitleRow ? .hidden : .automatic, for: .navigationBar)
            .toolbar {
                if enabled && !inTitleRow {
                    // The account button keeps its slot on every tab; Year takes the next one.
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        TabBarActions(openSettings: openSettings, actions: extra)
                    }
                }
            }
    }
}

/// The buttons as the title's row draws them: one glass capsule, as the
/// system bar groups them, with the account button last.
private struct TitleRowActionsView<Extra: View>: View {
    let openSettings: () -> Void
    @ViewBuilder var extra: () -> Extra

    var body: some View {
        HStack(spacing: 0) {
            extra()
            SettingsToolbarButton(action: openSettings)
        }
        .labelStyle(.iconOnly)
        .buttonStyle(TitleRowButtonStyle())
        .font(.system(size: 19, weight: .medium))
        .foregroundStyle(Theme.Palette.ink)
        .padding(.horizontal, 1)
        .coachGlass(in: Capsule(), interactive: true)
    }
}

/// A title-row button: its whole 44 pt frame takes the touch (a plain button
/// answers only where its glyph is drawn), and it dims while pressed, and
/// further when it is off.
struct TitleRowButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .opacity(isEnabled ? (configuration.isPressed ? 0.5 : 1) : 0.3)
    }
}

extension View {
    /// A tab root's buttons: Settings, after any `extra` (see `TabActionsPlacement`).
    /// `enabled` false draws none, where the page is not a tab's root.
    func tabActions<Extra: View>(enabled: Bool = true, openSettings: @escaping () -> Void,
                                 @ViewBuilder extra: @escaping () -> Extra) -> some View {
        modifier(TabActions(enabled: enabled, openSettings: openSettings, extra: extra))
    }

    func tabActions(enabled: Bool = true, openSettings: @escaping () -> Void) -> some View {
        tabActions(enabled: enabled, openSettings: openSettings) { EmptyView() }
    }
}
