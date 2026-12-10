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

    /// Opts the ground into scrubbing: a finger on it shows the reading for
    /// the day (or week) under it, and lifting hides it again.
    var scrub: Scrub?

    struct Scrub: Equatable {
        var readings: LandformReadings
        /// Holds the scrub on this unit with no finger (renders and previews).
        var frozenUnit: Int?

        init(readings: LandformReadings, frozenUnit: Int? = nil) {
            self.readings = readings
            self.frozenUnit = frozenUnit
        }
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.colorScheme) private var colorScheme
    @State private var drawn = false
    /// The unit under the finger.
    @State private var live: Int?
    /// The last unit shown, kept while the readout fades out.
    @State private var lastShown: Int?

    /// The unit being scrubbed, if any.
    private var active: Int? { scrub.flatMap { $0.frozenUnit ?? live } }

    var body: some View {
        if let shape {
            ZStack(alignment: .topLeading) {
                let area = shape.areaPath()
                // A neutral ground is a breath above the dark canvas (1.2:1),
                // too little for its ridge, which is the data, to show: there
                // the ridge carries a 1 pt rim in `ink3`. The coloured fills,
                // and the neutral one on a light page, define their own edge.
                let rimmed = fill == .ground && colorScheme == .dark
                // The rim stops short of a label the ridge runs through,
                // rather than striking through its letters.
                let labelGap = shape.averageY.flatMap { y in
                    averageLabel.map { averageLabelSpot($0, lineY: y, in: shape) }
                }.flatMap { $0.overlap == .straddling ? $0.rect.insetBy(dx: -Theme.Spacing.xxs, dy: 0) : nil }
                ZStack {
                    if rimmed {
                        area.fill(Theme.Palette.ink3)
                            .mask {
                                Rectangle().fill(Color.black)
                                    .overlay {
                                        if let labelGap {
                                            Path(labelGap).fill(Color.black).blendMode(.destinationOut)
                                        }
                                    }
                                    .compositingGroup()
                            }
                    }
                    area.offsetBy(dx: 0, dy: rimmed ? 1 : 0).fill(fill.color)
                }
                    .mask(alignment: .leading) {
                        Rectangle().frame(width: drawn ? shape.layout.size.width + 80 : 0)
                    }
                if let y = shape.averageY {
                    let line = Path { p in
                        p.move(to: CGPoint(x: 0, y: y))
                        p.addLine(to: CGPoint(x: shape.layout.size.width, y: y))
                    }
                    let dots = StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [0.1, 6])
                    Group {
                        line.stroke(Theme.Palette.ink3, style: dots)
                        // Where the line crosses the fill it is drawn darker.
                        line.stroke(fill.ruleColor, style: dots).clipShape(area)
                        if let averageLabel {
                            averageLabelView(averageLabel, lineY: y, area: area, in: shape)
                                .opacity(active == nil ? 1 : 0)
                                .animation(scrubAnimation(0.15, release: 0.25), value: active == nil)
                        }
                    }
                    .groundMark(bottom: y, barTop: shape.layout.barTop)
                }
                let dot = dotPoint(in: shape)
                if scrub != nil {
                    let height = max(0, shape.layout.size.height - dot.y)
                    Rectangle()
                        .fill(Theme.Palette.ink2)
                        .frame(width: 1, height: height)
                        .position(x: dot.x, y: dot.y + height / 2)
                        .animation(scrubAnimation(0.1, release: 0.25), value: active)
                        .opacity(active == nil ? 0 : 1)
                        .animation(scrubAnimation(0.15, release: 0.25), value: active == nil)
                }
                if showsDot {
                    Group {
                        Circle().fill(Theme.Palette.canvas).frame(width: 18, height: 18)
                            .position(dot)
                            .opacity(drawn ? 1 : 0)
                            .animation(scrubAnimation(0.1, release: 0.25), value: active)
                        Circle().fill(Theme.Palette.ink).frame(width: 14, height: 14)
                            .position(dot)
                            .opacity(drawn ? 1 : 0)
                            .animation(scrubAnimation(0.1, release: 0.25), value: active)
                    }
                    .groundMark(bottom: dot.y + 9, barTop: shape.layout.barTop)
                }
                if let scrub, let unit = active ?? lastShown,
                   let reading = scrub.readings.readings.first(where: { $0.unit == unit }) {
                    scrubReadout(reading, days: scrub.readings.days, in: shape)
                        .opacity(active == nil ? 0 : 1)
                        .animation(scrubAnimation(0.15, release: 0.25), value: active == nil)
                }
                if let startLabel {
                    label(startLabel, color: fill.labelColor, trailing: false,
                          top: shape.layout.size.height - labelInset - shape.layout.labelLift, in: shape)
                        .opacity(hairlineCrosses(startLabel, trailing: false, in: shape) ? 0 : 1)
                        .animation(scrubAnimation(0.15, release: 0.25), value: hairlineCrosses(startLabel, trailing: false, in: shape))
                        .groundFootLabel(lifted: shape.layout.labelLift > 0)
                }
                if let endLabel {
                    label(endLabel, color: fill.labelColor, trailing: true,
                          top: shape.layout.size.height - labelInset - shape.layout.labelLift, in: shape)
                        .opacity(hairlineCrosses(endLabel, trailing: true, in: shape) ? 0 : 1)
                        .animation(scrubAnimation(0.15, release: 0.25), value: hairlineCrosses(endLabel, trailing: true, in: shape))
                        .groundFootLabel(lifted: shape.layout.labelLift > 0)
                }
            }
            .frame(width: shape.layout.size.width, height: shape.layout.size.height, alignment: .topLeading)
            .overlay { scrubSurface(in: shape) }
            .sensoryFeedback(.selection, trigger: active) { _, new in new != nil }
            .onChange(of: active) { _, new in
                if let new { lastShown = new }
                noteForUITests(new)
            }
            .modifier(LandformAccessibility(summary: accessibilitySummary))
            .onAppear {
                if reduceMotion { drawn = true } else { withAnimation(.easeOut(duration: 0.9)) { drawn = true } }
            }
        }
    }

    // MARK: Scrubbing

    /// Tells the UI tests' probe what the readout shows, or that the finger lifted.
    private func noteForUITests(_ unit: Int?) {
        #if DEBUG
        guard UIFixtures.isOn else { return }
        let reading = unit.flatMap { unit in scrub?.readings.readings.first { $0.unit == unit } }
        UIProbe.shared.record("scrub", reading.map { "\($0.valueText) \($0.title)" } ?? "end")
        #endif
    }

    /// Where the dot sits: on the scrubbed unit's point of the ridge, else on
    /// the marked unit, else on now.
    private func dotPoint(in shape: LandformShape) -> CGPoint {
        if let scrub, let unit = active {
            return shape.ridgePoint(atUnit: unit, of: scrub.readings.days)
        }
        return mark.map { shape.ridgePoint(atUnit: $0.unit, of: $0.days) } ?? shape.nowPoint
    }

    /// Whether the scrub's hairline runs through the start or end label, which
    /// then steps aside while the finger is down.
    private func hairlineCrosses(_ text: String, trailing: Bool, in shape: LandformShape) -> Bool {
        guard let scrub, let unit = active else { return false }
        let font = UIFont.systemFont(ofSize: Theme.TypeRole.chartLabel.scaledSize(dynamicTypeSize), weight: .medium)
        let width = ceil((text as NSString).size(withAttributes: [.font: font]).width)
        let x = LandformReadings.x(ofUnit: unit, days: scrub.readings.days, layout: shape.layout)
        let lower = trailing ? trailingEdge - width : leadingEdge
        return x >= lower - 8 && x <= lower + width + 8
    }

    /// Fades in over `fade` seconds and out over `release`; none with Reduce Motion.
    private func scrubAnimation(_ fade: Double, release: Double) -> Animation? {
        reduceMotion ? nil : .easeOut(duration: active == nil ? release : fade)
    }

    @ViewBuilder
    private func scrubSurface(in shape: LandformShape) -> some View {
        if let scrub, scrub.frozenUnit == nil {
            let readings = scrub.readings
            LandformScrubSurface(
                // On the fill or a little above the ridge, so a touch on the
                // page's text over the empty canvas stays the page's.
                accepts: { point in point.y >= shape.ridgeY(at: point.x) - 16 },
                unitAt: { x in readings.reading(atX: x, layout: shape.layout)?.unit },
                onChange: { live = $0 })
            .allowsHitTesting(false)
        }
    }

    /// The reading as one line of type on the canvas just above the ridge near the finger,
    /// centered on the finger's unit but kept between the text edges.
    private func scrubReadout(_ reading: LandformReadings.Reading, days: Int, in shape: LandformShape) -> some View {
        let x = LandformReadings.x(ofUnit: reading.unit, days: days, layout: shape.layout)
        // The ridge's highest point within the readout's reach of the finger.
        let top = stride(from: x - 110, through: x + 110, by: 10)
            .map { shape.ridgeY(at: min(max($0, 0), shape.layout.size.width)) }.min() ?? shape.layout.size.height / 2
        return ScrubReadoutLayout(centerX: x, leading: leadingEdge, trailing: trailingEdge, bottom: top - 2) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(reading.figure)
                        .typeRole(.rowFigure)
                        .foregroundStyle(Theme.Palette.ink)
                    if let unit = reading.unitText {
                        Text(unit)
                            .typeRole(.rowUnit)
                            .foregroundStyle(Theme.Palette.ink2)
                    }
                }
                Text(reading.title)
                    .typeRole(.chartLabel)
                    .foregroundStyle(Theme.Palette.ink2)
            }
            .lineLimit(1)
            .fixedSize()
            .modifier(LandformReadoutAccessibility(shown: active != nil))
        }
        .frame(width: shape.layout.size.width, height: shape.layout.size.height, alignment: .topLeading)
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
        let spot = averageLabelSpot(text, lineY: lineY, in: shape)
        let placement = (x: spot.rect.minX, overlap: spot.overlap), top = spot.rect.minY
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

    /// Where the average label is drawn, and how it sits against the ridge.
    private func averageLabelSpot(_ text: String, lineY: CGFloat,
                                  in shape: LandformShape) -> (rect: CGRect, overlap: LandformShape.Overlap) {
        let size = LandformShape.chartLabelSize(text, dynamicTypeSize)
        let top = lineY - LandformShape.Layout.averageLabelRise(dynamicTypeSize)
        // It may rise by its own height: further and it would leave its rule.
        let placement = shape.averageLabelPlacement(width: size.width, top: top, height: size.height,
                                                    leading: leadingEdge, trailing: trailingEdge,
                                                    maxRise: size.height + Theme.Spacing.xs)
        return (CGRect(origin: CGPoint(x: placement.x, y: top - placement.rise), size: size), placement.overlap)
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
                    .position(x: layout.startX + CGFloat(index) * step, y: layout.size.height - centerFromBottom - layout.labelLift)
                    .accessibilityIdentifier("landform-day-label")
            }
        }
        .frame(width: layout.size.width, height: layout.size.height, alignment: .topLeading)
        .groundFootLabel(lifted: layout.labelLift > 0)
        .accessibilityHidden(!LandformUITestHooks.exposed)
    }
}

