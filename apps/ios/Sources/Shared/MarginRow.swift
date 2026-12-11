import SwiftUI
import UIKit

/// A figure in the margin and the words beside it. The only row of the
/// design system: no separator, background or icon, and a trailing chevron
/// only where the caller says it is a Settings-style navigation row.
///
/// The figure sits in a fixed left column (96 pt; 92 pt in portrait) and the
/// label and note beside it align on the figure's first baseline. A group
/// whose widest figure needs more than that ("10.85 mi", "15,418") widens the
/// column for all of its rows with `marginFigures(_:)`, so every label still
/// starts on one edge and no figure is squeezed against its label. A row is at
/// least 58 pt tall. Wrap it in a `Button` or `NavigationLink` with
/// `.buttonStyle(MarginRowButtonStyle())` to make it tappable.
///
/// Variants:
/// - `.date` as the figure, for logs and thread lists;
/// - `.day("6", "Sun")` as the figure, for the training log: a stacked
///   two-line date in a 52 pt column (48 in portrait) whose numeral's cap
///   height is level with the label's, and `.dayBlank` for the day's later
///   sessions;
/// - `trailing` puts quiet tabular metadata ("strain 18.3") at the row's
///   trailing edge on the label's line;
/// - several sessions of one sport on one day collapse into one row by the
///   caller ("Two runs, 7.21 mi");
/// - `emphasized` sets the label bold to mark a hard session (strain 10 and up).
struct MarginRow: View {
    enum Figure: Equatable {
        /// A measurement with an optional unit in `ink2` at 15 pt ("6.1 h").
        case value(String, unit: String? = nil)
        /// A date such as "Dec 3".
        case date(String)
        /// An empty figure column, for a day's later rows in a log: the
        /// label keeps the baseline the first row gave it.
        case blank
        /// A day of the month over its weekday ("6" over "Sun"), stacked in a
        /// narrow column so the two lines sit beside the label and note.
        case day(String, String)
        /// An empty day column, for a day's later sessions: the label lines
        /// up with the rows that carry the date.
        case dayBlank

        var text: String {
            switch self {
            case .value(let text, _), .date(let text), .day(let text, _): return text
            case .blank, .dayBlank: return " "
            }
        }
        var unit: String? {
            if case .value(_, let unit) = self { return unit }
            return nil
        }
        /// A stacked day figure (`.day` or `.dayBlank`): the row aligns on
        /// cap height instead of the first baseline.
        var isDay: Bool {
            switch self {
            case .day, .dayBlank: return true
            default: return false
            }
        }
    }

    let figure: Figure
    let label: String
    var note: String?
    /// A hard session: the label is bold.
    var emphasized = false
    /// A quiet row (an easy session, or something that has not happened yet):
    /// the label is regular weight instead of semibold.
    var quiet = false
    /// This row's series is the one a ground shows in front (a range whose
    /// recovery cannot be drawn): the label carries the ground's dot, small.
    var marked = false
    /// Figure color; ink, or `ink2` for a row about something that has not happened.
    var figureColor: Color = Theme.Palette.ink
    /// Label color; ink everywhere except run rows (`Theme.Palette.runText`).
    var labelColor: Color = Theme.Palette.ink
    /// Words after the label in regular weight and `suffixColor` ("Longest run yet").
    var labelSuffix: String?
    var suffixColor: Color = Theme.Palette.runText
    var showsChevron = false
    /// Truncates the note to this many lines; nil lets it wrap.
    var noteLineLimit: Int?
    /// Overrides the figure column width; by default 96, or 92 in portrait
    /// (52 and 48 for a `.day` figure).
    var figureColumn: CGFloat?
    /// Truncates the label to this many lines; nil lets it wrap.
    var labelLineLimit: Int?
    /// Overrides the row's minimum height (the pane's, usually 58). A list
    /// that spaces its rows itself passes 0.
    var minHeightOverride: CGFloat?
    /// Overrides the label weight (semibold, or bold when emphasized); a rest
    /// day sets it regular.
    var labelWeight: Font.Weight?
    /// Quiet metadata at the row's trailing edge, on the label's line ("strain 18.3").
    var trailing: String? = nil

    @Environment(\.paneGeometry) private var pane
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// The column its group measured for its widest figure (`marginFigures(_:)`).
    @Environment(\.marginFigureColumn) private var groupColumn

    private var column: CGFloat {
        if figure.isDay { return figureColumn ?? pane?.dayFigureColumn ?? 52 }
        let base = figureColumn ?? pane?.figureColumn ?? 96
        return max(base, groupColumn ?? 0)
    }
    private var minHeight: CGFloat { minHeightOverride ?? pane?.rowMinHeight ?? 58 }

