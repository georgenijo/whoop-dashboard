import SwiftUI

/// A stepped track for a choice of a few levels: a thin line, a dot for each
/// stop and a thumb on the chosen one. The level's name is shown once, by
/// whoever draws the track, never under its ends. The thumb follows the
/// finger from stop to stop; the choice is made once, when the finger lifts
/// on a different stop. With nothing chosen (a model on its own default)
/// there is no thumb until a stop is touched.
struct ReasoningTrack: View {
    /// Each stop's name, in order: read out by VoiceOver, never drawn.
    let stops: [String]
    let selected: Int?
    let enabled: Bool
    let commit: (Int) -> Void

    @State private var dragIndex: Int?
    @State private var pressing = false

    /// Space at each end so the thumb stays inside the control.
    static let endInset: CGFloat = 11
    private static let thumb: CGFloat = 22
    private static let halo: CGFloat = 48
    static let trackHeight: CGFloat = 44

    /// The stop nearest `x` on a control `width` wide; clamped to the stops.
    static func index(at x: CGFloat, width: CGFloat, count: Int) -> Int {
        guard count > 1 else { return 0 }
        let usable = max(width - 2 * endInset, 1)
        let fraction = (x - endInset) / usable
        return min(max(Int((fraction * CGFloat(count - 1)).rounded()), 0), count - 1)
    }

    /// The stop VoiceOver's swipe up or down moves to: one either side of the
    /// chosen stop, or the first stop either way when nothing is chosen.
    static func adjusted(from selected: Int?, increment: Bool, count: Int) -> Int? {
        guard count > 0 else { return nil }
        guard let selected else { return increment ? 0 : count - 1 }
        let next = selected + (increment ? 1 : -1)
        return (0..<count).contains(next) ? next : nil
    }

    private var count: Int { stops.count }

    /// The stop the thumb sits on, if any.
    private var shown: Int? {
        guard let index = dragIndex ?? selected, count > 0 else { return nil }
        return min(max(index, 0), count - 1)
    }

    var body: some View {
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
        .opacity(enabled ? 1 : 0.5)
        .allowsHitTesting(enabled)
        .sensoryFeedback(.selection, trigger: shown)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Reasoning")
        .accessibilityValue(shown.map { stops[$0] } ?? "Model default")
        .accessibilityAdjustableAction { direction in
            guard enabled,
                  let next = Self.adjusted(from: selected, increment: direction == .increment, count: count)
            else { return }
            commit(next)
        }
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
            if let shown {
                Capsule()
                    .fill(Theme.Palette.ink)
                    .frame(width: max(x(shown) - inset, 0), height: 2)
                    .offset(x: inset)
            }
            ForEach(0..<count, id: \.self) { index in
                Circle()
                    .fill(shown.map { index <= $0 } == true ? Theme.Palette.ink : Theme.Palette.ink3)
                    .frame(width: 6, height: 6)
                    .offset(x: x(index) - 3)
            }
            if let shown {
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
        }
        .frame(width: width, height: Self.trackHeight, alignment: .leading)
        .animation(.easeOut(duration: 0.12), value: shown)
        .animation(.easeOut(duration: 0.12), value: pressing)
    }
}
