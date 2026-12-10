import SwiftUI

struct CoachChartSpec: Hashable {
    enum Kind: String, Hashable {
        case line
        case bar
    }

    let kind: Kind
    let title: String
    let unit: String
    let labels: [String]
    let values: [Double]
    let yMin: Double?
    let yMax: Double?

    struct Point: Identifiable {
        let index: Int
        let label: String
        let value: Double

        var id: Int { index }
    }

    var points: [Point] {
        labels.enumerated().map { index, label in
            Point(index: index, label: label, value: values[index])
        }
    }

    static func parseMermaid(_ source: String) -> CoachChartSpec? {
        let lines = source
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard lines.first?.lowercased() == "xychart-beta" else { return nil }

        var title = "Chart"
        var unit = ""
        var labels: [String]?
        var values: [Double]?
        var kind: Kind?
        var yMin: Double?
        var yMax: Double?

        for line in lines.dropFirst() {
            if line.hasPrefix("title "),
               let parsed: String = decodeJSON(String(line.dropFirst(6))) {
                title = String(parsed.prefix(160))
                continue
            }
            if line.hasPrefix("x-axis "),
               let parsed: [String] = decodeJSON(String(line.dropFirst(7))) {
                labels = parsed.map { String($0.prefix(60)) }
                continue
            }
            if line.hasPrefix("y-axis "),
               let bounds = parseYAxis(String(line.dropFirst(7))) {
                unit = bounds.unit
                yMin = bounds.minimum
                yMax = bounds.maximum
                continue
            }
            for candidate in [Kind.line, Kind.bar] where line.hasPrefix("\(candidate.rawValue) ") {
                guard values == nil else { return nil }
                values = decodeJSON(String(line.dropFirst(candidate.rawValue.count + 1)))
                kind = candidate
            }
        }

        guard
            let labels,
            let values,
            let kind,
            (2...100).contains(labels.count),
            labels.count == values.count,
            values.allSatisfy(\.isFinite)
        else { return nil }

        return CoachChartSpec(
            kind: kind,
            title: title,
            unit: unit,
            labels: labels,
            values: values,
            yMin: yMin,
            yMax: yMax
        )
    }

    private static func decodeJSON<T: Decodable>(_ source: String) -> T? {
        try? JSONDecoder().decode(T.self, from: Data(source.utf8))
    }

    private static func parseYAxis(
        _ source: String
    ) -> (unit: String, minimum: Double, maximum: Double)? {
        let parts = source.components(separatedBy: "-->")
        guard parts.count == 2 else { return nil }
        let left = parts[0].trimmingCharacters(in: .whitespaces)
        guard let maximum = Double(parts[1].trimmingCharacters(in: .whitespaces)) else {
            return nil
        }

        let unit: String
        let minimumText: String
        if left.hasPrefix("\"") {
            guard let closingQuote = left.dropFirst().firstIndex(of: "\"") else { return nil }
            unit = String(left[left.index(after: left.startIndex)..<closingQuote])
            minimumText = String(left[left.index(after: closingQuote)...])
                .trimmingCharacters(in: .whitespaces)
        } else {
            unit = ""
            minimumText = left
        }
        guard let minimum = Double(minimumText), minimum < maximum else { return nil }
        return (unit, minimum, maximum)
    }
}

/// Mermaid `xychart-beta` fences render through the same card as rich chart blocks.
struct CoachInlineChartView: View {
    let chart: CoachChartSpec

    var body: some View {
        CoachChartCard(
            block: ChartBlock(
                fallback: chart.title,
                title: chart.title,
                labels: chart.labels,
                series: [
                    ChartBlock.Series(
                        id: "value",
                        label: chart.title,
                        unit: chart.unit,
                        kind: chart.kind == .bar ? "bar" : "line",
                        values: chart.values.map { Optional($0) }
                    )
                ],
                references: [],
                anomalies: []
            ),
            yDomain: chart.yMin.flatMap { lower in chart.yMax.map { lower...$0 } }
        )
    }
}

