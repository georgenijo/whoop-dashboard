import SwiftUI

/// "What's new": the changes in a TestFlight build, as a short bulleted list
/// under the day each one landed. Shown once when a new build first opens
/// (`RootView`) and again from Settings → About.
struct WhatsNewSheet: View {
    let whatsNew: WhatsNew

    @Environment(\.dismiss) private var dismiss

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
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("whats-new-done")
                }
            }
        }
        .presentationDetents(whatsNew.kind == .all ? [.large] : [.medium, .large])
        .presentationDragIndicator(.visible)
        .sheetSurface()
        .tint(Theme.Palette.ink)
        .accessibilityIdentifier("whats-new-sheet")
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(WhatsNew.title)
                .typeRole(.pageTitle)
                .foregroundStyle(Theme.Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(whatsNew.subtitle)
                .typeRole(.heroCaption)
                .foregroundStyle(Theme.Palette.ink2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
            if let build = whatsNew.buildCaption {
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

/// The sheet's vertical rhythm.
enum WhatsNewLayout {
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
