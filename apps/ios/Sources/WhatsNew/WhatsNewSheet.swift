import SwiftUI

/// "What's new in build 265": the changes in a TestFlight build, as a short
/// bulleted list under the day each one landed. Shown once when a new build
/// first opens (`RootView`) and again from Settings → About.
struct WhatsNewSheet: View {
    let whatsNew: WhatsNew

    @Environment(\.dismiss) private var dismiss

    /// The sheet's own width and where the hinge crosses it, if it does.
    @State private var fold = WhatsNewLayout.Fold()

    var body: some View {
        NavigationStack {
            ScrollView {
                content
                    .padding(.top, 4)
                    .padding(.bottom, 32)
            }
            .scrollBounceBehavior(.basedOnSize)
            .onGeometryChange(for: WhatsNewLayout.Fold.self) { proxy in
                WhatsNewLayout.Fold(width: proxy.size.width, hinge: Self.hinge(in: proxy))
            } action: { fold = $0 }
            .background(Theme.Palette.canvas)
            .modifier(PageDrawnTitle(title: "What’s new"))
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("whats-new-done")
                }
            }
        }
        .presentationDetents(whatsNew.kind == .all ? [.large] : [.medium, .large])
        .presentationDragIndicator(.visible)
        .tint(Theme.Palette.ink)
        .accessibilityIdentifier("whats-new-sheet")
    }

    /// One column; on iPhone Duo's open inner display, where the centred sheet
    /// straddles the hinge, the title on the leading page and the list on the
    /// trailing one, so no line runs across the crease.
    @ViewBuilder
    private var content: some View {
        if let columns = WhatsNewLayout.columns(fold) {
            HStack(alignment: .top, spacing: 0) {
                header.frame(width: columns.leading.upperBound - columns.leading.lowerBound, alignment: .leading)
                    .padding(.leading, columns.leading.lowerBound)
                changes.frame(width: columns.trailing.upperBound - columns.trailing.lowerBound, alignment: .leading)
                    .padding(.leading, columns.trailing.lowerBound - columns.leading.upperBound)
                    // The list's first heading lines up with the title.
                    .padding(.top, -WhatsNewLayout.dayGap)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(alignment: .leading, spacing: 0) { header; changes }
                .padding(.horizontal, WhatsNewLayout.margin)
                // A readable measure when the sheet is wide.
                .frame(maxWidth: 560, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(whatsNew.title)
                .typeRole(.pageTitle)
                .foregroundStyle(Theme.Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(whatsNew.subtitle)
                .typeRole(.heroCaption)
                .foregroundStyle(Theme.Palette.ink2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var changes: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(whatsNew.days()) { day in
                Text(day.heading)
                    .typeRole(.sectionLabel)
                    .foregroundStyle(Theme.Palette.ink2)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.top, WhatsNewLayout.dayGap)
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(day.changes) { change in
                        ChangeLine(title: change.title)
                    }
                }
                .padding(.top, 10)
            }
        }
    }

    /// The vertical fold crossing the sheet, in the sheet's own coordinates.
    private static func hinge(in proxy: GeometryProxy) -> ClosedRange<CGFloat>? {
        guard #available(iOS 27.1, *) else { return nil }
        let regions = proxy.reservedRegions(kind: .division, options: .includeInactive).map(\.frame)
        return FoldGeometry.hinge(regions: regions, width: proxy.size.width)
    }
}

/// Where the sheet's text goes around a hinge.
enum WhatsNewLayout {
    struct Fold: Equatable {
        var width: CGFloat = 0
        var hinge: ClosedRange<CGFloat>?
    }

    /// Text inset from the sheet's edges.
    static let margin: CGFloat = 24
    /// Space between the hinge and the text on either side of it.
    static let hingeGap: CGFloat = 24
    /// Space above each day's heading.
    static let dayGap: CGFloat = 28
    /// Narrower than this, a page is too tight to read; keep one column.
    static let minimumColumn: CGFloat = 220

    /// The two text columns either side of the hinge, in the sheet's
    /// coordinates, or nil for one column (no hinge, or a page too narrow).
    static func columns(_ fold: Fold) -> (leading: ClosedRange<CGFloat>, trailing: ClosedRange<CGFloat>)? {
        guard let hinge = fold.hinge, fold.width > 0 else { return nil }
        let leadingEnd = hinge.lowerBound - hingeGap
        let trailingStart = hinge.upperBound + hingeGap
        let trailingEnd = fold.width - margin
        // Checked before the ranges exist: a range whose end precedes its start traps.
        guard leadingEnd - margin >= minimumColumn, trailingEnd - trailingStart >= minimumColumn else { return nil }
        return (margin ... leadingEnd, trailingStart ... trailingEnd)
    }
}

/// One change: a bullet and its sentence, read by VoiceOver as the sentence.
private struct ChangeLine: View {
    let title: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("•")
                .typeRole(.value)
                .foregroundStyle(Theme.Palette.ink2)
                .accessibilityHidden(true)
            Text(title)
                .typeRole(.value)
                .foregroundStyle(Theme.Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }
}
