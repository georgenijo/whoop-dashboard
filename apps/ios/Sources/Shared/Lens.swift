import SwiftUI

/// A small symbol drawn after a lens word, with the words VoiceOver says for it.
struct LensMark {
    let symbol: String
    let color: Color
    let accessibilityText: String
}

/// Filter and range as one row of words under the title. The selected word is
/// semibold `ink`; the others are regular `ink2`. No container, no underline.
/// Replaces `RangePicker` and segmented controls inside content. A word can
/// carry a small `mark` after it and an accessibility `identifier`.
struct Lens<Option: Hashable>: View {
    let options: [Option]
    @Binding var selection: Option
    let title: (Option) -> String
    var mark: (Option) -> LensMark? = { _ in nil }
    var identifier: (Option) -> String? = { _ in nil }
    /// Between two words.
    var spacing: CGFloat = Theme.Spacing.lg

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        // One line where the words fit; at larger text they wrap onto a
        // second line at their full size instead of staying small.
        LensFlow(spacing: spacing) {
            ForEach(options, id: \.self) { option in
                let selected = option == selection
                let mark = mark(option)
                Button { selection = option } label: {
                    HStack(spacing: Theme.Spacing.xxs) {
                        Text(title(option))
                            .fontWeight(selected ? .semibold : .regular)
                            .typeRole(.value)
                            .foregroundStyle(selected ? Theme.Palette.ink : Theme.Palette.ink2)
                            .lineLimit(1)
                            .fixedSize()
                        if let mark {
                            Image(systemName: mark.symbol)
                                .font(.system(size: MarginRow.scaled(12, dynamicTypeSize), weight: .semibold))
                                .foregroundStyle(mark.color)
                                .accessibilityHidden(true)
                        }
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(mark?.accessibilityText ?? "")
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier(identifier(option) ?? "")
            }
        }
        .accessibilityElement(children: .contain)
    }
}

/// Lays the lens words out on one line, and wraps them onto further lines
/// when the width runs out (large text on a phone).
struct LensFlow: Layout {
    var spacing: CGFloat

    /// Where each word goes in a column `width` wide, and the size they take.
    static func rows(sizes: [CGSize], width: CGFloat, spacing: CGFloat) -> (origins: [CGPoint], size: CGSize) {
        var origins: [CGPoint] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, widest: CGFloat = 0
        for size in sizes {
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight
                rowHeight = 0
            }
            origins.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            widest = max(widest, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return (origins, CGSize(width: widest, height: y + rowHeight))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        return Self.rows(sizes: sizes, width: proposal.width ?? .infinity, spacing: spacing).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let rows = Self.rows(sizes: sizes, width: bounds.width, spacing: spacing)
        for (subview, origin) in zip(subviews, rows.origins) {
            subview.place(at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y), anchor: .topLeading,
                          proposal: .unspecified)
        }
    }
}
