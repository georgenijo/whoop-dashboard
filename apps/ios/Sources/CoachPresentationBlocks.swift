import Charts
import CoreTransferable
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct CoachSummaryImage: Transferable {
    let data: Data

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { summary in
            summary.data
        }
        .suggestedFileName("coach-summary.png")
    }

    init(text: String) {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 1200, height: 630))
        let image = renderer.image { context in
            UIColor(red: 0.96, green: 0.94, blue: 0.90, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: 1200, height: 630))
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byWordWrapping
            ("Coach summary" as NSString).draw(
                in: CGRect(x: 72, y: 62, width: 1056, height: 52),
                withAttributes: [.font: UIFont.systemFont(ofSize: 32, weight: .semibold), .foregroundColor: UIColor.black]
            )
            (text as NSString).draw(
                in: CGRect(x: 72, y: 140, width: 1056, height: 420),
                withAttributes: [.font: UIFont.systemFont(ofSize: 27), .foregroundColor: UIColor.black, .paragraphStyle: paragraph]
            )
        }
        data = image.pngData() ?? Data()
    }
}

enum CoachPresentationBlock: Decodable, Hashable {
    case metricStrip(MetricStrip)
    case comparison(Comparison)
    case chart(ChartBlock)
    case actionPlan(ActionPlan)
    case dataFreshness(DataFreshness)
    case workoutPlan(CoachWorkoutPlanBlock)
    case evidence(Evidence)
    case fallback(String)

    private enum Keys: String, CodingKey { case version, type }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: Keys.self)
        guard try container.decode(Int.self, forKey: .version) == 1 else {
            throw DecodingError.dataCorruptedError(forKey: .version, in: container, debugDescription: "Unsupported presentation version")
        }
        switch try container.decode(String.self, forKey: .type) {
        case "metric_strip": self = .metricStrip(try MetricStrip(from: decoder))
        case "comparison": self = .comparison(try Comparison(from: decoder))
        case "chart": self = .chart(try ChartBlock(from: decoder))
        case "action_plan": self = .actionPlan(try ActionPlan(from: decoder))
        case "data_freshness": self = .dataFreshness(try DataFreshness(from: decoder))
        case "workout_plan": self = .workoutPlan(try CoachWorkoutPlanBlock(from: decoder))
        case "evidence": self = .evidence(try Evidence(from: decoder))
        default: throw DecodingError.dataCorruptedError(forKey: .type, in: container, debugDescription: "Unknown presentation type")
        }
    }
}

/// Decode each element through its own decoder so an unknown or malformed
/// block cannot discard valid siblings. Future blocks retain readable text.
struct CoachPresentationBlockList: Decodable {
    let blocks: [CoachPresentationBlock]

    init(from decoder: Decoder) throws {
        var container = try decoder.unkeyedContainer()
        var decoded: [CoachPresentationBlock] = []
        while !container.isAtEnd {
            let element = try container.superDecoder()
            if let block = try? CoachPresentationBlock(from: element) {
                decoded.append(block)
            } else if let text = try? PresentationFallback(from: element), !text.fallback.isEmpty {
                decoded.append(.fallback(text.fallback))
            }
        }
        blocks = decoded
    }

    private struct PresentationFallback: Decodable { let fallback: String }
}

extension CoachPresentationBlock {
    var fallbackText: String {
        switch self {
        case .metricStrip(let x): x.fallback
        case .comparison(let x): x.fallback
        case .chart(let x): x.fallback
        case .actionPlan(let x): x.fallback
        case .dataFreshness(let x): x.fallback
        case .workoutPlan(let x): x.fallback
        case .evidence(let x): x.fallback
        case .fallback(let text): text
        }
    }
}

struct MetricStrip: Decodable, Hashable {
    let fallback: String
    let metrics: [Metric]
    struct Metric: Decodable, Hashable {
        let label: String
        let value: Double?
        let displayValue: String
        let unit: String
        let direction: String
        let tone: String
        enum CodingKeys: String, CodingKey { case label, value, unit, direction, tone; case displayValue = "display_value" }
    }
}

struct Comparison: Decodable, Hashable {
    let fallback: String
    let title: String
    let items: [Item]
    struct Item: Decodable, Hashable {
        let label: String
        let current: Double?
        let baseline: Double?
        let delta: Double?
        let unit: String
        let direction: String
        /// positive | warning | negative | neutral. Optional: older replies
        /// and older servers send none, and an unknown value reads as none.
        let tone: String?