enum CoachAccent {
    /// Picks the metric accent the rest of the app uses for the same data.
    static func color(for text: String) -> Color {
        let t = text.lowercased()
        if t.contains("hrv") || t.contains("variability") { return Theme.Palette.hrv }
        if t.contains("resting") || t.contains("rhr") || t.contains("bpm") || t.contains("heart rate") {
            return Theme.Palette.rhr
        }
        if t.contains("recovery") { return Theme.Palette.recovery }
        if t.contains("sleep") || t.contains("hours") { return Theme.Palette.sleepRem }
        if t.contains("strain") || t.contains("kj") || t.contains("calor") { return Theme.Palette.strain }
        if t.contains("step") { return Theme.Palette.info }
        if t.contains("spo2") || t.contains("oxygen") { return Theme.Palette.spo2 }
        if t.contains("resp") { return Theme.Palette.respiration }
        if t.contains("temp") { return Theme.Palette.skinTemp }
        return Theme.Palette.ai
    }
}

enum CoachNumber {
    static func format(_ value: Double) -> String {
        let magnitude = abs(value)
        let digits = magnitude >= 100 ? 0 : magnitude >= 10 ? 1 : 2
        return value.formatted(.number.precision(.fractionLength(0...digits)))
    }

    /// Mirrors `MetricChart.axisLabel`: precision follows tick spacing (the
    /// domain span), not the raw magnitude, so a tight domain like 100...101
    /// still prints distinct ticks instead of duplicate rounded integers.
    static func axis(_ value: Double, domain: ClosedRange<Double>) -> String {
        let step = (domain.upperBound - domain.lowerBound) / 3
        let digits = value.rounded() == value || step >= 1 ? 0 : (step >= 0.1 ? 1 : 2)
        return value.formatted(.number.precision(.fractionLength(digits)))
    }
}

/// Pure helper for chart Y-domain math, factored out of `CoachChartCard` so
/// negative-value handling can be unit tested without SwiftUI/Charts.
enum CoachChartDomain {
    static func range(lo: Double, hi: Double, hasBars: Bool) -> ClosedRange<Double> {
        if hasBars {
            let barLo = min(0, lo)
            let barHi = max(0, hi)
            if barLo == 0 {
                return 0...max(barHi * 1.1, 1)
            }
            let span = max(barHi - barLo, 1)
            return (barLo - span * 0.05)...(barHi + span * 0.1)
        }
        if lo >= 0 && lo < (hi - lo) * 0.25 {
            return 0...max(hi * 1.1, 1)
        }
        let span = max(hi - lo, max(abs(hi) * 0.05, 1))
        return (lo - span * 0.15)...(hi + span * 0.15)
    }
}

/// Stable color/dash encodings for secondary chart series, shared by marks and legend.
enum CoachSeriesEncoding {
    static let colors: [Color] = [
        Theme.Palette.info,
        Theme.Palette.warning,
        Theme.Palette.hrv,
        Theme.Palette.rhr,
        Theme.Palette.respiration
    ]

    /// Dash patterns for secondary series only — solid is reserved for the
    /// primary series so a secondary line is never mistaken for it.
    static let dashes: [[CGFloat]] = [
        [5, 3],
        [1, 3],
        [8, 3, 2, 3]
    ]

    /// Picks a color for a secondary series, excluding the primary's accent
    /// color from the candidate pool first so the first secondary series
    /// never lands on the same color as the primary.
    static func color(at index: Int, excluding accent: Color) -> Color {
        let candidates = colors.filter { $0 != accent }
        let pool = candidates.isEmpty ? colors : candidates
        return pool[((index % pool.count) + pool.count) % pool.count]
    }

    static func dash(at index: Int) -> [CGFloat] {
        dashes[((index % dashes.count) + dashes.count) % dashes.count]
    }

    /// True when both neighbouring values are missing, so a line series would
    /// otherwise draw nothing for this point.
    static func isIsolated(values: [Double?], at index: Int) -> Bool {
        guard values.indices.contains(index) else { return false }
        let prevMissing = index == 0 || values[index - 1] == nil
        let nextMissing = index == values.count - 1 || values[index + 1] == nil
        return prevMissing && nextMissing
    }
}

/// What a Coach chart's landform is built from. Pure, so the choices (fill,
/// average line, window) are testable without a view.
enum CoachLandformData {
    /// The series as readings by day; a missing reading leaves a gap the ridge bridges.
    static func samples(_ values: [Double?]) -> [LandformShape.Sample] {
        values.enumerated().compactMap { index, value in
            value.map { LandformShape.Sample(day: index, value: $0) }
        }
    }

