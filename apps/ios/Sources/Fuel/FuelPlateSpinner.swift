import SwiftUI

/// Fuel's "reading your meal" mark: a plate being portioned. Eight wedges
/// fill one after another around the rim, each landing with a small
/// overshoot. Once the plate is full it empties and the next round starts
/// an eighth of a turn further on, so the mark slowly turns and never
/// looks like it is restarting. In ink, on an ink3 rim.
///
/// It shows only while an estimate runs, so it loops only then. With Reduce
/// Motion it is a still plate, five wedges filled.
struct FuelPlateSpinner: View {
    var size: CGFloat = 30
    /// An empty plate, still: the estimate hasn't started.
    var empty = false

    static let wedges = 8
    /// One wedge landing.
    static let beat: Double = 0.14
    /// The full plate held, then emptied, before the next round.
    static let rest: Double = 0.42

    static var round: Double { Double(wedges) * beat + rest }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start = Date()

    /// How far each wedge has landed (0 empty, 1 full; briefly over 1 as it
    /// settles), and how much of the plate is still showing as the round ends.
    static func frame(at elapsed: Double) -> (fills: [Double], fade: Double, turn: Double) {
        let roundIndex = (elapsed / round).rounded(.down)
        let t = elapsed - roundIndex * round
        let fills = (0..<wedges).map { i -> Double in
            let local = (t - Double(i) * beat) / (beat * 1.6)
            return overshoot(min(max(local, 0), 1))
        }
        let fadeStart = Double(wedges) * beat + rest * 0.35
        let fade = t < fadeStart ? 1 : max(0, 1 - (t - fadeStart) / (round - fadeStart))
        return (fills, fade, roundIndex)
    }

    /// Ease-out with a little overshoot (back-out), so each wedge "lands".
    static func overshoot(_ x: Double) -> Double {
        let c1 = 1.9, c3 = c1 + 1
        let p = x - 1
        return 1 + c3 * p * p * p + c1 * p * p
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: nil, paused: reduceMotion || empty)) { context in
            let elapsed = context.date.timeIntervalSince(start)
            let frame = empty
                ? (fills: [Double](repeating: 0, count: Self.wedges), fade: 1.0, turn: 0.0)
                : reduceMotion
                ? (fills: (0..<Self.wedges).map { $0 < 5 ? 1.0 : 0 }, fade: 1.0, turn: 0.0)
                : Self.frame(at: elapsed)
            Canvas { context, canvas in
                let center = CGPoint(x: canvas.width / 2, y: canvas.height / 2)
                let rim = min(canvas.width, canvas.height) / 2
                let lineWidth = max(1.5, rim * 0.12)
                // The plate.
                let plate = Path(ellipseIn: CGRect(x: center.x - rim + lineWidth / 2, y: center.y - rim + lineWidth / 2,
                                                   width: (rim - lineWidth / 2) * 2, height: (rim - lineWidth / 2) * 2))
                context.stroke(plate, with: .color(Theme.Palette.ink3), lineWidth: lineWidth)
                // The portions, inside the rim with a hairline gap between wedges.
                let inner = rim - lineWidth * 2.1
                let span = 360.0 / Double(Self.wedges)
                let gap = 7.0
                let base = -90.0 + frame.turn * span
                for (i, fill) in frame.fills.enumerated() where fill > 0.001 {
                    let startAngle = base + Double(i) * span + gap / 2
                    let radius = inner * (0.35 + 0.65 * fill)
                    var wedge = Path()
                    wedge.move(to: center)
                    wedge.addArc(center: center, radius: radius,
                                 startAngle: .degrees(startAngle), endAngle: .degrees(startAngle + span - gap),
                                 clockwise: false)
                    wedge.closeSubpath()
                    context.fill(wedge, with: .color(Theme.Palette.ink.opacity(min(1, fill) * frame.fade)))
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

#Preview("Plate spinner") {
    HStack(spacing: 24) {
        FuelPlateSpinner(size: 22)
        FuelPlateSpinner()
        FuelPlateSpinner(size: 56)
    }
    .padding(40)
    .background(Theme.Palette.canvas)
}
