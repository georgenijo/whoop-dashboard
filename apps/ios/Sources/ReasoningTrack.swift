import SwiftUI

/// A stepped track for a choice of a few levels: a thin line, a dot for each
/// stop, a thumb on the chosen one, and the first and last stop named under
/// its ends. The thumb follows the finger from stop to stop; the choice is
/// made once, when the finger lifts on a different stop.
struct ReasoningTrack: View {
    /// Each stop's name, in order. The first and last are drawn under the ends.
    let stops: [String]
    let selected: Int
    let enabled: Bool
    let commit: (Int) -> Void

    @State private var dragIndex: Int?
    @State private var pressing = false

    /// Space at each end so the thumb stays inside the control.
    static let endInset: CGFloat = 11
    private static let thumb: CGFloat = 22
    private static let halo: CGFloat = 48
    private static let trackHeight: CGFloat = 44

    /// The stop nearest `x` on a control `width` wide; clamped to the stops.
    static func index(at x: CGFloat, width: CGFloat, count: Int) -> Int {
        guard count > 1 else { return 0 }
        let usable = max(width - 2 * endInset, 1)
        let fraction = (x - endInset) / usable
        return min(max(Int((fraction * CGFloat(count - 1)).rounded()), 0), count - 1)
    }

    private var count: Int { stops.count }
    private var shown: Int { min(max(dragIndex ?? selected, 0), max(count - 1, 0)) }

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geometry in
                track(width: geometry.size.width)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                pressing = true
                                dragIndex = Self.index(at: value.location.x, width: geometry.size.width, count: count)
                            }
                            .onEnded { value in
                                let index = Self.index(at: value.location.x, width: geometry.size.width, count: count)
                                pressing = false
                                dragIndex = nil
                                if index != selected { commit(index) }
                            }
                    )
            }
            .frame(height: Self.trackHeight)
            HStack {
                Text(stops.first ?? "")
                Spacer(minLength: 8)
                if count > 1 { Text(stops.last ?? "") }
            }
            .typeRole(.chartLabel)
            .foregroundStyle(Theme.Palette.ink2)
            .lineLimit(1)
            .frame(height: 18)
        }
        .opacity(enabled ? 1 : 0.5)
        .allowsHitTesting(enabled)
        .sensoryFeedback(.selection, trigger: shown)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Reasoning")
        .accessibilityValue(stops.indices.contains(shown) ? stops[shown] : "")
        .accessibilityAdjustableAction { direction in
            guard enabled else { return }
            let next = shown + (direction == .increment ? 1 : -1)
            if stops.indices.contains(next) { commit(next) }
        }
        .accessibilityIdentifier("coach-reasoning-track")
    }

    private func track(width: CGFloat) -> some View {
        let inset = Self.endInset
        let step = count > 1 ? (width - 2 * inset) / CGFloat(count - 1) : 0
        let x = { (index: Int) in inset + CGFloat(index) * step }
        return ZStack(alignment: .leading) {
            Capsule()
                .fill(Theme.Palette.ink3)
                .frame(width: max(width - 2 * inset, 0), height: 2)
                .offset(x: inset)
            Capsule()
                .fill(Theme.Palette.ink)
                .frame(width: max(x(shown) - inset, 0), height: 2)
                .offset(x: inset)
            ForEach(0..<count, id: \.self) { index in
                Circle()
                    .fill(index <= shown ? Theme.Palette.ink : Theme.Palette.ink3)
                    .frame(width: 6, height: 6)
                    .offset(x: x(index) - 3)
            }
            Circle()
                .fill(Theme.Palette.ink.opacity(0.16))
                .frame(width: Self.halo, height: Self.halo)
                .offset(x: x(shown) - Self.halo / 2)
                .opacity(pressing ? 1 : 0)
            Circle()
                .fill(Theme.Palette.ink)
                .frame(width: Self.thumb, height: Self.thumb)
                .offset(x: x(shown) - Self.thumb / 2)
        }
        .frame(width: width, height: Self.trackHeight, alignment: .leading)
        .animation(.easeOut(duration: 0.12), value: shown)
        .animation(.easeOut(duration: 0.12), value: pressing)
    }
}
