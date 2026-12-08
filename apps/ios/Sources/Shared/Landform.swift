import SwiftUI

/// The one distinctive shape on a screen: a smoothed, flat-filled area chart
/// that bleeds off the leading, trailing and bottom edges of its pane and
/// stops at the fold band. Reuse it for any series (recovery, weekly running
/// distance, anything else); only the fill changes.
///
/// It carries a dotted average line with a small label, an ink dot marking
/// "now" (or the selected point) with a canvas ring, and start and end labels
/// along the bottom. On first appearance the ridge draws in; nothing loops
/// afterwards, and Reduce Motion skips it.
///
/// Give it the frame to bleed across: the pane's height and the width up to
/// where it must stop (see `PaneGeometry.bleedTrailing`). Its text sits on the
/// pane's text edges (`leadingEdge`, `trailingEdge`).
struct Landform: View {
    /// What fills the ridge. Recovery states are fills only, never text.
    enum Fill: Equatable {
        case high, moderate, low
        /// Weekly running distance.
        case run
        /// Anything else.
        case ground

        /// The fill for a recovery score: 67 and up, 34 to 66, 33 and under.
        init(recoveryScore score: Double) {
            switch RecoveryZone(score: score) {
            case .primed: self = .high
            case .adequate: self = .moderate
            case .compromised: self = .low
            }
        }

        var color: Color {
            switch self {
            case .high: return Theme.Palette.stateHigh
            case .moderate: return Theme.Palette.stateModerate
            case .low: return Theme.Palette.stateLow
            case .run: return Theme.Palette.run
            case .ground: return Theme.Palette.ground
            }
        }

        /// Text and rules drawn on the fill. State fills are light in both
        /// appearances, so their labels stay dark.
        var labelColor: Color {
            switch self {
            case .high, .moderate, .low: return Theme.Palette.onState
            case .run: return .white.opacity(0.9)
            case .ground: return Theme.Palette.ink2
            }
        }

        var ruleColor: Color {
            switch self {
            case .high, .moderate, .low: return Theme.Palette.onStateRule
            case .run: return .white.opacity(0.5)
            case .ground: return Theme.Palette.ink3
            }
        }
    }

    let shape: LandformShape?
    var fill: Fill
    /// "Average 57": placed above the dotted line.
    var averageLabel: String?
    /// "Nov 8" and "Today".
    var startLabel: String?
    var endLabel: String?
    /// Text edges inside the frame.
    var leadingEdge: CGFloat
    var trailingEdge: CGFloat
    /// How far the start and end labels' tops sit above the bottom of the
    /// frame: 45 on a pane-high ground, less on a short plot.
    var labelInset: CGFloat = 45
    /// Puts the dot on this unit of a window of this many units instead of on
    /// the newest ("this session's week").
    var mark: Mark?
    /// False leaves the dot off (a marked week that is outside the window).
    var showsDot = true

    struct Mark: Equatable {
        var unit: Int
        var days: Int
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var drawn = false

    var body: some View {
        if let shape {
            ZStack(alignment: .topLeading) {
                let area = shape.areaPath()
                area.fill(fill.color)
                    .mask(alignment: .leading) {
                        Rectangle().frame(width: drawn ? shape.layout.size.width + 80 : 0)
                    }
                if let y = shape.averageY {
                    let line = Path { p in
                        p.move(to: CGPoint(x: 0, y: y))
                        p.addLine(to: CGPoint(x: shape.layout.size.width, y: y))
                    }
                    let dots = StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [0.1, 6])
                    line.stroke(Theme.Palette.ink3, style: dots)
                    // Where the line crosses the fill it is drawn darker.
                    line.stroke(fill.ruleColor, style: dots).clipShape(area)
                    if let averageLabel {
                        averageLabelView(averageLabel, lineY: y, area: area, in: shape)
                    }
                }
                let dot = mark.map { shape.ridgePoint(atUnit: $0.unit, of: $0.days) } ?? shape.nowPoint
                if showsDot {
                    Circle().fill(Theme.Palette.canvas).frame(width: 18, height: 18)
                        .position(dot)
                        .opacity(drawn ? 1 : 0)
                    Circle().fill(Theme.Palette.ink).frame(width: 14, height: 14)
                        .position(dot)
                        .opacity(drawn ? 1 : 0)
                }
                if let startLabel {
                    label(startLabel, color: fill.labelColor, trailing: false,
                          top: shape.layout.size.height - labelInset, in: shape)
                }
                if let endLabel {
                    label(endLabel, color: fill.labelColor, trailing: true,
                          top: shape.layout.size.height - labelInset, in: shape)
                }
            }
            .frame(width: shape.layout.size.width, height: shape.layout.size.height, alignment: .topLeading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilitySummary)
            .onAppear {
                if reduceMotion { drawn = true } else { withAnimation(.easeOut(duration: 0.9)) { drawn = true } }
            }
        }
    }

