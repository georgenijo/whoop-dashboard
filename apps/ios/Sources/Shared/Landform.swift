import SwiftUI

/// The one distinctive shape on a screen: a smoothed area chart with fine contours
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
        /// A range's neutrals a step nearer and a step farther than `ground`:
        /// the series in front when it is not recovery, and the farthest ridge.
        case near, far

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
            case .near: return Theme.Palette.groundNear
            case .far: return Theme.Palette.groundFar
            }
        }

        /// A neutral is close to the dark canvas (1.2:1 at most), too little
        /// for its ridge, which is the data, to show: there it carries a rim.
        var isNeutral: Bool { self == .ground || self == .near || self == .far }

        /// Text and rules drawn on the fill. State fills are light in both
        /// appearances, so their labels stay dark.
        var labelColor: Color {
            switch self {
            case .high, .moderate, .low: return Theme.Palette.onState
            case .run: return .white.opacity(0.9)
            case .near: return Theme.Palette.onGroundNear
            case .ground, .far: return Theme.Palette.ink2
            }
        }

        var ruleColor: Color {
            switch self {
            case .high, .moderate, .low: return Theme.Palette.onStateRule
            case .run: return .white.opacity(0.5)
            case .ground, .near, .far: return Theme.Palette.ink3
            }
        }
    }

    /// Another series standing behind the ridge, on its own scale. It carries
    /// a name and never a number: its heights cannot be read against the
    /// front ridge's average line. Its fill is a neutral (`ground`, then
    /// `far`), so the labels above the front ridge read on it as on the canvas.
    struct Ridge: Equatable {
        /// Shown in the chart key and scrub readout ("Sleep").
        var name: String?
        var shape: LandformShape
        var fill: Fill
        /// Shared by the line, chart key and scrub marker. Nil keeps ink.
        var tint: Color?
    }

    let shape: LandformShape?
    var fill: Fill
    /// A range: up to two more series behind the ridge, the nearest first,
    /// each made on a layout that stands higher than the one in front of it
    /// (`LandformShape.Layout.ridge(depth:)`). Only the front ridge has an
    /// average line, a dot and readings. Empty draws the one ridge as ever.
    var ridges: [Ridge] = []
    /// "Average 57": placed above the dotted line.
    var averageLabel: String?
    /// "Nov 8" and "Today".
    var startLabel: String?
    var endLabel: String?
    /// Today uses the same key at every width, independent of ridge crossings.
    struct SeriesKey {
        let name: String
        let tint: Color
        let top: CGFloat
    }
    var seriesKey: SeriesKey?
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
    /// A range's reading is written between the leading text edge and here;
    /// nil is the trailing text edge. Portrait keeps it to its leading
    /// column, which is the one with room over the ground.
    var readoutTrailing: CGFloat?
    /// The lowest the page's own text reaches over the ground, down the
    /// frame. A range's reading puts its day on a line of its own when that
    /// leaves it the height. Nil is room.
    var readoutCeiling: CGFloat?
    /// Told when a finger goes down on the ground and when it lifts, so the
    /// page can clear the room a range's reading stands in.
    var onScrubbing: ((Bool) -> Void)?

    struct Scrub: Equatable {
        var readings: LandformReadings
        /// Holds the scrub on this unit with no finger (renders and previews).
        var frozenUnit: Int?
        /// On a range: the hills behind answer the finger too. Nil reads the
        /// ridge in front alone, as one landform does.
        var range: Range?

        struct Range: Equatable {
            /// The series in front ("Recovery"), for a line that names every hill.
            var frontName: String
            /// Its hue under a finger, as `Ridge.tint`: recovery's state color.
            var frontTint: Color
            /// The readings of each ridge behind, in `ridges`' order.
            var behind: [LandformReadings]
        }

        init(readings: LandformReadings, frozenUnit: Int? = nil, range: Range? = nil) {
            self.readings = readings
            self.frozenUnit = frozenUnit
            self.range = range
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

    /// How the hills behind answer a finger; nil on one ridge, which reads alone.
    private var rangeScrub: Scrub.Range? {
        let behind = min(ridges.count, LandformShape.maximumRidgesBehind)
        return scrub?.range.flatMap { behind > 0 && $0.behind.count >= behind ? $0 : nil }
    }

    var body: some View {
        #if DEBUG
        let _ = FrameRateProbe.shared.noteLandformBody()
        #endif
        if let shape {
            ZStack(alignment: .topLeading) {
                let behind = Array(ridges.prefix(LandformShape.maximumRidgesBehind))
                let range = rangeScrub
                let scrubbing = active != nil
                let derived = derivedGeometry(shape: shape, behind: behind, range: range)
                let area = derived.area
                let averageSpot = derived.averageSpot
                let marks = range.flatMap { range in
                    (active ?? lastShown).map { scrubMarks(range, unit: $0, behind: behind, in: shape, derived: derived) }
                }
                // The scrub readout replaces the labels while a finger is down.
                let labelled = !(scrubbing && range != nil)
                // The rim stops short of a label the ridge runs through,
                // rather than striking through its letters.
                let labelGap = averageSpot.flatMap {
                    labelled && $0.overlap == .straddling ? $0.rect.insetBy(dx: -Theme.Spacing.xxs, dy: 0) : nil
                }
                ZStack {
                    ForEach(Array(behind.enumerated().reversed()), id: \.offset) { idx, ridge in
                        derived.behindAreas[idx].fill(ridge.fill.color)
                            .overlay {
                                contours(in: derived.behindAreas[idx], ridge: derived.behindLines[idx], fill: ridge.fill)
                            }
                    }
                    // In front, a state fill is its own hue; a neutral one (sleep leading) takes its line too.
                    // A selected day of another colour turns the ground to it.
                    layer(area, ridge: derived.ridge, fill: fill, gaps: labelGap.map { [$0] } ?? [],
                          tint: fill.isNeutral ? (seriesKey?.tint ?? range?.frontTint) : nil, lit: scrubbing || seriesKey != nil)
                        .animation(.easeInOut(duration: 0.35), value: fill)
                    ForEach(behind.indices, id: \.self) { index in
                        let path = derived.behindLines[index]
                        // The thin outline keeps the line distinct on a bright recovery fill.
                        path.stroke(Theme.Palette.canvas.opacity(0.8), lineWidth: 3)
                        path.stroke(behind[index].tint ?? Theme.Palette.ink, lineWidth: 1.6)
                    }
                }
                    .clipShape(LandformRevealClip(width: drawn ? shape.layout.size.width + 80 : 0))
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
                            averageLabelView(averageLabel, spot: averageSpot, lineY: y, area: area, in: shape)
                                .opacity(active == nil ? 1 : 0)
                                .animation(scrubAnimation(0.15, release: 0.25), value: active == nil)
                        }
                    }
                    .groundMark(bottom: y, barTop: shape.layout.barTop)
                }
                if let key = seriesKey, averageLabel == nil {
                    legend(key, behind: behind)
                        .opacity(scrubbing ? 0 : 1)
                }
                let dot = dotPoint(in: shape)
                if scrub != nil {
                    // On a range the hairline starts at the highest dot.
                    let top = scrubbing ? min(dot.y, marks?.top ?? dot.y) : dot.y
                    let height = max(0, shape.layout.size.height - top)
                    Rectangle()
                        .fill(Theme.Palette.ink2)
                        .frame(width: 1, height: height)
                        .position(x: dot.x, y: top + height / 2)
                        .animation(scrubAnimation(0.1, release: 0.25), value: active)
                        .opacity(active == nil ? 0 : 1)
                        .animation(scrubAnimation(0.15, release: 0.25), value: active == nil)
                }
                if let marks {
                    // A dot on every hill that has a reading that day, in the hill's hue.
                    ForEach(Array(marks.beads.enumerated()), id: \.offset) { index, bead in
                        if let bead {
                            ZStack {
                                Circle().fill(Theme.Palette.canvas).frame(width: Self.beadRing, height: Self.beadRing)
                                Circle().fill(behind[index].tint ?? Theme.Palette.ink)
                                    .frame(width: Self.bead, height: Self.bead)
                            }
                            .position(bead)
                            .animation(scrubAnimation(0.1, release: 0.25), value: active)
                            .opacity(scrubbing ? 1 : 0)
                            .animation(scrubAnimation(0.15, release: 0.25), value: scrubbing)
                            .groundMark(bottom: bead.y + Self.beadRing / 2, barTop: shape.layout.barTop)
                        }
                    }
                }
                if showsDot {
                    // Its x is what animates, so a change of day carries the dot
                    // along the ridge; with Reduce Motion it jumps. Under a finger on
                    // a range it takes its hill's hue, as the dots behind do.
                    RidgeDot(x: dot.x, shape: shape, tint: seriesKey?.tint ?? range?.frontTint, tinted: scrubbing || seriesKey != nil, compact: seriesKey != nil)
                        .opacity(drawn ? 1 : 0)
                        .animation(scrubAnimation(0.1, release: 0.25), value: active)
                        .animation(scrubAnimation(0.15, release: 0.25), value: scrubbing)
                        .transaction { if reduceMotion { $0.animation = nil } }
                }
                if let scrub, let unit = active ?? lastShown,
                   let reading = scrub.readings.reading(forUnit: unit) {
                    Group {
                        if let range, let marks {
                            rangeLine(reading, range: range, marks: marks, behind: behind, in: shape)
                        } else {
                            scrubReadout(reading, days: scrub.readings.days, in: shape)
                        }
                    }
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
            .onChange(of: active != nil) { _, down in onScrubbing?(down) }
            .modifier(LandformAccessibility(summary: accessibilitySummary))
            .onAppear {
                if reduceMotion { drawn = true } else { withAnimation(.easeOut(duration: 0.9)) { drawn = true } }
            }
        }
    }

    // MARK: A range

    /// How much of a ridge's edge takes its hue while a finger is down.
    private static let litRim: CGFloat = 1.5

    /// One ridge's fill. A neutral on the dark canvas is drawn a point lower
    /// over the same area in `ink3`, which leaves a 1 pt rim along its ridge;
    /// the rim stops at `gaps`. The coloured fills, and a neutral on a light
    /// page, define their own edge. While a finger is down (`lit`) a ridge
    /// with a `tint` wears it along its edge, in either appearance, so the
    /// hill can be matched to its reading.
    private func layer(_ area: Path, ridge: Path, fill: Fill, gaps: [CGRect], tint: Color? = nil, lit: Bool = false) -> some View {
        let rimmed = fill.isNeutral && colorScheme == .dark
        let top: CGFloat = rimmed ? 1 : 0
        return ZStack {
            if rimmed {
                area.fill(Theme.Palette.ink3).clippedOutside(gaps)
            }
            if let tint {
                area.offsetBy(dx: 0, dy: top - Self.litRim).fill(tint).clippedOutside(gaps)
                    .opacity(lit ? 1 : 0)
                    .animation(scrubAnimation(0.15, release: 0.25), value: lit)
            }
            let face = area.offsetBy(dx: 0, dy: top)
            face.fill(fill.color)
                .overlay { contours(in: face, ridge: ridge, fill: fill) }
        }
    }

    private func contours(in area: Path, ridge: Path, fill: Fill) -> some View {
        LandformContours(area: area, ridge: ridge, neutral: fill.isNeutral, dark: colorScheme == .dark)
            .equatable()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private struct DerivedGeometry {
        var area: Path
        var ridge: Path
        var behindAreas: [Path]
        var behindLines: [Path]
        var averageSpot: (rect: CGRect, overlap: LandformShape.Overlap)?
        var rangeLayout: RangeLayout?

        struct RangeLayout {
            var rail: CGFloat
            var line: RangeScrubLayout.Line
            var frontWidthNamed: CGFloat
            var frontWidthUnnamed: CGFloat
            var behindWidths: [CGFloat]
        }
    }

    private struct DerivedKey: Equatable {
        var shape: LandformShape
        var behindShapes: [LandformShape]
        var behindNames: [String?]
        var averageLabel: String?
        var leadingEdge: CGFloat
        var trailingEdge: CGFloat
        var dynamicTypeSize: DynamicTypeSize
        var density: Theme.Density
        var readoutTrailing: CGFloat?
        var readoutCeiling: CGFloat?
        var scrubReadings: LandformReadings?
        var rangeFrontName: String?
        var rangeBehindReadings: [LandformReadings]?
    }

    private static let derivedLock = NSLock()
    private static var derivedEntries: [(key: DerivedKey, value: DerivedGeometry)] = []

    private func derivedGeometry(shape: LandformShape, behind: [Ridge], range: Scrub.Range?) -> DerivedGeometry {
        let key = DerivedKey(
            shape: shape,
            behindShapes: behind.map(\.shape),
            behindNames: behind.map(\.name),
            averageLabel: averageLabel,
            leadingEdge: leadingEdge,
            trailingEdge: trailingEdge,
            dynamicTypeSize: dynamicTypeSize,
            density: Theme.TypeScale.shared.density,
            readoutTrailing: readoutTrailing,
            readoutCeiling: readoutCeiling,
            scrubReadings: range == nil ? nil : scrub?.readings,
            rangeFrontName: range?.frontName,
            rangeBehindReadings: range?.behind
        )
        Self.derivedLock.lock()
        if let hit = Self.derivedEntries.first(where: { $0.key == key }) {
            Self.derivedLock.unlock()
            return hit.value
        }
        Self.derivedLock.unlock()

        let area = shape.areaPath()
        let behindAreas = behind.map { $0.shape.areaPath() }
        let averageSpot = shape.averageY.flatMap { y in
            averageLabel.map { averageLabelSpot($0, lineY: y, in: shape) }
        }
        let rangeLayout: DerivedGeometry.RangeLayout? = range.map { range in
            let trailing = readoutTrailing ?? trailingEdge
            let crest = stride(from: max(leadingEdge, 0), through: max(leadingEdge, trailing), by: 10)
                .map { crestY(at: $0, in: shape) }.min() ?? shape.layout.size.height / 2
            let baseRail = crest - Self.railGap
            let (figure, day) = Self.readingHeights(dynamicTypeSize)
            let room = readoutCeiling.map { baseRail - $0 - Self.ceilingGap } ?? .infinity
            let frontUnnamed = itemWidth(scrub?.readings, name: nil)
            let frontNamed = itemWidth(scrub?.readings, name: range.frontName)
            let behindWidths = behind.indices.map { itemWidth(range.behind[$0], name: behind[$0].name) }
            let dayWidth = scrub?.readings.readings.map { LandformShape.chartLabelSize($0.title, dynamicTypeSize).width }.max() ?? 0
            let line = RangeScrubLayout.line(
                front: frontUnnamed, frontName: frontNamed - frontUnnamed,
                behind: behindWidths, day: dayWidth,
                width: trailing - leadingEdge, tall: room >= figure + day)
            let height = figure + (line.dayAbove ? day : 0)
            let rail = room < height ? crest - 2 : baseRail
            return DerivedGeometry.RangeLayout(
                rail: rail, line: line,
                frontWidthNamed: frontNamed, frontWidthUnnamed: frontUnnamed,
                behindWidths: behindWidths)
        }
        let result = DerivedGeometry(area: area, ridge: shape.ridgePath(), behindAreas: behindAreas,
                                     behindLines: behind.map { $0.shape.ridgePath() }, averageSpot: averageSpot,
                                     rangeLayout: rangeLayout)
        Self.derivedLock.lock()
        if Self.derivedEntries.count >= 16 { Self.derivedEntries.removeFirst() }
        Self.derivedEntries.append((key, result))
        Self.derivedLock.unlock()
        return result
    }

    private func legend(_ key: SeriesKey, behind: [Ridge]) -> some View {
        HStack(spacing: 16) {
            legendItem(key.name, tint: key.tint)
            ForEach(behind.indices, id: \.self) { index in
                if let name = behind[index].name {
                    legendItem(name, tint: behind[index].tint ?? Theme.Palette.ink)
                }
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .frame(width: max(0, trailingEdge - leadingEdge), alignment: .leading)
        .offset(x: leadingEdge, y: key.top - LandformShape.Layout.averageLabelRise(dynamicTypeSize))
    }

    private func legendItem(_ name: String, tint: Color) -> some View {
        HStack(spacing: 5) {
            Capsule().fill(tint).frame(width: 14, height: 3)
            Text(name).typeRole(.chartLabel).foregroundStyle(Theme.Palette.ink)
        }
    }

    /// Y of the highest ridge at `x`: the front one's, or one behind it.
    private func crestY(at x: CGFloat, in shape: LandformShape) -> CGFloat {
        ridges.prefix(LandformShape.maximumRidgesBehind).reduce(shape.ridgeY(at: x)) { min($0, $1.shape.ridgeY(at: x)) }
    }

    // MARK: A range under a finger

    /// The dot on a ridge behind, and the canvas ring around it: smaller than
    /// the one on the ridge in front (14 in 18). The mark beside a reading is
    /// the same dot.
    private static let bead: CGFloat = 8
    private static let beadRing: CGFloat = 12
    /// Between a reading's mark and its figure, and its figure and its name.
    private static let lineMarkGap: CGFloat = 5
    private static let lineNameGap: CGFloat = 4
    /// Between the day and the readings under it.
    private static let lineDayGap: CGFloat = 2
    /// Between the reading's foot and the highest ridge, and between its
    /// head and the page's text.
    private static let railGap: CGFloat = 5
    private static let ceilingGap: CGFloat = 4

    /// What a finger on a range shows at one unit, and where.
    private struct ScrubMarks {
        /// X of the hairline.
        var x: CGFloat
        /// The day's reading on each ridge behind; nil on a day it has none.
        var readings: [LandformReadings.Reading?]
        /// A dot on each line with a reading.
        var beads: [CGPoint?]
        /// Top of the hairline: the highest dot.
        var top: CGFloat
        /// Foot of the reading written above the range.
        var rail: CGFloat
        /// How that reading is set between its edges.
        var line: RangeScrubLayout.Line
        var frontWidth: CGFloat
        var behindWidths: [CGFloat]
    }

    private func scrubMarks(_ range: Scrub.Range, unit: Int, behind: [Ridge], in shape: LandformShape,
                            derived: DerivedGeometry) -> ScrubMarks {
        let x = LandformReadings.x(ofUnit: unit, days: scrub?.readings.days ?? 1, layout: shape.layout)
        let front = shape.ridgeY(at: x)
        let readings = behind.indices.map { index in range.behind[index].reading(forUnit: unit) }
        let beads = behind.indices.map { index -> CGPoint? in
            guard readings[index] != nil else { return nil }
            return CGPoint(x: x, y: behind[index].shape.ridgeY(at: x))
        }
        let layout = derived.rangeLayout!
        let frontWidth = layout.line.namesFront ? layout.frontWidthNamed : layout.frontWidthUnnamed
        return ScrubMarks(x: x, readings: readings, beads: beads,
                          top: min(front, beads.compactMap { $0?.y }.min() ?? front),
                          rail: layout.rail, line: layout.line,
                          frontWidth: frontWidth, behindWidths: layout.behindWidths)
    }

    /// How the reading is set between its edges, from the widest it can be
    /// on any day of the window.
    private func linePlan(_ range: Scrub.Range, behind: [Ridge], width: CGFloat, tall: Bool) -> RangeScrubLayout.Line {
        let front = itemWidth(scrub?.readings, name: nil)
        return RangeScrubLayout.line(
            front: front, frontName: itemWidth(scrub?.readings, name: range.frontName) - front,
            behind: behind.indices.map { itemWidth(range.behind[$0], name: behind[$0].name) },
            day: scrub?.readings.readings.map { LandformShape.chartLabelSize($0.title, dynamicTypeSize).width }.max() ?? 0,
            width: width, tall: tall)
    }

    /// A reading written above a range is the row figure's face at 20 of its
    /// 28 points, so that three of them and their names stand in one line.
    private var readingSize: CGFloat { Self.readingSize(dynamicTypeSize) }

    private static func readingSize(_ dynamicTypeSize: DynamicTypeSize) -> CGFloat {
        Theme.TypeRole.rowFigure.scaledSize(dynamicTypeSize) * 20 / 28
    }

    /// Height of the line of readings, and of the day on a line of its own over it.
    private static func readingHeights(_ dynamicTypeSize: DynamicTypeSize) -> (figure: CGFloat, day: CGFloat) {
        (ceil(Theme.TypeRole.rowFigure.uiFont(pointSize: readingSize(dynamicTypeSize)).lineHeight),
         LandformShape.chartLabelSize("0", dynamicTypeSize).height + lineDayGap)
    }

    /// The height a range's whole reading (the day over every hill's figure)
    /// needs between the page's text and the highest ridge.
    static func rangeReadingClearance(_ dynamicTypeSize: DynamicTypeSize) -> CGFloat {
        let heights = readingHeights(dynamicTypeSize)
        return ceilingGap + heights.day + heights.figure + railGap
    }

    private func readingFigure(_ reading: LandformReadings.Reading) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: reading.unitText == "%" ? 1 : 3) {
            Text(reading.figure)
                .font(.system(size: readingSize, weight: .medium, design: .rounded).monospacedDigit())
                .foregroundStyle(Theme.Palette.ink)
            if let unit = reading.unitText {
                Text(unit)
                    .typeRole(.chartLabel)
                    .foregroundStyle(Theme.Palette.ink2)
            }
        }
    }

    /// Width of the widest reading of a series.
    private func slot(_ readings: LandformReadings?) -> CGFloat {
        let font = Theme.TypeRole.rowFigure.uiFont(pointSize: readingSize)
        return readings?.readings.map { reading -> CGFloat in
            let figure = ceil((reading.figure as NSString).size(withAttributes: [.font: font]).width)
            guard let unit = reading.unitText else { return figure }
            return figure + (unit == "%" ? 1 : 3) + LandformShape.chartLabelSize(unit, dynamicTypeSize).width
        }.max() ?? 0
    }

    /// Width a series keeps in the line: its mark, its widest reading and its
    /// name. A figure that changes under a finger then moves nothing after it.
    private func itemWidth(_ readings: LandformReadings?, name: String?) -> CGFloat {
        Self.bead + Self.lineMarkGap + slot(readings)
            + (name.map { Self.lineNameGap + LandformShape.chartLabelSize($0, dynamicTypeSize).width } ?? 0)
    }

    /// Every hill's reading for the day, on the leading text edge just above
    /// the hills: each led by a dot in its hill's hue (the dot that rides
    /// that hill on the hairline) and followed by its name. The day stands
    /// over them, or ends the line where one line holds it all.
    private func rangeLine(_ reading: LandformReadings.Reading, range: Scrub.Range, marks: ScrubMarks,
                           behind: [Ridge], in shape: LandformShape) -> some View {
        let size = shape.layout.size
        let line = marks.line
        let frontName = line.namesFront ? range.frontName : nil
        let day = Text(reading.title)
            .typeRole(.chartLabel)
            .foregroundStyle(Theme.Palette.ink2)
            .lineLimit(1)
            .fixedSize()
        return VStack(alignment: .leading, spacing: Self.lineDayGap) {
            if line.dayAbove { day }
            HStack(alignment: .firstTextBaseline, spacing: line.spacing) {
                lineItem(reading, tint: range.frontTint, name: frontName,
                         width: marks.frontWidth, leads: true)
                ForEach(Array(behind.enumerated()), id: \.offset) { index, ridge in
                    // A hill with no reading that day (today's strain is still being earned) is left out.
                    if let reading = marks.readings[index] {
                        lineItem(reading, tint: ridge.tint ?? Theme.Palette.ink, name: ridge.name,
                                 width: marks.behindWidths[index], leads: false)
                    }
                }
                if !line.dayAbove { day }
            }
            .lineLimit(1)
            .fixedSize()
        }
        .frame(width: max(0, (readoutTrailing ?? trailingEdge) - leadingEdge), alignment: .leading)
        .contentTransition(.identity)
        .modifier(LandformReadoutAccessibility(shown: active != nil))
        .padding(.leading, leadingEdge)
        .frame(width: size.width, height: max(0, marks.rail), alignment: .bottomLeading)
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    /// One hill's reading: its mark, its figure and its name, kept together.
    /// It stands at the near end of the width its series keeps (`itemWidth`),
    /// so the slack of a narrow figure falls between two hills, never inside one.
    private func lineItem(_ reading: LandformReadings.Reading, tint: Color, name: String?, width: CGFloat,
                          leads: Bool) -> some View {
        let cap = Theme.TypeRole.rowFigure.uiFont(pointSize: readingSize).capHeight
        return HStack(alignment: .firstTextBaseline, spacing: 0) {
            Circle().fill(tint).frame(width: Self.bead, height: Self.bead)
                .padding(.trailing, Self.lineMarkGap)
                // Level with the middle of the figures.
                .alignmentGuide(.firstTextBaseline) { _ in (Self.bead + cap) / 2 }
            readingFigure(reading)
            if let name {
                Text(name)
                    .typeRole(.chartLabel)
                    .foregroundStyle(Theme.Palette.ink2)
                    .padding(.leading, Self.lineNameGap)
            }
        }
        .frame(minWidth: width, alignment: leads ? .leading : .trailing)
    }

    // MARK: Scrubbing

    /// Tells the UI tests' probe what the readout shows, or that the finger lifted.
    private func noteForUITests(_ unit: Int?) {
        #if DEBUG
        guard UIFixtures.isOn else { return }
        let reading = unit.flatMap { scrub?.readings.reading(forUnit: $0) }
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
        let width = LandformShape.chartLabelSize(text, dynamicTypeSize).width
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
                accepts: { point in point.y >= crestY(at: point.x, in: shape) - 16 },
                unitAt: { x in readings.reading(atX: x, layout: shape.layout)?.unit },
                onChange: { live = $0 })
            .allowsHitTesting(false)
        }
    }

    /// The reading as one line of type on the canvas just above the ridge near the finger,
    /// centered on the finger's unit but kept between the text edges.
    private func scrubReadout(_ reading: LandformReadings.Reading, days: Int, in shape: LandformShape) -> some View {
        let x = LandformReadings.x(ofUnit: reading.unit, days: days, layout: shape.layout)
        // The highest ridge within the readout's reach of the finger.
        let top = stride(from: x - 110, through: x + 110, by: 10)
            .map { crestY(at: min(max($0, 0), shape.layout.size.width), in: shape) }.min() ?? shape.layout.size.height / 2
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
    private func averageLabelView(_ text: String, spot cachedSpot: (rect: CGRect, overlap: LandformShape.Overlap)?,
                                  lineY: CGFloat, area: Path, in shape: LandformShape) -> some View {
        let spot = cachedSpot ?? averageLabelSpot(text, lineY: lineY, in: shape)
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
        let behind = ridges.prefix(LandformShape.maximumRidgesBehind).compactMap { $0.name?.lowercased() }
        return [averageLabel == nil ? seriesKey?.name : nil, averageLabel, startLabel.map { "from \($0)" }, endLabel.map { "to \($0)" },
                behind.isEmpty ? nil : "with \(behind.formatted(.list(type: .and))) behind"]
            .compactMap { $0 }.joined(separator: ", ")
    }
}

/// The ink dot with its canvas ring, standing on the ridge at `x`. Animating
/// `x` moves the dot along the ridge, not across it, because the height is
/// read from the ridge at every frame.
private struct RidgeDot: View, Animatable {
    var x: CGFloat
    let shape: LandformShape
    /// The hue a range's front hill gives it while a finger is down.
    var tint: Color?
    var tinted = false
    var compact = false

    var animatableData: CGFloat {
        get { x }
        set { x = newValue }
    }

    var body: some View {
        let point = CGPoint(x: x, y: shape.ridgeY(at: x))
        let diameter: CGFloat = compact ? 10 : 14
        ZStack(alignment: .topLeading) {
            Circle().fill(Theme.Palette.canvas).frame(width: diameter + 4, height: diameter + 4).position(point)
            Circle().fill(Theme.Palette.ink).frame(width: diameter, height: diameter).position(point)
            if let tint {
                Circle().fill(tint).frame(width: diameter, height: diameter).position(point)
                    .opacity(tinted ? 1 : 0)
            }
        }
        .frame(width: shape.layout.size.width, height: shape.layout.size.height, alignment: .topLeading)
        .groundMark(bottom: point.y + diameter / 2 + 2, barTop: shape.layout.barTop)
    }
}

/// A static texture independent of the scrub position. Repeat only the open
/// ridge so the bottom and side edges of the fill never become contour lines.
struct LandformContours: View, Equatable {
    let area: Path
    let ridge: Path
    let neutral: Bool
    let dark: Bool

    var body: some View {
        Canvas { context, _ in
            context.clip(to: area)
            let bounds = area.boundingRect
            guard bounds.height > 0 else { return }
            let count = neutral ? 9 : 34
            let ink: Color = neutral && dark ? .white : .black
            let opacity = neutral ? (dark ? 0.085 : 0.032) : 0.045
            var inset: CGFloat = 2.7
            for index in 1..<count {
                if inset > bounds.height + 1 { break }
                // Keep each x fixed and flatten toward the floor. Every copy
                // stays below the previous one even in a deep valley.
                let depth = CGFloat(index) / CGFloat(count)
                let fraction = inset / bounds.height
                let flatten = 0.45 * fraction * fraction
                let transform = CGAffineTransform(
                    a: 1, b: 0, c: 0, d: 1 - flatten,
                    tx: 0, ty: bounds.maxY * flatten + inset)
                let line = ridge.applying(transform)
                let fade = Double((1 - depth) * (1 - depth))
                context.stroke(line, with: .color(ink.opacity(opacity * fade)), lineWidth: 1.25)
                if !neutral {
                    context.stroke(line.offsetBy(dx: 0, dy: 0.85),
                                   with: .color(.white.opacity(0.31 * fade)), lineWidth: 0.65)
                }
                inset += 2.6 + depth * 8
            }
        }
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

/// Hardware scissor clip that reveals the ridge left-to-right on first appear,
/// replacing an offscreen alpha `.mask { Rectangle() }`.
private struct LandformRevealClip: Shape {
    var width: CGFloat

    var animatableData: CGFloat {
        get { width }
        set { width = newValue }
    }

    func path(in rect: CGRect) -> Path {
        Path(CGRect(x: 0, y: rect.minY, width: max(0, width), height: rect.height))
    }
}

/// Even-odd clip shape that excludes label `gaps` in a single GPU pass, avoiding
/// an offscreen `.compositingGroup()` + `.blendMode(.destinationOut)` alpha mask.
private struct OutsideRectsShape: Shape {
    let gaps: [CGRect]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addRect(rect.insetBy(dx: -80, dy: -20))
        for gap in gaps {
            path.addRect(gap)
        }
        return path
    }
}

private extension View {
    @ViewBuilder
    func clippedOutside(_ gaps: [CGRect]) -> some View {
        if gaps.isEmpty {
            self
        } else {
            self.clipShape(OutsideRectsShape(gaps: gaps), style: FillStyle(eoFill: true))
        }
    }
}
