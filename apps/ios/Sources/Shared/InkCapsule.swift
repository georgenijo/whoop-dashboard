import SwiftUI

/// The one primary action per screen: 50 pt tall, fully rounded, filled
/// `button` with `buttonInk` text. Pin it 32 pt above the pane bottom
/// (`PaneGeometry.capsuleBottomInset`). At accessibility text sizes a long
/// title keeps the size the person chose and takes a second line, and the
/// capsule grows from its 50 pt to hold it.
struct InkCapsule: View {
    let title: String
    /// Set while the action runs ("Trying Again…"): the capsule keeps its
    /// size, shows a spinner in place of the title, takes no taps, and
    /// VoiceOver reads this instead of the title.
    var busyTitle: String? = nil
    let action: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Button(action: action) {
            Text(title)
                .typeRole(.capsule)
                .foregroundStyle(Theme.Palette.buttonInk)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .opacity(busyTitle == nil ? 1 : 0)
                .overlay {
                    if busyTitle != nil {
                        ProgressView().tint(Theme.Palette.buttonInk)
                    }
                }
            .padding(.horizontal, Theme.Spacing.xl)
            .padding(.vertical, dynamicTypeSize.isAccessibilitySize ? Theme.Spacing.xs : 0)
            .frame(minHeight: 50)
            .background(Theme.Palette.button, in: RoundedRectangle(cornerRadius: 25, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 25, style: .continuous))
        }
        .buttonStyle(CapsulePressStyle())
        .disabled(busyTitle != nil)
        .accessibilityLabel(busyTitle ?? title)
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

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        // At accessibility text sizes the link wraps instead of truncating
        // ("How Coach reads recove…"), and its line grows with it.
        let wraps = dynamicTypeSize.isAccessibilitySize
        Button(action: action) {
            HStack(alignment: wraps ? .firstTextBaseline : .center, spacing: 6) {
                Text(title).typeRole(.link)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: wraps)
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
            .frame(minHeight: 18, maxHeight: wraps ? nil : 18, alignment: .leading)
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