    /// Recovery keeps its state color, the fill of the latest reading; every
    /// other chart stands on neutral ground.
    static func fill(title: String, series: ChartBlock.Series?) -> Landform.Fill {
        let text = "\(title) \(series?.label ?? "")".lowercased()
        guard text.contains("recovery"), let last = series?.values.last(where: { $0 != nil }) ?? nil else {
            return .ground
        }
        return Landform.Fill(recoveryScore: last)
    }

    /// The dotted line: the chart's own reference when it has one, else the
    /// mean of what is drawn. `label` is what the caption row says beside the
    /// dotted key ("30-day average, 57"), as a whole number where the series
    /// is large enough for one.
    static func average(_ block: ChartBlock, series: ChartBlock.Series?) -> (value: Double, label: String)? {
        if let reference = block.references.first {
            return (reference.value, "\(reference.label), \(figure(reference.value))")
        }
        let values = (series?.values ?? []).compactMap { $0 }
        guard values.count >= LandformShape.minimumSamples else { return nil }
        let mean = values.reduce(0, +) / Double(values.count)
        return (mean, "Average, \(figure(mean))")
    }

    /// 57, not 56.8; a series of single digits keeps its decimal.
    static func figure(_ value: Double) -> String {
        abs(value) >= 10
            ? value.formatted(.number.precision(.fractionLength(0)))
            : value.formatted(.number.precision(.fractionLength(0...1)))
    }

    /// The first and last of the chart's own period labels ("Nov 24", "Today").
    static func ends(_ labels: [String]) -> (start: String?, end: String?) {
        (labels.first, labels.count > 1 ? labels.last : nil)
    }
}

/// How a Coach chart is drawn. Pure, so "no series is lost" is testable.
enum CoachChartPlan {
    /// The series drawn as ridges, the first line series (else the first
    /// series) on top and the rest in order, each on its own plot so no
    /// comparison is dropped. Nil when any series with readings has too few
    /// to draw: then the chart is a table, which shows every series.
    static func ridges(_ block: ChartBlock) -> [ChartBlock.Series]? {
        let present = block.series.filter { $0.values.contains { $0 != nil } }
        guard let primaryIndex = present.firstIndex(where: { $0.kind != "bar" }) ?? present.indices.first else {
            return nil
        }
        var ordered = present
        ordered.insert(ordered.remove(at: primaryIndex), at: 0)
        let drawable = ordered.allSatisfy {
            CoachLandformData.samples($0.values).count >= LandformShape.minimumSamples
        }
        return drawable ? ordered : nil
    }

    /// "Pace, min/km"; just "WHOOP steps" when the label already says the unit.
    static func caption(_ series: ChartBlock.Series) -> String {
        let unit = series.unit.trimmingCharacters(in: .whitespaces)
        guard !unit.isEmpty, !series.label.lowercased().contains(unit.lowercased()) else { return series.label }
        return "\(series.label), \(unit)"
    }

    /// The dotted line of one ridge: a reference in the series' unit (the
    /// top ridge also takes a reference with no matching unit), else its mean.
    static func average(_ block: ChartBlock, series: ChartBlock.Series, isPrimary: Bool) -> (value: Double, label: String)? {
        let reference = block.references.first { $0.unit == series.unit }
            ?? (isPrimary ? block.references.first : nil)
        let scoped = ChartBlock(fallback: block.fallback, title: block.title, labels: block.labels, series: [series],
                                references: reference.map { [$0] } ?? [], anomalies: [])
        return CoachLandformData.average(scoped, series: series)
    }

    /// How VoiceOver reaches the chart. Ridges have no readable values, so
    /// they speak one summary built from the data; a table keeps every cell
    /// reachable, since a summary of first, last and range would hide the
    /// readings in between.
    enum Accessibility: Equatable {
        case summary(String)
        case cells
    }

    static func accessibility(_ block: ChartBlock) -> Accessibility {
        ridges(block) == nil ? .cells : .summary(accessibilityLabel(block))
    }

