import SwiftUI

/// A message waiting behind a running reply. Not part of the transcript rows,
/// so history reloads never touch it.
struct QueuedMessageBubble: View {
    let draft: ChatDraft
    let isPaused: Bool
    let onRemove: () -> Void

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            if !draft.images.isEmpty {
                HStack(spacing: 6) {
                    ForEach(draft.images) { attachment in
                        if let image = attachment.image {
                            Image(uiImage: image)
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                                .frame(width: 76, height: 76)
                                .clipShape(RoundedRectangle(cornerRadius: 11))
                                .accessibilityLabel("Queued attached image")
                        }
                    }
                }
                .opacity(0.72)
            }
            let text = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty {
                Text(text)
                    .font(Theme.FontStyle.sans(15))
                    .foregroundStyle(Theme.Palette.fg0.opacity(0.7))
                    .lineSpacing(3)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(Theme.Palette.bg3.opacity(0.6))
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(
                                Theme.Palette.borderDefault,
                                style: StrokeStyle(lineWidth: 1, dash: [4, 3])
                            )
                    )
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 2) {
                Label(isPaused ? "Queued, paused" : "Queued", systemImage: "clock")
                    .font(Theme.FontStyle.sans(11))
                    .foregroundStyle(Theme.Palette.fg3)
                Button(action: onRemove) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.Palette.fg2)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove queued message")
            }
        }
        .padding(.leading, 48)
        .frame(maxWidth: .infinity, alignment: .trailing)
        .accessibilityElement(children: .contain)
    }
}
