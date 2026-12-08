import SwiftUI

/// Section label above a group of rows: a sentence-case 15 pt medium title in
/// `ink2` and a quiet note. The ledger look (ruled, outlined groups) is
/// retired; the Activity and Coach, Plans and Settings PRs replace these
/// primitives with `MarginRow` and delete this file.
struct LedgerHeader: View {
    let title: String
    var subtitle: String? = nil
    var trailing: String? = nil
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
        layout {
            Text(title)
                .font(Theme.FontStyle.sans(15, weight: .medium))
                .foregroundStyle(Theme.Palette.ink2)
                .accessibilityAddTraits(.isHeader)
            if let subtitle {
                Text(subtitle)
                    .font(Theme.FontStyle.sans(13))
                    .foregroundStyle(Theme.Palette.fg3)
            }
            if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 8) }
            if let trailing {
                Text(trailing)
                    .font(Theme.FontStyle.mono(11))
                    .foregroundStyle(Theme.Palette.fg3)
            }
        }
        .padding(.horizontal, Theme.Spacing.md)
        .padding(.vertical, Theme.Spacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Formerly a one-pixel rule between rows. Rows now separate by space alone,
/// so this is a small gap.
struct LedgerRule: View {
    var body: some View {
        Color.clear.frame(height: 4)
    }
}

/// Cells laid out in rows of `columns` (one column at accessibility sizes),
/// separated by space. The last row may hold fewer cells.
struct LedgerGrid<Item: Identifiable, Cell: View>: View {
    let items: [Item]
    var columns = 2
    @ViewBuilder var cell: (Item) -> Cell
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var effectiveColumns: Int { dynamicTypeSize.isAccessibilitySize ? 1 : columns }

    private var rows: [[Item]] {
        stride(from: 0, to: items.count, by: effectiveColumns).map {
            Array(items[$0..<min($0 + effectiveColumns, items.count)])
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 0) {
                    ForEach(0..<effectiveColumns, id: \.self) { column in
                        Group {
                            if column < row.count { cell(row[column]) } else { Color.clear }
                        }
                        .padding(Theme.Spacing.md)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

extension View {
    /// Padded content, standalone or embedded in a group.
    @ViewBuilder
    func cardChrome(embedded: Bool, padding: CGFloat = Theme.Spacing.md) -> some View {
        if embedded { self.padding(padding) } else { self.glassCard(padding: padding) }
    }
}

/// Cards sharing one outline; callers place `LedgerRule()` between them.
struct LedgerGroup<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(spacing: 0, content: content)
            .glassCard(padding: 0)
    }
}