    /// What VoiceOver reads for the chart, built from its data rather than
    /// the model's own description (which could call a ridge a bar chart):
    /// the title, then each series' unit, first and last readings and range,
    /// then any reference.
    static func accessibilityLabel(_ block: ChartBlock) -> String {
        var parts = [block.title]
        for series in block.series {
            let readings = series.values.enumerated().compactMap { index, value in
                value.map { (index: index, value: $0) }
            }
            guard let first = readings.first, let last = readings.last else { continue }
            let unit = series.unit.isEmpty ? "" : " \(series.unit)"
            func at(_ index: Int) -> String {
                block.labels.indices.contains(index) ? " on \(block.labels[index])" : ""
            }
            var text = "\(series.label): \(CoachNumber.format(first.value))\(unit)\(at(first.index))"
            if readings.count > 1 {
                text += " to \(CoachNumber.format(last.value))\(unit)\(at(last.index))"
                let values = readings.map(\.value)
                if let low = values.min(), let high = values.max(), low < high {
                    text += ", low \(CoachNumber.format(low)), high \(CoachNumber.format(high))"
                }
            }
            parts.append(text)
        }
        for reference in block.references {
            let unit = reference.unit.isEmpty ? "" : " \(reference.unit)"
            parts.append("\(reference.label): \(CoachNumber.format(reference.value))\(unit)")
        }
        return parts.joined(separator: ". ") + "."
    }
}

/// A Coach chart as a landform: recovery in its state color, anything else on
/// `ground`. A caption row sits 6 pt above a 112 pt plot: what the chart is on
/// the left, the dotted key and the average on the right. The plot bleeds to
/// the edges of the screen, under the rail, and its labels sit on the text
/// edges. The first series is the ridge; a chart with too few readings to
/// draw is a table instead.
struct CoachChartCard: View {
    let block: ChartBlock
    var yDomain: ClosedRange<Double>? = nil

    @Environment(\.coachInsets) private var insets
    @State private var width: CGFloat = 0
    /// Where the column ends and how wide the window is, in window coordinates.
    @State private var columnEdge: CGFloat = 0
    @State private var windowWidth: CGFloat = 0

    /// The system rail beside the column, which the fill runs under: what lies
    /// between the column's trailing page inset and the edge of the display.
    private var rail: CGFloat {
        guard windowWidth > 0, columnEdge > 0 else { return 0 }
        return max(0, windowWidth - columnEdge - insets.trailing)
    }

    /// The plot's height; the caption sits 6 pt above it.
    static let plotHeight: CGFloat = 112
    /// Ground at the top and bottom of the plot's scale, so the ridge travels
    /// about 50 pt and the labels still sit on the fill.
    static let band: CGFloat = 101
    static let floor: CGFloat = 50

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // The whole title, wrapped: the subject and its window come first.
            Text(block.title)
                .typeRole(.chartLabel)
                .foregroundStyle(Theme.Palette.ink2)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityHidden(CoachChartPlan.accessibility(block) != .cells)
                .accessibilityAddTraits(.isHeader)
            if let ridges = CoachChartPlan.ridges(block) {
                // Ridges carry no readable values, so they speak one summary
                // built from the data.
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(ridges.enumerated()), id: \.offset) { index, series in
                        caption(series, isPrimary: index == 0)
                            .padding(.top, index == 0 ? 6 : 16)
                        landform(series, isPrimary: index == 0).padding(.top, 6)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(CoachChartPlan.accessibilityLabel(block))
                .accessibilityIdentifier("coach-chart-summary")
            } else {
                // The table keeps every cell reachable: a summary of first,
                // last and range would hide the readings in between.
                table.padding(.top, 8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .background {
            // What lies between the column's trailing page inset and the edge
            // of the display: the system rail. Measured against the window, so
            // it holds whether or not the column's frame runs under the rail.
            Color.clear.onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxX } action: { maxX in
                columnEdge = maxX
            }
        }
        .background { WindowWidthReader { windowWidth = $0 } }
        .accessibilityElement(children: .contain)
    }

