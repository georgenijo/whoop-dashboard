import SwiftUI

/// The data behind one call of what Coach read: the topic as the title, the
/// days and count under it, the digest's sentence set like a hero caption, a
/// neutral `Landform` of the series, then the points newest first as quiet
/// rows with the date as the figure. Nothing is boxed.
///
/// Opened from a line in `CoachWorkSteps`, finished or live. Every figure is
/// the server's, computed from the full data; nothing here is estimated.
struct CoachReadDataSheet: View {
    let detail: CoachReadSummary.Detail

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            // One column; on iPhone Duo's open inner display the words take
            // the page before the crease and the data the page after it.
            SheetPages(spacing: Theme.Spacing.md) {
                header
            } trailing: {
                VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                    CoachReadLandform(detail: detail)
                    rows
                }
            }
            .modifier(PageDrawnTitle(title: detail.title))
            .sheetDone(identifier: "coach-read-data-done") { dismiss() }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .sheetSurface()
        .tint(Theme.Palette.ink)
        .accessibilityIdentifier("coach-read-data")
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            Text(detail.title)
                .typeRole(.pageTitle)
                .foregroundStyle(Theme.Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(detail.subtitle)
                .typeRole(.date)
                .foregroundStyle(Theme.Palette.ink2)
                .fixedSize(horizontal: false, vertical: true)
            if detail.summary != nil {
                let caption = detail.caption
                HeroCaptionView(lead: caption.lead, rest: caption.rest)
                    .padding(.top, Theme.Spacing.xs)
            }
        }
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(detail.newestFirst) { point in
                MarginRow(figure: .date(CoachReadSummary.dayText(point.date) ?? point.date),
                          label: CoachReadSummary.valueText(point.value, unit: detail.unit),
                          note: point.note)
            }
        }
    }
}

/// The series as a `Landform` on neutral ground: a dotted average line with
/// its label, and the first and last day along the foot. It bleeds to the
/// sheet's edges, so it is drawn wider than its column and pulled back out.
private struct CoachReadLandform: View {
    let detail: CoachReadSummary.Detail

    @State private var width: CGFloat = 0
    static let height: CGFloat = 168
    static let bleed = SheetSurface.margin

    var body: some View {
        Color.clear
            .frame(height: Self.height)
            .frame(maxWidth: .infinity)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .overlay(alignment: .topLeading) {
                if width > 0 { landform(width: width) }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilitySummary)
    }

    private func landform(width: CGFloat) -> some View {
        let full = width + 2 * Self.bleed
        let samples = CoachReadSummary.landformSamples(detail.points)
        let layout = LandformShape.Layout(
            size: CGSize(width: full, height: Self.height), startX: -24,
            nowX: Self.bleed + width - 7, band: 150, floor: 68)
        let shape = LandformShape.make(
            samples: samples.samples, days: samples.days, average: detail.average, layout: layout,
            sigma: detail.points.count <= 14 ? LandformShape.Sigma.exact : LandformShape.Sigma.metricMonth)
        return Landform(
            shape: shape, fill: .ground,
            averageLabel: detail.average.map { "Average \(CoachReadSummary.valueText($0, unit: nil))" },
            startLabel: CoachReadSummary.dayText(detail.newestFirst.last?.date),
            endLabel: CoachReadSummary.dayText(detail.newestFirst.first?.date),
            leadingEdge: Self.bleed, trailingEdge: Self.bleed + width, labelInset: 27)
            .frame(width: full, height: Self.height, alignment: .topLeading)
            .offset(x: -Self.bleed)
    }

    private var accessibilitySummary: String {
        let ordered = detail.newestFirst
        guard let first = ordered.last, let last = ordered.first else { return detail.title }
        return "\(detail.title) from \(CoachReadSummary.dayText(first.date) ?? first.date) to \(CoachReadSummary.dayText(last.date) ?? last.date)"
    }
}

#Preview("Read data") {
    CoachReadDataSheet(detail: .init(
        title: "Strain", subtitle: "Nov 26 to Dec 10, 13 days",
        summary: "Averaged 10.3. Highest 20.5 on Dec 6, five days above 15.", unit: nil,
        points: (0..<13).map { .init(date: String(format: "2026-12-%02d", $0 + 1), value: 6 + Double(($0 * 7) % 11), note: "of 2,150") }))
}