        init(label: String, current: Double?, baseline: Double?, delta: Double?,
             unit: String, direction: String, tone: String? = nil) {
            self.label = label
            self.current = current
            self.baseline = baseline
            self.delta = delta
            self.unit = unit
            self.direction = direction
            self.tone = tone
        }

        private enum CodingKeys: String, CodingKey { case label, current, baseline, delta, unit, direction, tone }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            label = try c.decode(String.self, forKey: .label)
            current = try c.decodeIfPresent(Double.self, forKey: .current)
            baseline = try c.decodeIfPresent(Double.self, forKey: .baseline)
            delta = try c.decodeIfPresent(Double.self, forKey: .delta)
            unit = try c.decode(String.self, forKey: .unit)
            direction = try c.decode(String.self, forKey: .direction)
            tone = ComparisonFormat.knownTone((try? c.decodeIfPresent(String.self, forKey: .tone)) ?? nil)
        }
    }
}

/// How a comparison row writes its numbers. Pure, so every phrasing is testable.
enum ComparisonFormat {
    static let tones: Set<String> = ["positive", "warning", "negative", "neutral"]

    static func knownTone(_ raw: String?) -> String? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              tones.contains(raw) else { return nil }
        return raw
    }

    /// A percentage is already relative: "47%" moving to "63%" is 16 points,
    /// not "-25%" of a percentage, so "%" items show the point change only.
    static func delta(_ item: Comparison.Item) -> String? {
        guard let delta = item.delta else { return nil }
        let sign = delta > 0 ? "+" : ""
        let figure = "\(sign)\(CoachNumber.format(delta))"
        if item.unit.trimmingCharacters(in: .whitespaces) == "%" {
            return "\(figure) \(abs(delta) == 1 ? "pt" : "pts")"
        }
        guard let baseline = item.baseline, baseline != 0 else { return figure }
        let pct = delta / abs(baseline) * 100
        return "\(figure) · \(pct > 0 ? "+" : "")\(pct.formatted(.number.precision(.fractionLength(0))))%"
    }

    /// "vs 63%", "vs 38.3 ms", or "vs 12" without a unit.
    static func baseline(_ item: Comparison.Item) -> String? {
        guard let baseline = item.baseline else { return nil }
        return "vs \(withUnit(CoachNumber.format(baseline), item.unit))"
    }

    /// "%" hugs the number; any other unit follows a space.
    static func withUnit(_ figure: String, _ unit: String) -> String {
        let unit = unit.trimmingCharacters(in: .whitespaces)
        if unit.isEmpty { return figure }
        return hugsValue(unit) ? figure + unit : "\(figure) \(unit)"
    }

    /// The current value's figure: "47%" for a percentage, "40" otherwise
    /// (its unit is drawn beside it).
    static func current(_ item: Comparison.Item) -> String {
        guard let current = item.current else { return "—" }
        let figure = CoachNumber.format(current)
        return hugsValue(item.unit) ? figure + "%" : figure
    }

    static func hugsValue(_ unit: String) -> Bool {
        unit.trimmingCharacters(in: .whitespaces) == "%"
    }
}

/// The server asks for a metric strip and a comparison of the same metrics,
/// which shows Recovery, HRV and RHR twice. A strip is left out only when the
/// comparison repeats every one of its metrics: same label, a current value
/// equal to the strip's, and the same unit. Then each comparison row with no
/// tone takes its strip metric's tone. Anything less (a weekly figure beside
/// today's, a missing current value, another unit) shows both.
enum CoachPresentationDedup {
    static func apply(_ blocks: [CoachPresentationBlock]) -> [CoachPresentationBlock] {
        var result = blocks
        var dropped = IndexSet()
        for (stripIndex, block) in blocks.enumerated() {
            guard case .metricStrip(let strip) = block, !strip.metrics.isEmpty else { continue }
            for comparisonIndex in result.indices {
                guard case .comparison(let comparison) = result[comparisonIndex],
                      let matches = match(strip, comparison) else { continue }
                let items = comparison.items.enumerated().map { index, item -> Comparison.Item in
                    guard item.tone == nil, let metric = matches[index],
                          let tone = ComparisonFormat.knownTone(metric.tone) else { return item }
                    return Comparison.Item(label: item.label, current: item.current, baseline: item.baseline,
                                           delta: item.delta, unit: item.unit, direction: item.direction, tone: tone)
                }
                result[comparisonIndex] = .comparison(Comparison(fallback: comparison.fallback,
                                                                 title: comparison.title, items: items))
                dropped.insert(stripIndex)
                break
            }
        }
        return result.enumerated().filter { !dropped.contains($0.offset) }.map(\.element)
    }