    /// The series and its unit ("Pace, min/km") on the text edge; the dotted
    /// key and the average right-aligned beside it, or under it when the two
    /// don't fit on one line.
    private func caption(_ series: ChartBlock.Series, isPrimary: Bool) -> some View {
        let average = CoachChartPlan.average(block, series: series, isPrimary: isPrimary)
        let name = Text(CoachChartPlan.caption(series)).foregroundStyle(Theme.Palette.ink)
        let key = average.map { average in
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                DottedKey()
                Text(average.label)
            }
        }
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                name.fixedSize()
                Spacer(minLength: 0)
                key.fixedSize()
            }
            VStack(alignment: .leading, spacing: 2) {
                name.fixedSize(horizontal: false, vertical: true)
                key
            }
        }
        .typeRole(.chartLabel)
        .foregroundStyle(Theme.Palette.ink2)
        .frame(minHeight: 18)
    }

    private func landform(_ series: ChartBlock.Series, isPrimary: Bool) -> some View {
        let full = width + insets.leading + insets.trailing + rail
        let samples = CoachLandformData.samples(series.values)
        let average = CoachChartPlan.average(block, series: series, isPrimary: isPrimary)
        let ends = CoachLandformData.ends(block.labels)
        let layout = LandformShape.Layout(
            size: CGSize(width: max(full, 1), height: Self.plotHeight), startX: -24,
            nowX: insets.leading + width - 7, band: Self.band, floor: Self.floor)
        let shape = LandformShape.make(
            samples: samples, days: max(series.values.count, 2),
            average: average?.value, layout: layout, sigma: LandformShape.Sigma.exact)
        return Landform(
            // Recovery's state color belongs to the top ridge; a second
            // series in a recovery chart (HRV, sleep) stands on ground.
            shape: shape, fill: isPrimary ? CoachLandformData.fill(title: block.title, series: series) : .ground,
            averageLabel: nil, startLabel: ends.start, endLabel: ends.end,
            leadingEdge: insets.leading, trailingEdge: insets.leading + width, labelInset: 27)
            .frame(width: max(full, 1), height: Self.plotHeight, alignment: .topLeading)
            .offset(x: -insets.leading)
            // The bleed is drawn, never laid out: the plot takes the width the
            // column offers. Sized from `width` it would hold the width it
            // measured last, so a passing wide layout (the app switcher
            // resizes the scene) widened the card, the card measured wide,
            // and the whole transcript stayed wider than the screen.
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: Self.plotHeight,
                   maxHeight: Self.plotHeight, alignment: .topLeading)
    }

    private func value(_ series: ChartBlock.Series, _ index: Int) -> Double? {
        series.values.indices.contains(index) ? series.values[index] : nil
    }

    // MARK: Table

    private var table: some View {
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 0) {
            GridRow {
                Text("Period")
                ForEach(block.series) { series in
                    Text(series.unit.isEmpty ? series.label : "\(series.label) (\(series.unit))")
                        .lineLimit(2)
                        .gridColumnAlignment(.trailing)
                }
            }
            .typeRole(.chartLabel)
            .fontWeight(.semibold)
            .foregroundStyle(Theme.Palette.ink2)
            .padding(.bottom, 6)
            ForEach(Array(block.labels.enumerated()), id: \.offset) { index, label in
                GridRow {
                    Text(label).foregroundStyle(Theme.Palette.ink2)
                    ForEach(block.series) { series in
                        Text(value(series, index).map(CoachNumber.format) ?? "—")
                            .foregroundStyle(Theme.Palette.ink)
                    }
                }
                .font(.system(size: 15, design: .rounded).monospacedDigit())
                .padding(.vertical, 6)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(block.title) table")
    }
}

/// Reports the width of the window the view sits in; 0 until it has one.
struct WindowWidthReader: UIViewRepresentable {
    let onChange: (CGFloat) -> Void

    final class Probe: UIView {
        var onChange: (CGFloat) -> Void = { _ in }
        override func didMoveToWindow() { super.didMoveToWindow(); report() }
        override func layoutSubviews() { super.layoutSubviews(); report() }
        private func report() {
            let width = window?.bounds.width ?? 0
            DispatchQueue.main.async { [onChange] in onChange(width) }
        }
    }

    func makeUIView(context: Context) -> Probe {
        let probe = Probe()
        probe.isUserInteractionEnabled = false
        probe.onChange = onChange
        return probe
    }

    func updateUIView(_ probe: Probe, context: Context) { probe.onChange = onChange }
}

