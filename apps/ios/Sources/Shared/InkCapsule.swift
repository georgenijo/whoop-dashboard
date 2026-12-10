import SwiftUI

/// The one primary action per screen: 50 pt tall, fully rounded, filled
/// `button` with `buttonInk` text. Pin it 32 pt above the pane bottom
/// (`PaneGeometry.capsuleBottomInset`).
struct InkCapsule: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .typeRole(.capsule)
                .foregroundStyle(Theme.Palette.buttonInk)
                // At the largest text sizes a long title steps down to fit
                // its page rather than ending in an ellipsis.
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, Theme.Spacing.xl)
                .frame(height: 50)
                .background(Theme.Palette.button, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(CapsulePressStyle())
    }
}

/// A quiet `ink2` text link that may sit under an `InkCapsule`
/// ("Previous analysis, Dec 3 ›"). Never a second capsule.
struct InkLink: View {
    let title: String
    /// The chevron says the link goes forward. A link that dismisses or goes
    /// back ("I’ll do this later", "Cancel") has none.
    var chevron = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title).typeRole(.link)
                if chevron {
                    Image(systemName: "chevron.right")
                        .font(Theme.FontStyle.sans(11, weight: .semibold))
                        .opacity(0.7)
                        .accessibilityHidden(true)
                }
            }
            .foregroundStyle(Theme.Palette.ink2)
            // The line takes 18 pt of layout, as the design has it, but the
            // tap target is the full 44: padded out, then handed back.
            .frame(height: 18, alignment: .leading)
            .padding(.vertical, 13)
            .contentShape(Rectangle())
            .padding(.vertical, -13)
        }
        .buttonStyle(CapsulePressStyle())
    }
}

private struct CapsulePressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.7 : 1)
    }
}
