import SwiftUI

/// Group primitives for Coach, Plans and Settings, until the Coach, Plans
/// and Settings PR rebuilds them on `MarginRow` and deletes this file. The
/// outlined, ruled group is retired: groups are rows on the canvas.
enum CoachLedger {
    static let rule = Color.clear
}

extension View {
    /// Formerly a square group outline; groups no longer have one.
    func coachLedgerOutline() -> some View { self }
}

/// Formerly a hairline between rows; rows separate by space alone.
struct CoachLedgerRule: View {
    var body: some View {
        Color.clear.frame(height: 4)
    }
}

/// Small sentence-case label above a group.
struct LedgerLabel: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(Theme.FontStyle.sans(13, weight: .medium))
            .foregroundStyle(Theme.Palette.ink2)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Icon at the leading edge of ledger rows (no outline).
struct LedgerIcon: View {
    let systemName: String
    var tint: Color = Theme.Palette.fg1

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(tint)
            .frame(width: 32, height: 32)
            .accessibilityHidden(true)
    }
}