    /// The strip metric each comparison row repeats, by row index, when every
    /// strip metric is repeated by a distinct row; nil otherwise.
    static func match(_ strip: MetricStrip, _ comparison: Comparison) -> [Int: MetricStrip.Metric]? {
        var matches: [Int: MetricStrip.Metric] = [:]
        for metric in strip.metrics {
            guard let index = comparison.items.indices.first(where: { index in
                matches[index] == nil && repeats(comparison.items[index], metric)
            }) else { return nil }
            matches[index] = metric
        }
        return matches
    }

    static func repeats(_ item: Comparison.Item, _ metric: MetricStrip.Metric) -> Bool {
        guard key(item.label) == key(metric.label),
              let current = item.current, let value = metric.value,
              unit(item.unit) == unit(metric.unit) else { return false }
        // Rounding on either side: 47 and 47.0, or 40.2 and 40.24.
        return abs(current - value) <= max(0.051, abs(value) * 0.005)
    }

    private static func key(_ label: String) -> String {
        label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func unit(_ unit: String) -> String {
        switch key(unit) {
        case "percent", "pct": return "%"
        case "beats/min", "beats per minute": return "bpm"
        case let other: return other
        }
    }
}

struct ChartBlock: Decodable, Hashable {
    let fallback: String
    let title: String
    let labels: [String]
    let series: [Series]
    let references: [Reference]
    let anomalies: [Anomaly]
    struct Series: Decodable, Hashable, Identifiable {
        let id: String
        let label: String
        let unit: String
        let kind: String
        let values: [Double?]
    }
    struct Reference: Decodable, Hashable { let label: String; let value: Double; let unit: String }
    struct Anomaly: Decodable, Hashable { let index: Int; let label: String }
}

struct ActionPlan: Decodable, Hashable {
    let fallback: String
    let title: String
    let sections: [Section]
    struct Section: Decodable, Hashable { let timeframe: String; let items: [String] }
}

struct DataFreshness: Decodable, Hashable {
    let fallback: String
    let sources: [Source]
    let syncAvailable: Bool
    struct Source: Decodable, Hashable {
        let source: String
        let status: String
        let lastAvailableDate: String?
        enum CodingKeys: String, CodingKey { case source, status; case lastAvailableDate = "last_available_date" }
    }
    enum CodingKeys: String, CodingKey { case fallback, sources; case syncAvailable = "sync_available" }
}

struct CoachWorkoutPlanBlock: Decodable, Hashable {
    let fallback: String
    let title: String
    let date: String?
    let exercises: [Exercise]
    struct Exercise: Decodable, Hashable { let name: String; let prescription: String; let notes: String }
}

struct Evidence: Decodable, Hashable {
    let fallback: String
    let title: String
    let dateRange: String
    let recordCount: Int
    let missingDays: Int
    let sources: [String]
    let points: [String]
    enum CodingKeys: String, CodingKey {
        case fallback, title, sources, points
        case dateRange = "date_range"
        case recordCount = "record_count"
        case missingDays = "missing_days"
    }
}


struct CoachPresentationBlocksView: View {
    let blocks: [CoachPresentationBlock]
    @Environment(\.api) private var api

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(CoachPresentationDedup.apply(blocks).enumerated()), id: \.offset) { _, block in
                blockView(block)
                    .contextMenu {
                        ShareLink(item: CoachSummaryImage(text: fallback(block)), preview: SharePreview("Coach summary")) {
                            Label("Share summary image", systemImage: "square.and.arrow.up")
                        }
                        Button { UIPasteboard.general.string = fallback(block) } label: {
                            Label("Copy summary", systemImage: "doc.on.doc")
                        }
                    }
                    // Outside the menu, so a long press lifts the chart, not
                    // the space that keeps it off the portrait fold.
                    .modifier(FoldBandClearance(enabled: isChart(block)))
            }
        }
    }

    @ViewBuilder private func blockView(_ block: CoachPresentationBlock) -> some View {
        switch block {
        case .metricStrip(let strip):
            MetricStripView(strip: strip).coachBlock()
        case .comparison(let comparison):
            ComparisonView(comparison: comparison).coachBlock()
        case .chart(let chart):
            CoachChartCard(block: chart)
        case .actionPlan(let plan):
            ActionPlanView(plan: plan).coachBlock()
        case .dataFreshness(let freshness):
            DataFreshnessView(block: freshness, api: api).coachBlock()
        case .workoutPlan(let plan):
            WorkoutPlanView(plan: plan).coachBlock()
        case .evidence(let evidence):
            EvidenceView(evidence: evidence).frame(maxWidth: .infinity, alignment: .leading)
        case .fallback(let text):
            MarkdownView(content: text, style: .chat).coachBlock()
        }
    }

    private func isChart(_ block: CoachPresentationBlock) -> Bool {
        if case .chart = block { return true }
        return false
    }

    private func fallback(_ block: CoachPresentationBlock) -> String {
        block.fallbackText
    }
}

