import SwiftUI

/// A message waiting behind a running reply. Not part of the transcript rows,
/// so history reloads never touch it. It reads as the question it will become,
/// in `ink2`, with one quiet line under it: "Queued until Coach answers. Remove".
struct QueuedMessageBubble: View {
    let draft: ChatDraft
    let isPaused: Bool
    let onRemove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !draft.images.isEmpty {
                ChatThumbnails(images: draft.images, size: 76, accessibilityLabel: "Queued attached image")
                    .opacity(0.72)
            }
            let text = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty {
                Text(text)
                    .typeRole(.heroCaption)
                    .fontWeight(.semibold)
                    .foregroundStyle(Theme.Palette.ink2)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            (Text(isPaused ? "Queued, paused. " : "Queued until Coach answers. ")
                + Text("Remove").fontWeight(.semibold).foregroundColor(Theme.Palette.ink))
                .typeRole(.rowNote)
                .foregroundStyle(Theme.Palette.ink2)
                .frame(minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture(perform: onRemove)
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel("Remove queued message")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }
}

/// Small image previews, rounded and unoutlined.
struct ChatThumbnails: View {
    let images: [PendingChatImage]
    var size: CGFloat = 76
    var accessibilityLabel = "Pending attached image"

    var body: some View {
        HStack(spacing: 6) {
            ForEach(images) { attachment in
                if let image = attachment.image {
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: size, height: size)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .accessibilityLabel(accessibilityLabel)
                }
            }
        }
    }
}
