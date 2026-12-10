import SwiftUI

/// What the composer's row turns into while dictating: Cancel, the live
/// waveform, the elapsed time, and the check that transcribes.
struct DictationRow: View {
    let controller: DictationController
    let height: CGFloat
    let diameter: CGFloat
    let targetWidth: CGFloat
    /// A glyph's size, grown with the composer's controls.
    let glyph: (CGFloat) -> CGFloat

    private var busy: Bool { controller.phase == .preparing || controller.phase == .transcribing }

    var body: some View {
        HStack(spacing: 0) {
            Button {
                controller.cancel()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: glyph(15), weight: .semibold))
                    .foregroundStyle(Theme.Palette.ink)
                    .frame(width: targetWidth, height: height)
                    .contentShape(ComposerHitTarget())
            }
            .buttonStyle(ChatPressStyle())
            .accessibilityLabel("Cancel dictation")
            .accessibilityIdentifier("chat-dictation-cancel")

            DictationWaveform(controller: controller, maxHeight: min(DictationWaveform.barHeight, height - 4))
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 4)

            DictationElapsed(controller: controller)
                .padding(.horizontal, 6)

            Button {
                controller.confirm()
            } label: {
                ZStack {
                    Circle().fill(Theme.Palette.button)
                    if busy {
                        ProgressView()
                            .controlSize(.small)
                            .tint(Theme.Palette.buttonInk)
                    } else {
                        Image(systemName: "checkmark")
                            .font(.system(size: glyph(14), weight: .bold))
                            .foregroundStyle(Theme.Palette.buttonInk)
                    }
                }
                .frame(width: diameter, height: diameter)
                .frame(width: targetWidth, height: height)
                .contentShape(ComposerHitTarget())
            }
            .buttonStyle(ChatPressStyle())
            .disabled(controller.phase != .recording)
            .accessibilityLabel(busy ? "Transcribing" : "Insert dictation")
            .accessibilityIdentifier("chat-dictation-confirm")
        }
        .frame(height: height)
    }
}

/// Minutes and seconds in system tabular digits, so the width never jitters.
private struct DictationElapsed: View {
    let controller: DictationController

    var body: some View {
        Text(DictationRules.elapsedLabel(seconds: controller.elapsedSeconds))
            .font(.system(size: 13, weight: .medium).monospacedDigit())
            .foregroundStyle(Theme.Palette.ink2)
            .lineLimit(1)
            .fixedSize()
            .accessibilityLabel("Recording, \(controller.elapsedSeconds) seconds")
    }
}

/// The last samples as 2 pt bars about 5 pt apart, as many as fit, newest
/// on the right.
struct DictationWaveform: View {
    static let barHeight: CGFloat = 32
    static let minimumBarHeight: CGFloat = 2
    static let barWidth: CGFloat = 2
    static let barPitch: CGFloat = 5

    let controller: DictationController
    let maxHeight: CGFloat
    @State private var barCount = 0

    var body: some View {
        let levels = controller.levels
        HStack(spacing: 0) {
            ForEach(0..<barCount, id: \.self) { index in
                let level = levels[max(0, levels.count - barCount + index)]
                Capsule()
                    .fill(Theme.Palette.ink)
                    .frame(width: Self.barWidth,
                           height: Self.minimumBarHeight + level * (maxHeight - Self.minimumBarHeight))
                    .opacity(0.22 + 0.78 * level)
                    .animation(.easeOut(duration: 0.1), value: level)
                    .frame(maxWidth: .infinity)
            }
        }
        .frame(maxWidth: .infinity, minHeight: maxHeight, maxHeight: maxHeight)
        .onGeometryChange(for: Int.self) { proxy in
            max(1, min(DictationRules.sampleCount, Int(proxy.size.width / Self.barPitch)))
        } action: { barCount = $0 }
        .accessibilityHidden(true)
    }
}

/// The row turning over like a card about its horizontal axis: the draft
/// tips away as the dictation row comes up from below, and back.
struct DictationFlip: ViewModifier {
    /// 0 when facing the reader, ±90 when edge-on and out of sight.
    let degrees: Double
    let height: CGFloat
    let reduceMotion: Bool

    func body(content: Content) -> some View {
        let shown = 1 - min(1, abs(degrees) / 90)
        if reduceMotion {
            content.opacity(shown < 1 ? 0 : 1)
        } else {
            content
                .rotation3DEffect(.degrees(degrees), axis: (x: 1, y: 0, z: 0), perspective: 0.6)
                .offset(y: -height / 2 * sin(degrees * .pi / 180))
                .opacity(shown)
        }
    }
}
