import SwiftUI

/// "What's new": the changes in a TestFlight build, as a short bulleted list
/// under the day each one landed. Shown once when a new build first opens
/// (`RootView`) and again from Settings → About.
struct WhatsNewSheet: View {
    let whatsNew: WhatsNew

    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// The launch sheet's height once its list is laid out (`WhatsNewLayout.fittedHeight`).
    @State private var fittedHeight: CGFloat?
    @State private var detent: PresentationDetent = .medium

    /// In one column the title sits in the bar's row, beside Done, instead of
    /// a row below a bar that holds nothing else. Side by side (the open
    /// inner display) and at accessibility sizes the page draws it.
    private var titleInBar: Bool { sizeClass != .regular && !dynamicTypeSize.isAccessibilitySize }

    var body: some View {
        NavigationStack {
            // One column; on iPhone Duo's open inner display the title
            // takes the leading page and stays there while the list scrolls
            // on the trailing one, its first heading level with the title.
            SheetPages(trailingRise: WhatsNewLayout.dayGap, firstLines: (.pageTitle, .sectionLabel)) {
                header
            } trailing: {
                changes
            }
            .modifier(PageDrawnTitle(title: WhatsNew.title))
            .sheetDone(identifier: "whats-new-done") { dismiss() }
            .toolbar {
                if titleInBar {
                    if #available(iOS 26.0, *) {
                        ToolbarItem(placement: .topBarLeading) { barTitle }
                            .sharedBackgroundVisibility(.hidden)
                    } else {
                        ToolbarItem(placement: .topBarLeading) { barTitle }
                    }
                }
            }
            .modifier(MeasuresFittedHeight(enabled: whatsNew.kind != .all) { fittedHeight = $0 })
        }
        .presentationDetents(detents, selection: $detent)
        .presentationDragIndicator(.visible)
        .sheetSurface()
        .tint(Theme.Palette.ink)
        .accessibilityIdentifier("whats-new-sheet")
        .onChange(of: fittedHeight) { _, height in
            // Follow the list, unless the person has pulled the sheet up.
            if let height, detent != .large { detent = .height(height) }
        }
    }

    /// The full list from Settings opens at full height. The launch sheet is
    /// as tall as its few changes (a half sheet left a blank band under two),
    /// and half height until they are measured.
    private var detents: Set<PresentationDetent> {
        guard whatsNew.kind != .all else { return [.large] }
        if let fittedHeight { return [.height(fittedHeight), .large] }
        return [.medium, .large]
    }

    private var barTitle: some View {
        Text(WhatsNew.title)
            .typeRole(.pageTitle)
            .foregroundStyle(Theme.Palette.ink)
            .fixedSize()
            .accessibilityAddTraits(.isHeader)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !titleInBar {
                Text(WhatsNew.title)
                    .typeRole(.pageTitle)
                    .foregroundStyle(Theme.Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
            }
            Text(whatsNew.subtitle)
                .typeRole(.heroCaption)
                .foregroundStyle(Theme.Palette.ink2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, titleInBar ? 0 : 6)
            if let build = WhatsNew.versionCaption() {
                Text(build)
                    .typeRole(.chartLabel)
                    .monospacedDigit()
                    .foregroundStyle(Theme.Palette.ink2)
                    .padding(.top, 10)
                    .accessibilityIdentifier("whats-new-build")
            }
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
                VStack(alignment: .leading, spacing: WhatsNewLayout.changeGap) {
                    ForEach(day.changes) { change in
                        ChangeLine(title: change.title)
                    }
                }
                .padding(.top, 10)
            }
        }
    }
}

/// Reports how tall the sheet must be to show its scroll view's content
/// whole: the content and the bar above it. A height detent is measured
/// above the home indicator, so the bottom inset is not added. Before iOS 18
/// nothing is measured and the sheet keeps its half height.
private struct MeasuresFittedHeight: ViewModifier {
    let enabled: Bool
    let action: (CGFloat) -> Void

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *), enabled {
            content.onScrollGeometryChange(for: CGFloat.self) { geometry in
                WhatsNewLayout.fittedHeight(content: geometry.contentSize.height, topInset: geometry.contentInsets.top)
            } action: { _, height in
                if height > 0 { action(height) }
            }
        } else {
            content
        }
    }
}

/// The sheet's vertical rhythm.
enum WhatsNewLayout {
    /// The launch sheet's height: its content under the bar, rounded up to a
    /// whole point so a sub-point change doesn't move the sheet.
    static func fittedHeight(content: CGFloat, topInset: CGFloat) -> CGFloat {
        (content + topInset).rounded(.up)
    }

    /// Space above each day's heading.
    static let dayGap: CGFloat = 28
    /// Space between two changes of one day.
    static let changeGap: CGFloat = 12
}

/// One change: a bullet and its sentence, read by VoiceOver as the sentence.
private struct ChangeLine: View {
    let title: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("•")
                .typeRole(.value)
                .foregroundStyle(Theme.Palette.ink2)
                .accessibilityRepresentation { EmptyView() }
            Text(title)
                .typeRole(.value)
                .foregroundStyle(Theme.Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }
}