private extension View {
    /// A presentation block sits on the page like the words around it: no
    /// card, no outline, no rule between its rows.
    func coachBlock() -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct CoachCardLabel: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(Theme.FontStyle.sans(13, weight: .medium))
            .foregroundStyle(Theme.Palette.fg2)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Pure helper for the metric-strip unit-suppression rule, factored out so it
/// can be unit tested without instantiating a SwiftUI view.
enum CoachUnitDisplay {
    static func shows(unit: String, displayValue: String) -> Bool {
        guard !unit.isEmpty else { return false }
        let escaped = NSRegularExpression.escapedPattern(for: unit)
        let pattern = "(?<!\\p{L})\(escaped)(?!\\p{L})"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return !displayValue.localizedCaseInsensitiveContains(unit)
        }
        let range = NSRange(displayValue.startIndex..<displayValue.endIndex, in: displayValue)
        return regex.firstMatch(in: displayValue, options: [], range: range) == nil
    }
}

private enum Tone {
    /// Direction is drawn as an arrow in ink; tone never adds a hue.
    static func color(_ tone: String) -> Color { Theme.Palette.ink2 }

    static func arrow(_ direction: String) -> String? {
        switch direction {
        case "up": return "arrow.up.right"
        case "down": return "arrow.down.right"
        default: return nil
        }
    }
}

// MARK: Metric strip

enum MetricStripColumns {
    /// Cells per row: as many 150 pt cells as fit, never more than the metrics
    /// and always one at accessibility sizes so values are not truncated.
    static func count(width: CGFloat, metrics: Int, accessibilitySize: Bool) -> Int {
        guard metrics > 0 else { return 1 }
        if accessibilitySize { return 1 }
        let fits = max(1, min(metrics, Int(width / 140)))
        // Prefer a column count that fills every row over one that leaves
        // empty cells.
        for columns in stride(from: fits, through: 2, by: -1) where metrics % columns == 0 {
            return columns
        }
        return fits
    }
}

private struct MetricStripView: View {
    let strip: MetricStrip
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var width: CGFloat = 400