/// Fades a ground's foot labels as the ground sinks under its page, on a pane
/// whose foot a bar covers (`WholeRows.footLabelOpacity`).
private struct GroundFootLabel: ViewModifier {
    let lifted: Bool
    @Environment(\.groundSink) private var groundSink

    func body(content: Content) -> some View {
        content.opacity(WholeRows.footLabelOpacity(sunk: groundSink, lifted: lifted))
    }
}

/// Fades a mark that stands on a ground (its average and the dot on its last
/// reading) as the sinking ground carries it down to a tab bar
/// (`WholeRows.markOpacity`).
private struct GroundMark: ViewModifier {
    let bottom: CGFloat
    let barTop: CGFloat?
    @Environment(\.groundSink) private var groundSink

    func body(content: Content) -> some View {
        content.opacity(WholeRows.markOpacity(bottom: bottom, sunk: groundSink, barTop: barTop))
    }
}

extension View {
    /// Marks something drawn on a ground whose foot is `bottom` down the
    /// ground's frame: it is gone before a sinking ground carries it under
    /// the bar whose top is `barTop` (`LandformShape.Layout.barTop`).
    func groundMark(bottom: CGFloat, barTop: CGFloat?) -> some View {
        modifier(GroundMark(bottom: bottom, barTop: barTop))
    }

