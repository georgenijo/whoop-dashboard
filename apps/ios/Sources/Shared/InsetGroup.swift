import SwiftUI

/// A titled group of rows on one rounded `ground` surface, the way iOS
/// Settings groups them, so each group reads as its own section. Rows lay
/// themselves out inside (16 pt in from the surface's edges); put an
/// `InsetGroupDivider` between two rows.
struct InsetGroup<Content: View, Accessory: View>: View {
    var title: String?
    /// Drawn on the trailing edge of the title line (a status, a link).
    @ViewBuilder var accessory: () -> Accessory
    @ViewBuilder var content: () -> Content

    static var cornerRadius: CGFloat { 16 }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(title)
                        .typeRole(.sectionLabel)
                        .foregroundStyle(Theme.Palette.ink2)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                    accessory()
                }
                .padding(.horizontal, InsetGroupMetrics.rowInset)
            }
            VStack(alignment: .leading, spacing: 0) { content() }
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.Palette.ground,
                            in: RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous))
                .clipShape(RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension InsetGroup where Accessory == EmptyView {
    init(title: String?, @ViewBuilder content: @escaping () -> Content) {
        self.init(title: title, accessory: { EmptyView() }, content: content)
    }
}

enum InsetGroupMetrics {
    /// Text inset from the surface's leading and trailing edges.
    static let rowInset: CGFloat = 16
    /// Space between two groups.
    static let groupGap: CGFloat = 28
}

/// The hairline between two rows of an `InsetGroup`, inset to the text edge.
struct InsetGroupDivider: View {
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        Rectangle()
            .fill(Theme.Palette.ink3.opacity(0.6))
            .frame(height: 1 / max(displayScale, 1))
            .padding(.leading, InsetGroupMetrics.rowInset)
            .accessibilityHidden(true)
    }
}

/// A provider's state as one short, colored label: "Working" with a check,
/// "Key rejected" with a warning.
struct ProviderHealthLabel: View {
    let health: CoachProviderHealth
    var role: Theme.TypeRole = .value

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: health.symbol)
                .font(.system(size: 13, weight: .semibold))
                .accessibilityHidden(true)
            Text(health.title)
                .typeRole(role)
                .lineLimit(1)
        }
        .foregroundStyle(Self.color(health))
    }

    static func color(_ health: CoachProviderHealth) -> Color {
        switch health {
        case .ready: return Theme.Palette.success
        case .outOfUsage, .keyRejected, .reauthorizationRequired: return Theme.Palette.danger
        case .notConfigured, .unavailable: return Theme.Palette.ink2
        }
    }
}
