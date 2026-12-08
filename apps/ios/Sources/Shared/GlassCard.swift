import SwiftUI

/// Kept so existing call sites compile. Tints no longer draw anything: the
/// design system has no cards, and hue belongs to the data, not to a surface.
enum GlassTint {
    case neutral
    case recovery
    case strain
    case sleep
    case ai
}

/// Pads content on the canvas. Before the redesign this drew a bordered,
/// square-cornered box; the system refuses boxes, so a "card" is now plain
/// spacing. Screens not yet rebuilt on `MarginRow` and `Landform` keep their
/// layout and lose the outline. The Activity and Coach, Plans and Settings
/// PRs remove the remaining call sites, then this modifier.
struct GlassCardModifier: ViewModifier {
    let padding: CGFloat

    func body(content: Content) -> some View {
        content.padding(padding)
    }
}

extension View {
    /// `tint` and `radius` are ignored; see `GlassCardModifier`.
    func glassCard(
        tint: GlassTint = .neutral,
        padding: CGFloat = Theme.Spacing.md,
        radius: CGFloat = 0
    ) -> some View {
        modifier(GlassCardModifier(padding: padding))
    }
}
