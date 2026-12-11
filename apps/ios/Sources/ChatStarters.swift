import SwiftUI

/// A question a new conversation offers above the composer. The chip shows
/// the short `label`; a tap sends the whole `prompt`.
struct ChatStarter: Equatable, Identifiable {
    let label: String
    let prompt: String

    var id: String { prompt }
}

/// The questions a blank chat offers, and when it offers them.
enum ChatStarters {
    static let all: [ChatStarter] = [
        ChatStarter(label: "Why is my recovery where it is today?",
                    prompt: "Why is my recovery where it is today?"),
        ChatStarter(label: "Running week vs last month",
                    prompt: "How did my running week compare to last month?"),
        ChatStarter(label: "3-day plan around my recovery",
                    prompt: "Build a 3-day plan around this week’s recovery.")
    ]

    /// Only on a blank page with an empty composer and nothing running: once
    /// there is a draft, a picture or a reply under way they only crowd it.
    static func shows(blankPage: Bool, text: String, imageCount: Int, busy: Bool, dictating: Bool) -> Bool {
        blankPage && !busy && !dictating && imageCount == 0
            && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// The starter questions as chips that wrap, leading-aligned, just above the
/// composer. A tap asks the question straight away.
struct ChatStarterChips: View {
    var starters: [ChatStarter] = ChatStarters.all
    let onAsk: (String) -> Void

    var body: some View {
        StarterFlow(spacing: Theme.Spacing.xs) {
            ForEach(starters) { starter in
                Button {
                    onAsk(starter.prompt)
                } label: {
                    Text(starter.label)
                        .typeRole(.link)
                        .foregroundStyle(Theme.Palette.ink)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .frame(minHeight: 36)
                        .background(Theme.Palette.ground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        // A 44 pt target around the 36 pt chip.
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                }
                .buttonStyle(StarterChipButtonStyle())
                .accessibilityLabel(starter.prompt)
                .accessibilityHint("Asks Coach")
                .accessibilityIdentifier("chat-starter")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("chat-starters")
    }
}

/// Dims a chip while it is pressed.
private struct StarterChipButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.55 : 1)
    }
}

/// Lays chips in rows, leading-aligned, wrapping when the width runs out. A
/// chip wider than the row gets the whole row and wraps its own words.
struct StarterFlow: Layout {
    var spacing: CGFloat = 8
    /// The gap between rows (`spacing` is the gap along a row).
    var lineSpacing: CGFloat = 0

    /// Each chip's origin, and the total size, for chip `widths`/`heights`
    /// laid into rows no wider than `maxWidth`.
    static func frames(widths: [CGFloat], heights: [CGFloat], maxWidth: CGFloat, spacing: CGFloat,
                       lineSpacing: CGFloat = 0) -> (origins: [CGPoint], size: CGSize) {
        var origins: [CGPoint] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var usedWidth: CGFloat = 0
        for (width, height) in zip(widths, heights) {
            let w = min(width, maxWidth)
            if x > 0, x + w > maxWidth {
                y += rowHeight + lineSpacing
                x = 0
                rowHeight = 0
            }
            origins.append(CGPoint(x: x, y: y))
            x += w + spacing
            usedWidth = max(usedWidth, x - spacing)
            rowHeight = max(rowHeight, height)
        }
        return (origins, CGSize(width: usedWidth, height: y + rowHeight))
    }

    private func measure(_ subviews: Subviews, maxWidth: CGFloat) -> (widths: [CGFloat], heights: [CGFloat]) {
        let widths = subviews.map { min($0.sizeThatFits(.unspecified).width, maxWidth) }
        let heights = zip(subviews, widths).map { subview, width in
            subview.sizeThatFits(ProposedViewSize(width: width, height: nil)).height
        }
        return (widths, heights)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        let (widths, heights) = measure(subviews, maxWidth: maxWidth)
        let size = Self.frames(widths: widths, heights: heights, maxWidth: maxWidth, spacing: spacing,
                               lineSpacing: lineSpacing).size
        return CGSize(width: proposal.width ?? size.width, height: size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let (widths, heights) = measure(subviews, maxWidth: bounds.width)
        let origins = Self.frames(widths: widths, heights: heights, maxWidth: bounds.width, spacing: spacing,
                                  lineSpacing: lineSpacing).origins
        for (index, subview) in subviews.enumerated() {
            subview.place(at: CGPoint(x: bounds.minX + origins[index].x, y: bounds.minY + origins[index].y),
                          proposal: ProposedViewSize(width: widths[index], height: heights[index]))
        }
    }
}