/// Five dots on a line: the key of the dotted average, as drawn on the plot.
struct DottedKey: View {
    var body: some View {
        Path { p in
            p.move(to: CGPoint(x: 1, y: 1))
            p.addLine(to: CGPoint(x: 24, y: 1))
        }
        .stroke(Theme.Palette.ink2, style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [0.1, 5.5]))
        .frame(width: 26, height: 3)
        .alignmentGuide(.firstTextBaseline) { $0[.top] + 4.8 }
        .accessibilityHidden(true)
    }
}

#Preview("Coach charts") {
    ScrollView {
        VStack(spacing: 16) {
            CoachChartCard(block: ChartBlock(
                fallback: "Sleep",
                title: "Sleep — Sep 9–15",
                labels: ["Sep 9", "Sep 10", "Sep 11", "Sep 12", "Sep 13", "Sep 14", "Sep 15"],
                series: [
                    .init(id: "sleep", label: "Sleep duration", unit: "hours", kind: "bar", values: [5.6, 6.95, 4.98, 6.52, 6.75, 5.89, 4.64]),
                    .init(id: "need", label: "Baseline need", unit: "hours", kind: "line", values: [7.8, 7.8, 7.79, 7.79, 7.79, 7.79, 7.79])
                ],
                references: [],
                anomalies: [.init(index: 6, label: "Weekly low")]
            ))
            if let spec = CoachChartSpec.parseMermaid("""
            xychart-beta
                title "Morning HRV"
                x-axis ["7/19","7/22","7/25","7/28","7/31"]
                y-axis "ms" 25 --> 55
                line [43,45,30,41,47]
            """) {
                CoachInlineChartView(chart: spec)
            }
        }
        .padding()
    }
    .background(Theme.Palette.canvas)
}


/// The transcript's scroll content as the fold sees it: where its top sits in
/// pane coordinates before any scrolling, and the portrait fold band. Set only
/// held portrait; inline charts read it to stay off the crease.
struct FoldClearanceSpace: Equatable {
    /// The coordinate space on the transcript's scroll content.
    static let contentSpace = "coach-transcript-content"

    /// Pane y of the content's top.
    var originY: CGFloat
    /// The fold band's y extent in the pane.
    var band: ClosedRange<CGFloat>
}

private struct FoldClearanceKey: EnvironmentKey {
    static let defaultValue: FoldClearanceSpace? = nil
}

extension EnvironmentValues {
    var foldClearance: FoldClearanceSpace? {
        get { self[FoldClearanceKey.self] }
        set { self[FoldClearanceKey.self] = newValue }
    }
}

enum FoldClearanceRules {
    /// Space between the fold band and a chart pushed below it: the lower
    /// page's top (`PaneGeometry.lowerPageTop`).
    static let gap: CGFloat = 16

    /// Extra space above a block whose natural frame (`top`, `height`, pane
    /// y) would cross `band`, so it starts on the lower page instead.
    static func clearance(top: CGFloat, height: CGFloat, band: ClosedRange<CGFloat>) -> CGFloat {
        guard height > 0, top < band.upperBound, top + height > band.lowerBound else { return 0 }
        return band.upperBound + gap - top
    }
}

/// Moves an inline chart below the portrait fold when its natural position
/// would cross it. The position is read above the added space, from the
/// transcript's content space, so scrolling and the clearance itself never
/// move it.
struct FoldBandClearance: ViewModifier {
    var enabled = true
    @Environment(\.foldClearance) private var space
    @State private var naturalTop: CGFloat?
    @State private var height: CGFloat = 0

    func body(content: Content) -> some View {
        if enabled, let space {
            VStack(alignment: .leading, spacing: 0) {
                Color.clear
                    .frame(height: 0)
                    .onGeometryChange(for: CGFloat.self) { proxy in
                        proxy.frame(in: .named(FoldClearanceSpace.contentSpace)).minY
                    } action: { naturalTop = $0 }
                content
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
                    .padding(.top, clearance(in: space))
            }
        } else {
            content
        }
    }

    private func clearance(in space: FoldClearanceSpace) -> CGFloat {
        guard let naturalTop else { return 0 }
        return FoldClearanceRules.clearance(top: space.originY + naturalTop, height: height, band: space.band)
    }
}
