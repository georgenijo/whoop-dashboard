import SwiftUI
import UIKit

/// A close (X) on every step of a full-screen flow (Fuel's targets, device
/// setup). The first step of a cover has nothing to go back to and, on a
/// phone, no bar, so without this its only way out would be a quiet text
/// link. Pushed steps keep the system's Back; the X leaves the whole flow.
///
/// Placement follows a tab's buttons (`TabActionsPlacement`):
/// - On a phone, the first step's bar stays hidden and the X is drawn in the
///   title's row, centred on the title's first line and ending on the page's
///   trailing text edge, as one 44 pt glass circle.
/// - Beside iPhone Duo's side rail, on the open inner display and on iPad it
///   is a system bar item, which the system places on the rail or in the bar.
///   The first step keeps its bar there.
/// - Pushed steps always have a bar, so it is a bar item there too.
enum CoverClosePlacement {
    /// Whether the X is drawn in the first step's title row instead of the bar.
    static func inTitleRow(onSideRail: Bool, regularWidth: Bool, isPad: Bool) -> Bool {
        TabActionsPlacement.inTitleRow(onSideRail: onSideRail, regularWidth: regularWidth, isPad: isPad)
    }

    /// Whether the X is in the first step's title row right now.
    @MainActor
    static func inTitleRow(sizeClass: UserInterfaceSizeClass?) -> Bool {
        inTitleRow(onSideRail: PageBars.shared.onSideRail, regularWidth: sizeClass == .regular,
                   isPad: UIDevice.current.userInterfaceIdiom == .pad)
    }

    /// Space above a first step's title: where the bar is hidden it starts
    /// under the status bar (`firstStepTop`); where the bar stays it is a
    /// pushed step's (`pushedStepTop`), so the title does not move between steps.
    static func firstStepTop(inTitleRow: Bool) -> CGFloat {
        inTitleRow ? DevicePagesLayout.firstStepTop : DevicePagesLayout.pushedStepTop
    }
}

private struct CoverClose: ViewModifier {
    let isFirstStep: Bool
    let identifier: String
    let disabled: Bool
    let action: () -> Void

    @Environment(\.horizontalSizeClass) private var sizeClass

    private var inTitleRow: Bool {
        isFirstStep && CoverClosePlacement.inTitleRow(sizeClass: sizeClass)
    }

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .topTrailing) {
                if inTitleRow {
                    CoverCloseTitleRowButton(identifier: identifier, disabled: disabled, action: action)
                }
            }
            .toolbar(inTitleRow ? .hidden : .automatic, for: .navigationBar)
            .toolbar {
                if !inTitleRow {
                    ToolbarItem(placement: .topBarTrailing) {
                        CoverCloseBarButton(identifier: identifier, disabled: disabled, action: action)
                    }
                }
            }
            .measuresPageBars()
    }
}

/// The X as a bar item. From iOS 26 it is the system's close button.
private struct CoverCloseBarButton: View {
    let identifier: String
    let disabled: Bool
    let action: () -> Void

    var body: some View {
        Group {
            if #available(iOS 26.0, *) {
                Button(role: .close, action: action)
            } else {
                Button(action: action) {
                    Image(systemName: "xmark")
                        .frame(minWidth: 44, minHeight: 44)
                }
            }
        }
        .disabled(disabled)
        .accessibilityLabel("Close")
        .accessibilityIdentifier(identifier)
    }
}

/// The X in the first step's title row on a phone: one 44 pt glass circle,
/// styled like a tab's buttons (`TitleRowActionsView`).
private struct CoverCloseTitleRowButton: View {
    let identifier: String
    let disabled: Bool
    let action: () -> Void

    @Environment(\.paneGeometry) private var pane
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .frame(width: 44, height: 44)
        }
        .buttonStyle(TitleRowButtonStyle())
        .font(.system(size: 19, weight: .medium))
        .foregroundStyle(Theme.Palette.ink)
        .coachGlass(in: Circle(), interactive: true)
        .disabled(disabled)
        .opacity(disabled ? 0.4 : 1)
        .accessibilityLabel("Close")
        .accessibilityIdentifier(identifier)
        // Centred on the title's first line, which starts `firstStepTop` down.
        .padding(.top, DevicePagesLayout.firstStepTop + PaneGeometry.titleCapCenter(dynamicTypeSize)
            - PaneGeometry.titleRowActionsHeight / 2)
        .padding(.trailing, DevicePagesLayout.leading(pane))
    }
}

extension View {
    /// Gives a step of a full-screen flow its close button (see `CoverClosePlacement`).
    /// Apply it to the step's scroll view, inside `measuresFold()`'s reach: before it.
    /// `disabled` is true while the flow is busy; `action` leaves the whole flow.
    func coverClose(isFirstStep: Bool, identifier: String, disabled: Bool,
                    action: @escaping () -> Void) -> some View {
        modifier(CoverClose(isFirstStep: isFirstStep, identifier: identifier, disabled: disabled, action: action))
    }
}