    /// A chart label on a text edge, `top` points from the top of the frame.
    private func label(_ text: String, color: Color, trailing: Bool, top: CGFloat, in shape: LandformShape) -> some View {
        Text(text)
            .typeRole(.chartLabel)
            .foregroundStyle(color)
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: trailing ? .trailing : .leading)
            .padding(.leading, trailing ? 0 : leadingEdge)
            .padding(.trailing, trailing ? shape.layout.size.width - trailingEdge : 0)
            .offset(y: top)
    }

    /// "Average 57" above the dotted line, colored for what is under it: `ink2`
    /// over the canvas, the fill's label color over the fill. Where the ridge
    /// runs through the label's usual place it moves to the nearest span that
    /// is clear; when there is none it is drawn twice, each half clipped to
    /// its side of the ridge.
    private func averageLabelView(_ text: String, lineY: CGFloat, area: Path, in shape: LandformShape) -> some View {
        let font = UIFont.systemFont(ofSize: Theme.TypeRole.chartLabel.scaledSize(dynamicTypeSize), weight: .medium)
        let width = ceil((text as NSString).size(withAttributes: [.font: font]).width)
        let height = ceil(font.lineHeight)
        let top = lineY - 22
        let placement = shape.averageLabelPlacement(width: width, top: top, height: height,
                                                    leading: leadingEdge, trailing: trailingEdge)
        return ZStack(alignment: .topLeading) {
            switch placement.overlap {
            case .clear:
                placedLabel(text, color: Theme.Palette.ink2, at: placement.x, top: top, frame: shape.layout.size)
            case .onFill:
                placedLabel(text, color: fill.labelColor, at: placement.x, top: top, frame: shape.layout.size)
            case .straddling:
                placedLabel(text, color: Theme.Palette.ink2, at: placement.x, top: top, frame: shape.layout.size)
                    .mask {
                        Rectangle().fill(Color.black)
                            .overlay { area.fill(Color.black).blendMode(.destinationOut) }
                            .compositingGroup()
                    }
                placedLabel(text, color: fill.labelColor, at: placement.x, top: top, frame: shape.layout.size)
                    .mask { area.fill(Color.black) }
            }
        }
        .frame(width: shape.layout.size.width, height: shape.layout.size.height, alignment: .topLeading)
    }

    /// The label at (`x`, `top`) inside a frame the size of the whole landform,
    /// so a mask made from the landform's own path lines up with it.
    private func placedLabel(_ text: String, color: Color, at x: CGFloat, top: CGFloat, frame: CGSize) -> some View {
        Text(text)
            .typeRole(.chartLabel)
            .foregroundStyle(color)
            .lineLimit(1)
            .fixedSize()
            .offset(x: x, y: top)
            .frame(width: frame.width, height: frame.height, alignment: .topLeading)
    }

    private var accessibilitySummary: String {
        [averageLabel, startLabel.map { "from \($0)" }, endLabel.map { "to \($0)" }]
            .compactMap { $0 }.joined(separator: ", ")
    }
}

/// One label per point of a landform, each centered on its point, in the
/// ground's own label color. For a short series (a week, five weeks of miles)
/// whose points run from 14 pt inside the leading text edge to 14 pt inside
/// the trailing one.
struct LandformPointLabels: View {
    let labels: [String]
    /// The layout the landform was made with: its `startX` and `nowX` are the first and last point.
    let layout: LandformShape.Layout
    let color: Color
    /// How far the labels' centers sit above the bottom of the frame.
    var centerFromBottom: CGFloat = 37.5

    var body: some View {
        let step = labels.count > 1 ? (layout.nowX - layout.startX) / CGFloat(labels.count - 1) : 0
        ZStack(alignment: .topLeading) {
            ForEach(Array(labels.enumerated()), id: \.offset) { index, label in
                Text(label)
                    .typeRole(.chartLabel)
                    .foregroundStyle(color)
                    .lineLimit(1)
                    .fixedSize()
                    .position(x: layout.startX + CGFloat(index) * step, y: layout.size.height - centerFromBottom)
            }
        }
        .frame(width: layout.size.width, height: layout.size.height, alignment: .topLeading)
        .accessibilityHidden(true)
    }
}
