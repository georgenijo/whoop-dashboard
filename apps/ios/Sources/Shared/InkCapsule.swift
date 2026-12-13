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
/// ("Previous analysis, Dec 3 ›"). Only floating links need glass behind the text.
struct InkLink: View {
    @Environment(\.floatsOverRows) private var floatsOverRows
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
            .foregroundStyle(floatsOverRows ? Theme.Palette.ink : Theme.Palette.ink2)
            // The line takes 18 pt of layout, as the design has it, but the
            // tap target is the full 44: padded out, then handed back.
            .frame(minHeight: 18, maxHeight: wraps ? nil : 18, alignment: .leading)
            .padding(.horizontal, floatsOverRows ? 12 : 0)
            .padding(.vertical, 13)
            .background {
                if floatsOverRows { Color.clear.coachGlass(in: Capsule(), interactive: true).padding(.vertical, 4) }
            }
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

private struct FloatsOverRowsKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var floatsOverRows: Bool {
        get { self[FloatsOverRowsKey.self] }
        set { self[FloatsOverRowsKey.self] = newValue }
    }
}

extension View {
    /// Let rows pass beneath the controls, with enough travel for the final
    /// row to clear them. The margin belongs to the content, never the viewport.
    func scrollingBehindActions(width: CGFloat?, height: CGFloat, actionTop: CGFloat) -> some View {
        self.contentMargins(.bottom, max(0, height - actionTop) + 16, for: .scrollContent)
            .scrollBounceBehavior(.basedOnSize)
            .frame(width: width, height: max(0, height), alignment: .topLeading)
    }
}

/// In portrait the lower display scrolls as one surface. The chart follows
/// both columns, while the actions stay reachable above it on the right.
struct LowerPage<Rows: View, Ground: View, Actions: View>: View {
    let pane: PaneGeometry
    let top: CGFloat
    let actionTop: CGFloat
    let hasGround: Bool
    @ViewBuilder var rows: () -> Rows
    @ViewBuilder var ground: () -> Ground
    @ViewBuilder var actions: () -> Actions
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let height = max(0, pane.size.height - top)
        let floor = hasGround ? LandformShape.Layout.textFloor(
            pane, averageLabel: true, gap: 12, dynamicTypeSize: dynamicTypeSize) : pane.size.height - pane.bottomBar
        let slot = max(top, min(actionTop, floor - PaneGeometry.actionsHeight - 10))
        let column = pane.columns?.trailing ?? pane.leftPage
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionFooters]) {
                Section {
                    rows()
                        .frame(width: pane.leftWidth, alignment: .topLeading)
                        .padding(.leading, pane.leftPage.lowerBound)
                        .padding(.bottom, 12)
                        .frame(minHeight: slot - top, alignment: .topLeading)
                } footer: {
                    actions()
                        .environment(\.floatsOverRows, true)
                        .frame(width: column.upperBound - column.lowerBound,
                               height: PaneGeometry.actionsHeight, alignment: .topLeading)
                        .padding(.leading, column.lowerBound)
                        .padding(.bottom, pane.bottomBar + 16)
                }
            }
            .padding(.bottom, max(0, pane.size.height - slot - PaneGeometry.actionsHeight - pane.bottomBar - 16))
            .frame(width: pane.size.width, alignment: .topLeading)
            .frame(minHeight: height, alignment: .topLeading)
            .background(alignment: .bottom) {
                if hasGround { ground().frame(height: pane.size.height) }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(width: pane.size.width, height: height, alignment: .topLeading)
        .padding(.top, top)
    }
}