    var body: some View {
        let columns = MetricStripColumns.count(
            width: width, metrics: strip.metrics.count, accessibilitySize: dynamicTypeSize.isAccessibilitySize
        )
        let rows = stride(from: 0, to: strip.metrics.count, by: columns).map {
            Array(strip.metrics[$0..<min($0 + columns, strip.metrics.count)])
        }
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { rowIndex, row in
                HStack(spacing: 0) {
                    ForEach(0..<columns, id: \.self) { column in
                        Group {
                            if column < row.count { tile(row[column]) } else { Color.clear }
                        }
                        .padding(.vertical, Theme.Spacing.sm)
                        .padding(.trailing, column < columns - 1 ? Theme.Spacing.sm : 0)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(strip.fallback)
    }

    private func tile(_ metric: MetricStrip.Metric) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(metric.label)
                .font(Theme.FontStyle.sans(13, weight: .medium))
                .foregroundStyle(Theme.Palette.fg2)
                .fixedSize(horizontal: false, vertical: true)
            // Narrow tiles put the unit under the value rather than truncating it.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    value(metric)
                    unit(metric)
                    arrow(metric)
                }
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        value(metric)
                        arrow(metric)
                    }
                    unit(metric)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func value(_ metric: MetricStrip.Metric) -> some View {
        Text(metric.displayValue)
            .typeRole(.rowFigure)
            .foregroundStyle(Theme.Palette.ink)
            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
            .minimumScaleFactor(dynamicTypeSize.isAccessibilitySize ? 1 : 0.7)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func unit(_ metric: MetricStrip.Metric) -> some View {
        if showsUnit(metric) {
            Text(metric.unit)
                .typeRole(.rowUnit)
                .foregroundStyle(Theme.Palette.ink2)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
        }
    }

    @ViewBuilder
    private func arrow(_ metric: MetricStrip.Metric) -> some View {
        if let arrow = Tone.arrow(metric.direction) {
            Image(systemName: arrow)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(Tone.color(metric.tone))
        }
    }

    /// "11.9" + "strain" reads well; "54%" + "%" would double up. Suppress the
    /// unit only when display_value already spells it out (case-insensitively,
    /// anywhere in the string) — a whitelist of "allowed" characters wrongly
    /// hid the unit for perfectly normal display values like "≈47 ms" or a
    /// "39–45%" range that never actually mentions the unit text itself.
    private func showsUnit(_ metric: MetricStrip.Metric) -> Bool {
        CoachUnitDisplay.shows(unit: metric.unit, displayValue: metric.displayValue)
    }
}

// MARK: Comparison

private struct ComparisonView: View {
    let comparison: Comparison
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            CoachCardLabel(comparison.title)
                .padding(.bottom, 6)
            ForEach(Array(comparison.items.enumerated()), id: \.offset) { _, item in
                row(item)
                    .padding(.vertical, 8)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(comparison.fallback)
    }

    private func row(_ item: Comparison.Item) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5))
                : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
            layout {
                Text(item.label)
                    .font(Theme.FontStyle.sans(15))
                    .foregroundStyle(Theme.Palette.fg1)
                if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 8) }
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    // "47%" is one figure, as the metric strip draws it; other
                    // units sit beside the number in the quieter unit style.
                    Text(ComparisonFormat.current(item))
                        .typeRole(.rowFigure)
                        .foregroundStyle(Theme.Palette.ink)
                    if !item.unit.isEmpty && !ComparisonFormat.hugsValue(item.unit) {
                        Text(item.unit)
                            .typeRole(.rowUnit)
                            .foregroundStyle(Theme.Palette.ink2)
                    }
                }
            }
            layout {
                if let baseline = ComparisonFormat.baseline(item) {
                    Text(baseline)
                        .font(Theme.FontStyle.mono(11))
                        .foregroundStyle(Theme.Palette.fg3)
                }
                if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 0) }
                if let delta = ComparisonFormat.delta(item) {
                    HStack(spacing: 3) {
                        if let arrow = Tone.arrow(item.direction) {
                            Image(systemName: arrow)
                                .font(.system(size: 9, weight: .bold))
                        }
                        Text(delta)
                            .font(Theme.FontStyle.mono(11, weight: .medium))
                    }
                    // A toned row reads like the metric strip; no tone keeps
                    // the neutral ink it always had.
                    .foregroundStyle(item.tone.map(Tone.color) ?? Theme.Palette.fg1)
                }
            }
        }
    }
}

// MARK: Action plan

private struct ActionPlanView: View {
    let plan: ActionPlan
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(plan.title)
                .font(Theme.FontStyle.sans(13, weight: .medium))
                .foregroundStyle(Theme.Palette.fg0)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 8)
            ForEach(Array(plan.sections.enumerated()), id: \.offset) { _, section in
                let layout = dynamicTypeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                    : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 10))
                layout {
                    Text(section.timeframe)
                        .font(Theme.FontStyle.sans(13, weight: .medium))
                        .foregroundStyle(Theme.Palette.fg2)
                        .frame(width: dynamicTypeSize.isAccessibilitySize ? nil : 76, alignment: .leading)
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(section.items.enumerated()), id: \.offset) { _, item in
                            Text(MarkdownView.inline(item, emphasis: Theme.Palette.fg0))
                                .font(Theme.FontStyle.sans(14.5))
                                .foregroundStyle(Theme.Palette.fg1)
                                .lineSpacing(3)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.vertical, 10)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: Data freshness

