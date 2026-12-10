import SwiftUI

/// The horizontal text edges of one Coach column. The list, the conversation
/// and the composer of a pose share one pair, so nothing mixes 12, 16 and 20.
///
/// | Pose | List | Conversation |
/// |---|---|---|
/// | Inner, landscape | 32 leading; ends at the page edge 431 of a 495 pt column | 24 / 24 inside the 372 pt column that starts after the fold |
/// | Inner, portrait | 36 / 36 | 36 / 36 |
/// | Outer (folded) | 24 / 24 | 24 / 24 |
struct CoachInsets: Equatable {
    var leading: CGFloat
    var trailing: CGFloat

    static let fallback = CoachInsets(leading: PaneGeometry.foldedInset, trailing: PaneGeometry.foldedInset)

    /// The thread list: on the left page in landscape, where the list column
    /// is pinned to the end of the hinge.
    static func list(pane: PaneGeometry?, hinge: ClosedRange<CGFloat>?) -> CoachInsets {
        guard let pane else { return .fallback }
        switch pane.pose {
        case .landscape:
            let column = hinge?.upperBound ?? pane.size.width
            return CoachInsets(
                leading: pane.leftPage.lowerBound,
                trailing: max(PaneGeometry.pageGap, column - pane.leftPage.upperBound))
        case .portrait:
            return CoachInsets(leading: PaneGeometry.portraitInset, trailing: PaneGeometry.portraitInset)
        case .folded:
            return .fallback
        }
    }

    /// The conversation and its composer: on the right page in landscape.
    static func chat(pane: PaneGeometry?) -> CoachInsets {
        guard let pane else { return .fallback }
        switch pane.pose {
        case .landscape:
            let trailing = pane.rightPage.map { pane.size.width - $0.upperBound } ?? PaneGeometry.pageGap
            return CoachInsets(leading: PaneGeometry.pageGap, trailing: max(PaneGeometry.pageGap, trailing))
        case .portrait:
            return CoachInsets(leading: PaneGeometry.portraitInset, trailing: PaneGeometry.portraitInset)
        case .folded:
            return .fallback
        }
    }
}

private struct CoachInsetsKey: EnvironmentKey {
    static let defaultValue = CoachInsets.fallback
}

extension EnvironmentValues {
    /// The text edges of the Coach column this view sits in, so a full-bleed
    /// element (an inline chart) can reach the pane edge and still put its
    /// labels on the text edge.
    var coachInsets: CoachInsets {
        get { self[CoachInsetsKey.self] }
        set { self[CoachInsetsKey.self] = newValue }
    }
}

/// A text button in ink: the quiet action beside a sentence ("Retry",
/// "Remove"). Never outlined, never filled.
struct InkTextButton: View {
    let title: String
    var role: ButtonRole?
    let action: () -> Void

    init(_ title: String, role: ButtonRole? = nil, action: @escaping () -> Void) {
        self.title = title
        self.role = role
        self.action = action
    }

    var body: some View {
        Button(role: role, action: action) {
            Text(title)
                .typeRole(.rowLabel)
                .foregroundStyle(Theme.Palette.ink)
                .frame(minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(MarginRowButtonStyle())
    }
}

/// A glass surface for the composer field and the "latest reply" button.
/// Liquid Glass where the system has it; a material elsewhere. `interactive`
/// glass answers a touch, for a surface that is itself the button.
extension View {
    @ViewBuilder
    func coachGlass<S: Shape>(in shape: S, interactive: Bool = false) -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(.regular.interactive(interactive), in: shape)
        } else {
            self.background(.regularMaterial, in: shape)
                .shadow(color: .black.opacity(0.06), radius: 12, y: 3)
        }
    }
}

/// A slow load's one quiet line: a small spinner and what is loading, in
/// `ink2`. It appears only after a short delay, so a fast load never flashes
/// it, and it never pretends to be content.
struct CoachLoadingNote: View {
    let text: String
    var delay: Duration = .milliseconds(400)

    @State private var visible = false

    var body: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(text)
                .typeRole(.rowNote)
                .foregroundStyle(Theme.Palette.ink2)
        }
        .opacity(visible ? 1 : 0)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
        .task {
            try? await Task.sleep(for: delay)
            visible = true
        }
    }
}