    var body: some View {
        // Stacked at accessibility sizes: a figure sits close over its own
        // label, and the rows stand apart, so it never reads as the caption
        // of the row above.
        let stacked = dynamicTypeSize.isAccessibilitySize
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.Spacing.xxs))
            : AnyLayout(HStackLayout(alignment: figure.isDay ? .top : .firstTextBaseline, spacing: 0))
        // A day figure and the label meet on cap height: whichever's cap sits
        // higher moves down by the difference.
        let capOffset = (figure.isDay && !dynamicTypeSize.isAccessibilitySize) ? Self.dayCapOffset(dynamicTypeSize) : 0
        layout {
            figureView
                .padding(.top, max(0, capOffset))
                // The figure never touches the words: it keeps a gutter inside
                // its column, and a long one ("15,418") shrinks to leave it.
                .padding(.trailing, dynamicTypeSize.isAccessibilitySize || figure.isDay ? 0 : Self.figureGutter)
                .frame(width: dynamicTypeSize.isAccessibilitySize ? nil : column, alignment: .leading)
            VStack(alignment: .leading, spacing: 1) {
                firstLine
                if let note {
                    Text(note)
                        .typeRole(.rowNote)
                        .foregroundStyle(Theme.Palette.ink2)
                        // At accessibility sizes a note is never cut: "By
                        // Coach, active, updated…" lost the half that matters.
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : noteLineLimit)
                }
            }
            .padding(.top, max(0, -capOffset))
            .frame(maxWidth: .infinity, alignment: .leading)
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: scaled(13), weight: .semibold))
                    .foregroundStyle(Theme.Palette.ink3)
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .topLeading)
        .padding(.bottom, stacked ? Theme.Spacing.md : 0)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// The label, with the trailing metadata at the row's end when the caller
    /// gives it.
    @ViewBuilder private var firstLine: some View {
        if let trailing {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                styledLabel
                    .layoutPriority(1)
                Spacer(minLength: 8)
                Text(trailing)
                    .font(.system(size: scaled(Self.trailingSize), weight: .medium, design: .rounded).monospacedDigit())
                    .foregroundStyle(Theme.Palette.ink2)
                    .lineLimit(1)
                    .fixedSize()
            }
        } else {
            styledLabel
        }
    }

    private var styledLabel: some View {
        labelText
            .typeRole(.rowLabel)
            .lineLimit(labelLineLimit)
    }

    private var labelText: Text {
        let main = Text(label)
            .fontWeight(labelWeight ?? (emphasized ? .bold : (quiet ? .regular : .semibold)))
            .foregroundColor(labelColor)
        let named = marked ? main + Text("  ") + Self.mark : main
        guard let labelSuffix else { return named }
        return named + Text(" ") + Text(labelSuffix).fontWeight(.regular).foregroundColor(suffixColor)
    }

    /// The ground's dot at a row label's size.
    private static let mark = Text(Image(systemName: "circle.fill"))
        .font(.system(size: 6))
        .baselineOffset(3)
        .foregroundColor(Theme.Palette.ink)
        .accessibilityLabel("shown on the ground")

    @ViewBuilder private var figureView: some View {
        switch figure {
        case .day(let number, let weekday):
            dayBlock(number: number, weekday: weekday)
        case .dayBlank:
            // The same block, invisible, so the label sits where a dated row's does.
            dayBlock(number: "00", weekday: "Mon")
                .hidden()
                .accessibilityHidden(true)
        case .value, .date, .blank:
            valueFigure
        }
    }

    private var valueFigure: some View {
        HStack(alignment: .firstTextBaseline, spacing: Self.unitGap) {
            Text(figure.text)
                .typeRole(.rowFigure)
                // A missing figure is a quiet dash, not a heavy mark.
                .foregroundStyle(figure == .blank ? Color.clear : (figure.text == "—" ? Theme.Palette.ink3 : figureColor))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .accessibilityHidden(figure == .blank)
            if let unit = figure.unit {
                Text(unit)
                    .typeRole(.rowUnit)
                    .foregroundStyle(Theme.Palette.ink2)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
    }

    // MARK: Figure column

    /// The space between a value and its unit.
    static let unitGap: CGFloat = 3
    /// A measured column never takes more than this share of the row: past
    /// it the figure shrinks instead, so the words keep most of the measure.
    static let widestColumnShare: CGFloat = 0.46

    /// How wide `figure` is drawn with its unit and the gutter after it, at
    /// a text size: the column it needs to stand clear of its label.
    static func figureWidth(_ figure: Figure, _ dynamicTypeSize: DynamicTypeSize) -> CGFloat {
        guard case .value(let text, let unit) = figure, !text.isEmpty else { return 0 }
        let role = Theme.TypeRole.rowFigure
        let size = role.scaledSize(dynamicTypeSize)
        let base = UIFont.monospacedDigitSystemFont(ofSize: size, weight: .medium)
        let font = base.fontDescriptor.withDesign(.rounded).map { UIFont(descriptor: $0, size: size) } ?? base
        var width = (text as NSString).size(withAttributes: [.font: font]).width + role.tracking * CGFloat(text.count)
        if let unit, !unit.isEmpty {
            let unitRole = Theme.TypeRole.rowUnit
            let unitFont = UIFont.systemFont(ofSize: unitRole.scaledSize(dynamicTypeSize), weight: .medium)
            width += unitGap + (unit as NSString).size(withAttributes: [.font: unitFont]).width
        }
        return ceil(width) + figureGutter
    }

    /// The column a group of rows shares: `base` (the pane's 96 pt), or as
    /// wide as the group's widest figure when that needs more, up to
    /// `widestColumnShare` of `rowWidth`.
    static func figureColumn(for figures: [Figure], base: CGFloat, rowWidth: CGFloat,
                             dynamicTypeSize: DynamicTypeSize) -> CGFloat {
        let widest = figures.map { figureWidth($0, dynamicTypeSize) }.max() ?? 0
        let ceiling = max(base, (rowWidth * widestColumnShare).rounded(.down))
        return min(max(base, widest), ceiling)
    }

    // MARK: Day figure

    /// The stacked date: rounded semibold numeral over a medium weekday,
    /// both centered in a 38 pt box at the column's leading edge.
    /// Clear space between a value figure (and its unit) and the label column.
    static let figureGutter: CGFloat = Theme.Spacing.xs
    static let dayNumberSize: CGFloat = 21
    static let weekdaySize: CGFloat = 11.5
    static let dayBlockWidth: CGFloat = 38
    static let trailingSize: CGFloat = 14

    private func dayBlock(number: String, weekday: String) -> some View {
        VStack(alignment: .center, spacing: 1) {
            Text(number)
                .font(.system(size: scaled(Self.dayNumberSize), weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(figureColor)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(weekday)
                .font(.system(size: scaled(Self.weekdaySize), weight: .medium))
                .foregroundStyle(Theme.Palette.ink2)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(width: dynamicTypeSize.isAccessibilitySize ? nil : Self.dayBlockWidth, alignment: .center)
        .accessibilityElement(children: .combine)
    }

    /// How far the day block's numeral cap sits above the label's cap when
    /// both frames start at the same top; negative when the label's is higher.
    /// The row pads whichever is higher down by this much.
    static func dayCapOffset(_ dynamicTypeSize: DynamicTypeSize) -> CGFloat {
        let role = Theme.TypeRole.rowLabel
        let label = role.uiFont(pointSize: role.scaledSize(dynamicTypeSize))
        let labelCapTop = role.extraLeading(dynamicTypeSize) / 2 + label.ascender - label.capHeight
        let number = roundedUIFont(size: scaled(dayNumberSize, dynamicTypeSize), weight: .semibold)
        let numberCapTop = number.ascender - number.capHeight
        return labelCapTop - numberCapTop
    }

    /// A size from the design at the window's density, scaled with Dynamic
    /// Type on the body curve, the curve the label follows, so the two keep
    /// their proportion.
    static func scaled(_ size: CGFloat, _ dynamicTypeSize: DynamicTypeSize) -> CGFloat {
        UIFontMetrics(forTextStyle: .body).scaledValue(
            for: Theme.TypeScale.size(size), compatibleWith: UITraitCollection(preferredContentSizeCategory: dynamicTypeSize.uiCategory))
    }

    private func scaled(_ size: CGFloat) -> CGFloat { Self.scaled(size, dynamicTypeSize) }

    private static func roundedUIFont(size: CGFloat, weight: UIFont.Weight) -> UIFont {
        let base = UIFont.systemFont(ofSize: size, weight: weight)
        guard let descriptor = base.fontDescriptor.withDesign(.rounded) else { return base }
        return UIFont(descriptor: descriptor, size: size)
    }
}

private struct MarginFigureColumnKey: EnvironmentKey {
    static let defaultValue: CGFloat? = nil
}

extension EnvironmentValues {
    /// The figure column a group of `MarginRow`s shares, measured from its
    /// widest figure; nil leaves each row its pane's column.
    var marginFigureColumn: CGFloat? {
        get { self[MarginFigureColumnKey.self] }
        set { self[MarginFigureColumnKey.self] = newValue }
    }
}

/// Measures a group's figures and hands every `MarginRow` under it one column.
private struct MarginFigures: ViewModifier {
    let figures: [MarginRow.Figure]
    /// The rows' width; nil takes the pane's text column.
    var rowWidth: CGFloat?
    var base: CGFloat?
    @Environment(\.paneGeometry) private var pane
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    func body(content: Content) -> some View {
        let width = rowWidth ?? pane?.rightWidth ?? pane?.leftWidth ?? 320
        let column = dynamicTypeSize.isAccessibilitySize ? nil : MarginRow.figureColumn(
            for: figures, base: base ?? pane?.figureColumn ?? 96, rowWidth: width, dynamicTypeSize: dynamicTypeSize)
        content.environment(\.marginFigureColumn, column)
    }
}

extension View {
    /// Gives the `MarginRow`s under this view one figure column, wide enough
    /// for the widest of `figures`: list every figure the group shows, so
    /// their labels start on one edge.
    func marginFigures(_ figures: [MarginRow.Figure], rowWidth: CGFloat? = nil, base: CGFloat? = nil) -> some View {
        modifier(MarginFigures(figures: figures, rowWidth: rowWidth, base: base))
    }
}

/// Press feedback for a tappable `MarginRow`: a slight dim, no highlight box.
struct MarginRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.55 : 1)
    }
}