    /// Marks labels along a ground's foot: they fade out before a sinking
    /// ground carries them under a tab bar. `lifted` is whether the ground's
    /// labels were raised to clear one (`LandformShape.Layout.labelLift`).
    func groundFootLabel(lifted: Bool) -> some View { modifier(GroundFootLabel(lifted: lifted)) }
}

/// What the device-check UI tests (`DeviceChecksUITests`) read from a ground:
/// the ground itself, the scrub readout while a finger is down, and the day
/// labels. On only when the UI tests ask (`-COACH_UI_PROBES 1` with the
/// offline fixtures, DEBUG); otherwise a fixture run has the shipped
/// accessibility tree.
enum LandformUITestHooks {
    static var exposed: Bool {
        #if DEBUG
        UIFixtures.probesOn
        #else
        false
        #endif
    }
}

/// The ground as one accessibility element, or, for the UI tests, a container
/// that lets its readout through.
private struct LandformAccessibility: ViewModifier {
    let summary: String

    func body(content: Content) -> some View {
        if LandformUITestHooks.exposed {
            content
                .accessibilityElement(children: .contain)
                .accessibilityLabel(summary)
                .accessibilityIdentifier("landform")
        } else {
            content
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(summary)
        }
    }
}

/// The scrub readout as one element, named `landform-readout` only while a
/// finger is on the ground (it fades out afterwards, and SwiftUI keeps a faded
/// view in the tree, so the fading one is renamed).
private struct LandformReadoutAccessibility: ViewModifier {
    let shown: Bool

    func body(content: Content) -> some View {
        if LandformUITestHooks.exposed {
            content
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier(shown ? "landform-readout" : "landform-readout-fading")
        } else {
            content
        }
    }
}

/// Places its one child centered on `centerX`, moved in to stay between the
/// text edges, with its foot at `bottom`.
private struct ScrubReadoutLayout: Layout {
    var centerX: CGFloat
    var leading: CGFloat
    var trailing: CGFloat
    var bottom: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let child = subviews.first else { return }
        let size = child.sizeThatFits(.unspecified)
        let x = min(max(centerX - size.width / 2, leading), max(leading, trailing - size.width))
        let y = max(8, bottom - size.height)
        child.place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + y), anchor: .topLeading, proposal: .unspecified)
    }
}