private struct DataFreshnessView: View {
    let block: DataFreshness
    let api: APIClient
    @State private var state = ""
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            CoachCardLabel("Data freshness")
            ForEach(block.sources, id: \.source) { source in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    let layout = dynamicTypeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
                        : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 10))
                    layout {
                        Text(source.source)
                            .font(Theme.FontStyle.sans(14))
                            .foregroundStyle(Theme.Palette.fg1)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                        if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 8) }
                        Text(dateText(source.lastAvailableDate))
                            .font(Theme.FontStyle.mono(12))
                            .foregroundStyle(Theme.Palette.fg2)
                        Text(source.status.capitalized)
                            .typeRole(.rowNote)
                            .fontWeight(source.status == "fresh" ? .regular : .semibold)
                            .foregroundStyle(source.status == "fresh" ? Theme.Palette.ink2 : Theme.Palette.ink)
                            .frame(minWidth: 52, alignment: dynamicTypeSize.isAccessibilitySize ? .leading : .trailing)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            if block.syncAvailable {
                InkTextButton(state.isEmpty ? "Sync now" : state) {
                    Task {
                        state = "Syncing…"
                        do { _ = try await api.postSync(); state = "Sync requested" } catch { state = "Sync failed" }
                    }
                }
                .disabled(state == "Syncing…")
            }
        }
    }

    private func dateText(_ raw: String?) -> String {
        guard let raw else { return "No data" }
        guard let date = ChartDate.parse(raw) else { return raw }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }
}

// MARK: Workout plan

private struct WorkoutPlanView: View {
    let plan: CoachWorkoutPlanBlock
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5))
                : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 10))
            layout {
                Text(plan.title)
                    .font(Theme.FontStyle.sans(16, weight: .semibold))
                    .foregroundStyle(Theme.Palette.fg0)
                if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 8) }
                if let date = plan.date {
                    Text(ChartDate.parse(date)?.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()) ?? date)
                        .font(Theme.FontStyle.mono(11))
                        .foregroundStyle(Theme.Palette.fg3)
                }
            }
            .padding(.bottom, 8)
            ForEach(Array(plan.exercises.enumerated()), id: \.offset) { _, exercise in
                VStack(alignment: .leading, spacing: 3) {
                    layout {
                        Text(exercise.name)
                            .font(Theme.FontStyle.sans(14.5, weight: .medium))
                            .foregroundStyle(Theme.Palette.fg1)
                        if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 8) }
                        Text(exercise.prescription)
                            .font(Theme.FontStyle.mono(12.5))
                            .foregroundStyle(Theme.Palette.fg0)
                            .multilineTextAlignment(dynamicTypeSize.isAccessibilitySize ? .leading : .trailing)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !exercise.notes.isEmpty {
                        Text(exercise.notes)
                            .font(Theme.FontStyle.sans(12.5))
                            .foregroundStyle(Theme.Palette.fg3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.vertical, 9)
            }
            NavigationLink(destination: PlansView()) {
                HStack(spacing: 4) {
                    Text("Open in Plans")
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                }
                .typeRole(.link)
                .foregroundStyle(Theme.Palette.ink2)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(plan.fallback)
    }
}

// MARK: Evidence

private struct EvidenceView: View {
    let evidence: Evidence
    @State private var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(reduceMotion ? nil : .snappy) { expanded.toggle() }
            } label: {
                HStack(spacing: 10) {
                    Text(evidence.title)
                        .font(Theme.FontStyle.sans(12.5))
                        .foregroundStyle(Theme.Palette.fg2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.Palette.fg3)
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(evidence.title)
            .accessibilityValue(expanded ? "Expanded" : "Collapsed")
            .accessibilityHint("Shows the records, dates, and sources behind this answer")

            if expanded {
                VStack(alignment: .leading, spacing: 8) {
                    Text("\(evidence.dateRange) · \(evidence.recordCount) records · \(evidence.missingDays) missing")
                        .font(Theme.FontStyle.mono(11))
                        .foregroundStyle(Theme.Palette.fg3)
                    if !evidence.sources.isEmpty {
                        Text(evidence.sources.joined(separator: ", "))
                            .font(Theme.FontStyle.sans(12.5))
                            .foregroundStyle(Theme.Palette.fg2)
                    }
                    ForEach(evidence.points, id: \.self) { point in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Circle().fill(Theme.Palette.ink2).frame(width: 4, height: 4)
                                .alignmentGuide(.firstTextBaseline) { d in d[.bottom] + 2 }
                            Text(point)
                                .font(Theme.FontStyle.sans(13))
                                .foregroundStyle(Theme.Palette.fg2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(.leading, 23)
                .padding(.bottom, Theme.Spacing.sm)
                .transition(.opacity)
            }
        }
    }
}
