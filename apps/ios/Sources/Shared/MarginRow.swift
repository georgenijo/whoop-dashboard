import SwiftUI

/// A figure in the margin and the words beside it. The only row of the
/// design system: no separator, background or icon, and a trailing chevron
/// only where the caller says it is a Settings-style navigation row.
///
/// The figure sits in a fixed left column (96 pt; 92 pt in portrait) and the
/// label and note beside it align on the figure's first baseline. A row is at
/// least 58 pt tall. Wrap it in a `Button` or `NavigationLink` with
/// `.buttonStyle(MarginRowButtonStyle())` to make it tappable.
///
/// Variants:
/// - `.date` as the figure, for logs and thread lists;
/// - several sessions of one sport on one day collapse into one row by the
///   caller ("Two runs, 7.21 mi");
/// - `emphasized` sets the label bold to mark a hard session (strain 10 and up).
struct MarginRow: View {
    enum Figure: Equatable {
        /// A measurement with an optional unit in `ink2` at 15 pt ("6.1 h").
        case value(String, unit: String? = nil)
        /// A date such as "Dec 3".
        case date(String)

        var text: String {
            switch self {
            case .value(let text, _), .date(let text): return text
            }
        }
        var unit: String? {
            if case .value(_, let unit) = self { return unit }
            return nil
        }
    }

    let figure: Figure
    let label: String
    var note: String?
    /// A hard session: the label is bold.
    var emphasized = false
    /// Label color; ink everywhere except run rows (`Theme.Palette.runText`).
    var labelColor: Color = Theme.Palette.ink
    var showsChevron = false
    /// Overrides the figure column width; by default 96, or 92 in portrait.
    var figureColumn: CGFloat?

    @Environment(\.paneGeometry) private var pane
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var column: CGFloat { figureColumn ?? pane?.figureColumn ?? 96 }
    private var minHeight: CGFloat { pane?.rowMinHeight ?? 58 }

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 0))
        layout {
            figureView
                .frame(width: dynamicTypeSize.isAccessibilitySize ? nil : column, alignment: .leading)
            VStack(alignment: .leading, spacing: 1) {
                Text(label)
                    .typeRole(.rowLabel)
                    .fontWeight(emphasized ? .bold : .semibold)
                    .foregroundStyle(labelColor)
                if let note {
                    Text(note)
                        .typeRole(.rowNote)
                        .foregroundStyle(Theme.Palette.ink2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.Palette.ink3)
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .topLeading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var figureView: some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(figure.text)
                .typeRole(.rowFigure)
                // A missing figure is a quiet dash, not a heavy mark.
                .foregroundStyle(figure.text == "—" ? Theme.Palette.ink3 : Theme.Palette.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            if let unit = figure.unit {
                Text(unit)
                    .typeRole(.rowUnit)
                    .foregroundStyle(Theme.Palette.ink2)
            }
        }
    }
}

/// Press feedback for a tappable `MarginRow`: a slight dim, no highlight box.
struct MarginRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.55 : 1)
    }
}
