import Foundation
import ImageIO
import SwiftUI
import UIKit

struct PendingChatImage: Identifiable, Hashable {
    let id: UUID
    let jpegData: Data
    let width: Int
    let height: Int

    var image: UIImage? {
        UIImage(data: jpegData)
    }
}

struct ChatDraft: Equatable {
    var text: String
    var images: [PendingChatImage]
}

struct ChatSubmission: Equatable {
    let draft: ChatDraft
    let modelPref: String
}

enum ChatLayoutRules {
    /// The widest a line of an answer runs: about 75 characters at the
    /// default text size, the system's readable width.
    static let readingMeasure: CGFloat = 640

    /// Widest the conversation and its composer grow: the reading measure
    /// and the folded text inset each side. On a wide pane (iPad, a large
    /// Stage Manager window) text, charts and the composer share this one
    /// centered column, so every edge lines up.
    static let readingColumn: CGFloat = readingMeasure + 2 * PaneGeometry.foldedInset

    /// Where the conversation's column starts inside the view it was given.
    ///
    /// The hinge is a fact of the window, so it is compared with where this
    /// view sits in the window (`minX`), never with the view's own zero.
    /// Beside the list the view already starts after the fold. Wherever the
    /// fold falls inside the view (the list hidden, or a list narrower than
    /// the left page), the column starts where the hinge ends, so nothing
    /// sits on the crease. A display with no hinge (iPad) has nothing to avoid.
    static func columnStart(hinge: ClosedRange<CGFloat>?, minX: CGFloat = 0, width: CGFloat) -> CGFloat {
        guard let hinge, hinge.upperBound > minX, hinge.lowerBound < minX + width else { return 0 }
        return max(0, min(hinge.upperBound - minX, width))
    }

    /// The most of the conversation's height a notice's sentence may take
    /// above the composer; past it the sentence scrolls inside its card.
    static let noticeShare: CGFloat = 0.3

    /// The height of a notice's sentence: what it asks for, up to its share
    /// of a `pane` tall conversation.
    static func noticeTextHeight(content: CGFloat, pane: CGFloat) -> CGFloat {
        guard pane > 0 else { return content }
        return min(content, (pane * noticeShare).rounded())
    }

    /// A horizontal inset wider than a landscape iPhone's sensor housing
    /// (about 60 pt) is the system side rail on iPhone Duo.
    static let sideRailMinimumInset: CGFloat = 80

    /// A bottom inset this tall means a bar, such as the floating tab bar, sits
    /// along the bottom edge. The Duo cover display reports about 43 pt with its
    /// bars on the rail; a tab bar alone is taller than this.
    static let bottomBarMinimumInset: CGFloat = 56

    /// True when the system bars sit on a side rail rather than along the
    /// bottom edge, so the bottom safe area has no home indicator to clear.
    /// A bottom inset that holds a bar is never dropped: the composer would
    /// slide under the tab bar.
    /// iPad never draws its bars on a rail: a short bottom inset there is the
    /// home indicator, which the composer must still clear.
    static func hasSideRail(insets: EdgeInsets, regularWidth: Bool, isPad: Bool = false) -> Bool {
        guard !isPad, insets.bottom < bottomBarMinimumInset else { return false }
        return regularWidth || max(insets.leading, insets.trailing) >= sideRailMinimumInset
    }

    /// True when no bar runs along the top to carry the conversation's name,
    /// so the bar draws no name. Unlike `hasSideRail` this never reads the
    /// bottom inset: the keyboard raises that one, and the name must not
    /// change places each time the composer is focused.
    static func namesItsOwnPage(insets: EdgeInsets, regularWidth: Bool, isPad: Bool = false) -> Bool {
        guard !isPad else { return false }
        return regularWidth || max(insets.leading, insets.trailing) >= sideRailMinimumInset
    }
}

/// Where the system bars sit around a conversation, as its layout reads it.
struct ChatChrome: Equatable {
    /// The bars are on a side rail, so the bottom inset holds nothing.
    var hasSideRail = false
    /// No bar runs along the top, so the transcript runs to the top edge.
    var namesItsOwnPage = false

    static func measured(insets: EdgeInsets, regularWidth: Bool, isPad: Bool = false) -> ChatChrome {
        ChatChrome(
            hasSideRail: ChatLayoutRules.hasSideRail(insets: insets, regularWidth: regularWidth, isPad: isPad),
            namesItsOwnPage: ChatLayoutRules.namesItsOwnPage(insets: insets, regularWidth: regularWidth, isPad: isPad)
        )
    }

    /// What the conversation on screen last measured. The next one to open
    /// starts from it: a conversation that began from nothing would lay its
    /// first frame out for a phone, then move its header, composer and
    /// transcript one frame later when its own measurement arrived.
    @MainActor static var last = ChatChrome()
}

/// The width a conversation is given and where it sits in the window.
struct ChatColumn: Equatable {
    var minX: CGFloat = 0
    var width: CGFloat = 0

    /// What the conversation on screen last measured, for the next one's
    /// first frame (see `ChatChrome.last`): laid out at no width its lines
    /// wrap differently, and the transcript opens short of or past its end.
    @MainActor static var last = ChatColumn()
}

enum ChatComposerRules {
    /// Lines the composer grows to before it scrolls. Fewer at accessibility
    /// text sizes, where six lines would fill the folded display.
    static func lineLimit(_ size: DynamicTypeSize) -> ClosedRange<Int> {
        size.isAccessibilitySize ? 1...4 : 1...6
    }

    static func canSend(
        text: String,
        imageCount: Int,
        isSending: Bool,
        isRecovering: Bool,
        isPreparingImages: Bool
    ) -> Bool {
        !isSending
            && !isRecovering
            && !isPreparingImages
            && (
                !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || imageCount > 0
            )
    }

    /// Submitting never waits for a reply: while one is running the message is queued.
    static func canSubmit(text: String, imageCount: Int, isPreparingImages: Bool) -> Bool {
        !isPreparingImages
            && (
                !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || imageCount > 0
            )
    }

    /// What the composer's round button does.
    enum Action: Equatable {
        case send
        /// A reply is running; the draft waits its turn.
        case queue
        /// A reply is streaming and there is no draft: stop it.
        case stop
    }

    static func action(canSubmit: Bool, isBusy: Bool, canStop: Bool) -> Action {
        if canStop && !canSubmit { return .stop }
        return isBusy ? .queue : .send
    }

    /// Room kept beyond the draft's measured width, for the caret and the
    /// field's own rounding, so the composer changes shape just before the
    /// field would wrap.
    static let wrapSlack: CGFloat = 6

    /// Whether the composer is two rows: the draft across the top, and
    /// Attach, the model and Send beneath it. One row holds only a draft that
    /// fits on one line beside the controls; a longer one, or any draft at an
    /// accessibility text size, gets the whole width to itself.
    /// - Parameters:
    ///   - lineWidth: the draft set on one line.
    ///   - available: the width the field has in the one-row composer.
    static func stacks(text: String, lineWidth: CGFloat, available: CGFloat, accessibilitySize: Bool) -> Bool {
        if accessibilitySize { return true }
        guard !text.isEmpty, available > 0 else { return false }
        return text.contains(where: \.isNewline) || lineWidth + wrapSlack > available
    }

    /// The controls sit this far inside the glass edge.
    static let glassInset: CGFloat = 3
    /// The draft's side inset on a row of its own: 16 pt from the glass edge.
    static let stackedFieldInset: CGFloat = 13
    static let stackedFieldTop: CGFloat = 11
    static let stackedCornerRadius: CGFloat = 25

    /// Width the draft has in the one-row composer: the glass, less Attach,
    /// the model button, Dictate when shown, Send and the field's own padding.
    static func fieldWidth(composer: CGFloat, modelButton: CGFloat, dictation: Bool = false) -> CGFloat {
        composer - 2 * glassInset - (dictation ? 3 : 2) * controlHeight - max(controlHeight, modelButton) - 12
    }

    /// Clear space above and below a single line of the draft.
    static let fieldPadding: CGFloat = 6
    /// The one-line row is drawn at least this tall: with the glass inset, a
    /// 48 pt pill, the height of the Messages and T3 Code composers. Its
    /// controls still answer touches across 44 pt (`ComposerHitTarget`).
    static let rowMinimum: CGFloat = 42
    /// Attach, the model and Send are 44 pt targets.
    static let controlHeight: CGFloat = 44
    /// The round controls' drawn size at the default text size on a row of
    /// their own.
    static let controlDiameter: CGFloat = 36
    /// The smallest a round control is drawn beside a one-line draft.
    static let inlineControlDiameter: CGFloat = 36
    /// The most the controls grow with the text size: half again, a 54 pt
    /// circle. Past that they would crowd the draft out of the composer.
    static let maximumControlScale: CGFloat = 1.5
    /// Clear space around a round control inside its target.
    static let controlMargin: CGFloat = 4

    /// The round controls' drawn size for body text scaled by `textScale`
    /// (1 at the default size). They never shrink below the default. In a
    /// one-line `row` shared with the draft they also stay inside it.
    static func controlDiameter(textScale: CGFloat, row: CGFloat?) -> CGFloat {
        let scaled = (controlDiameter * min(max(textScale, 1), maximumControlScale)).rounded()
        guard let row else { return scaled }
        return max(inlineControlDiameter, min(scaled, row - 2 * controlMargin))
    }

    /// A control's touch target: 44 pt, or more once the control outgrows it.
    static func controlTarget(diameter: CGFloat) -> CGFloat {
        max(controlHeight, diameter + 2 * controlMargin)
    }

    /// Height of the composer's one-line row. The controls take this height
    /// and stay beside the last line as a draft grows, so their centers are
    /// on the first line's center at every text size.
    static func rowHeight(lineHeight: CGFloat) -> CGFloat {
        max(rowMinimum, lineHeight.rounded(.up) + 2 * fieldPadding)
    }

    static func restoring(_ sent: ChatDraft, over current: ChatDraft) -> ChatDraft {
        ChatDraft(
            text: current.text.isEmpty ? sent.text : current.text,
            images: current.images.isEmpty ? sent.images : current.images
        )
    }
}

enum ChatImageProcessingError: LocalizedError, Equatable {
    case sourceTooLarge
    case invalidImage
    case animatedImage
    case decodedImageTooLarge
    case encodingFailed
    case outputTooLarge

    var errorDescription: String? {
        switch self {
        case .sourceTooLarge:
            return "That photo is too large to prepare."
        case .invalidImage:
            return "That photo could not be read."
        case .animatedImage:
            return "Animated images aren’t supported."
        case .decodedImageTooLarge:
            return "That photo has too many pixels to prepare safely."
        case .encodingFailed:
            return "That photo could not be converted to JPEG."
        case .outputTooLarge:
            return "The prepared photo is larger than 8 MB."
        }
    }
}

enum ChatImageNormalizer {
    static let maximumSourceBytes = 50 * 1024 * 1024
    static let maximumDecodedPixels = 25_000_000
    static let maximumLongestEdge = 1_600
    static let maximumOutputBytes = 8 * 1024 * 1024
    static let jpegQuality: CGFloat = 0.85

    static func normalize(_ data: Data, id: UUID = UUID()) throws -> PendingChatImage {
        guard data.count <= maximumSourceBytes else {
            throw ChatImageProcessingError.sourceTooLarge
        }
        guard
            let source = CGImageSourceCreateWithData(data as CFData, nil),
            CGImageSourceGetCount(source) > 0
        else {
            throw ChatImageProcessingError.invalidImage
        }
        guard CGImageSourceGetCount(source) == 1 else {
            throw ChatImageProcessingError.animatedImage
        }

        if
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil)
                as? [CFString: Any],
            let pixelWidth = properties[kCGImagePropertyPixelWidth] as? NSNumber,
            let pixelHeight = properties[kCGImagePropertyPixelHeight] as? NSNumber,
            pixelWidth.intValue * pixelHeight.intValue > maximumDecodedPixels
        {
            throw ChatImageProcessingError.decodedImageTooLarge
        }

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maximumLongestEdge,
        ]
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(
            source,
            0,
            options as CFDictionary
        ) else {
            throw ChatImageProcessingError.invalidImage
        }

        let size = CGSize(width: thumbnail.width, height: thumbnail.height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        let rendered = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIImage(cgImage: thumbnail).draw(in: CGRect(origin: .zero, size: size))
        }
        guard let jpegData = rendered.jpegData(compressionQuality: jpegQuality) else {
            throw ChatImageProcessingError.encodingFailed
        }
        guard jpegData.count <= maximumOutputBytes else {
            throw ChatImageProcessingError.outputTooLarge
        }
        return PendingChatImage(
            id: id,
            jpegData: jpegData,
            width: thumbnail.width,
            height: thumbnail.height
        )
    }
}

final class ChatAttachmentCache: @unchecked Sendable {
    private let cache = NSCache<NSString, NSData>()

    init() {
        cache.countLimit = 24
        cache.totalCostLimit = 32 * 1024 * 1024
    }

    func data(for attachment: ChatAttachment, api: APIClient) async throws -> Data {
        if let cached = cache.object(forKey: attachment.id as NSString) {
            return cached as Data
        }
        let data = try await api.getData(attachment.url)
        cache.setObject(
            data as NSData,
            forKey: attachment.id as NSString,
            cost: data.count
        )
        return data
    }

    func removeAll() {
        cache.removeAllObjects()
    }
}

/// The composer's pieces (Attach, the draft, the model, then Dictate when
/// shown and Send), in that order, as one row or as the draft above a row of
/// controls. One layout for both, so changing shape moves the same views
/// instead of replacing them. Dictate and Send keep to the trailing edge.
struct ChatComposerLayout: Layout {
    var stacked: Bool

    private struct Pieces {
        let attach: CGSize, model: CGSize, trailing: [CGSize], field: CGSize
        var trailingWidth: CGFloat { trailing.reduce(0) { $0 + $1.width } }
        var controls: CGFloat { max(attach.height, model.height, trailing.map(\.height).max() ?? 0) }
    }

    private func measure(_ subviews: Subviews, width: CGFloat) -> Pieces {
        let attach = subviews[0].sizeThatFits(.unspecified)
        let model = subviews[2].sizeThatFits(.unspecified)
        // Index each one: slicing `LayoutSubviews` (`subviews[3...]`) traps at runtime.
        let trailing = (3..<subviews.count).map { subviews[$0].sizeThatFits(.unspecified) }
        let trailingWidth = trailing.reduce(0) { $0 + $1.width }
        let fieldWidth = stacked ? width : max(0, width - attach.width - model.width - trailingWidth)
        let field = subviews[1].sizeThatFits(ProposedViewSize(width: fieldWidth, height: nil))
        return Pieces(attach: attach, model: model, trailing: trailing,
                      field: CGSize(width: fieldWidth, height: field.height))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard subviews.count >= 4 else { return .zero }
        let width = proposal.width ?? 320
        let pieces = measure(subviews, width: width)
        let height = stacked ? pieces.field.height + pieces.controls : max(pieces.field.height, pieces.controls)
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count >= 4 else { return }
        let pieces = measure(subviews, width: bounds.width)
        // The controls keep to the bottom edge: beside the last line of a
        // one-row draft, or on their own row under a stacked one.
        func place(_ index: Int, size: CGSize, x: CGFloat) {
            subviews[index].place(at: CGPoint(x: x, y: bounds.maxY), anchor: .bottomLeading,
                                  proposal: ProposedViewSize(size))
        }
        place(0, size: pieces.attach, x: bounds.minX)
        var x = bounds.maxX - pieces.trailingWidth
        for (offset, size) in pieces.trailing.enumerated() {
            place(3 + offset, size: size, x: x)
            x += size.width
        }
        place(2, size: pieces.model,
              x: stacked ? bounds.minX + pieces.attach.width : bounds.maxX - pieces.trailingWidth - pieces.model.width)
        subviews[1].place(at: CGPoint(x: stacked ? bounds.minX : bounds.minX + pieces.attach.width, y: bounds.minY),
                          anchor: .topLeading, proposal: ProposedViewSize(pieces.field))
    }
}

/// A control's touch area: its frame, grown to a 44 pt target vertically
/// when the slim row draws it shorter. Only vertically, so neighbours never
/// overlap.
struct ComposerHitTarget: Shape {
    var minimum: CGFloat = ChatComposerRules.controlHeight

    func path(in rect: CGRect) -> Path {
        Path(rect.insetBy(dx: 0, dy: min(0, (rect.height - minimum) / 2)))
    }
}

/// The text buttons under a notice: side by side while they fit, wrapping
/// onto further lines when they do not (several actions, large text).
struct ChatNoticeActionsLayout: Layout {
    var spacing: CGFloat = 20
    /// Space between one line of actions and the next.
    var lineSpacing: CGFloat = 0

    /// Which line each item of `widths` goes on, filling each line in order.
    static func lines(widths: [CGFloat], available: CGFloat, spacing: CGFloat) -> [[Int]] {
        var lines: [[Int]] = []
        var used: CGFloat = 0
        for (index, width) in widths.enumerated() {
            if let last = lines.indices.last, used + spacing + width <= available {
                lines[last].append(index)
                used += spacing + width
            } else {
                lines.append([index])
                used = width
            }
        }
        return lines
    }

    private struct Placement {
        var sizes: [CGSize]
        var lines: [[Int]]
        var size: CGSize
    }

    private func placement(_ subviews: Subviews, width: CGFloat?) -> Placement {
        let available = width ?? .infinity
        // A title wider than the notice wraps at its words on a line of its own.
        let sizes = subviews.map { $0.sizeThatFits(ProposedViewSize(width: width, height: nil)) }
        let lines = Self.lines(widths: sizes.map(\.width), available: available, spacing: spacing)
        var total = CGSize.zero
        for line in lines {
            let lineWidth = line.reduce(0) { $0 + sizes[$1].width } + spacing * CGFloat(line.count - 1)
            total.width = max(total.width, lineWidth)
            total.height += line.map { sizes[$0].height }.max() ?? 0
        }
        total.height += lineSpacing * CGFloat(max(0, lines.count - 1))
        return Placement(sizes: sizes, lines: lines, size: total)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        placement(subviews, width: proposal.width).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let placement = placement(subviews, width: bounds.width)
        var y = bounds.minY
        for line in placement.lines {
            let height = line.map { placement.sizes[$0].height }.max() ?? 0
            var x = bounds.minX
            for index in line {
                let size = placement.sizes[index]
                subviews[index].place(at: CGPoint(x: x, y: y + (height - size.height) / 2), anchor: .topLeading,
                                      proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += height + lineSpacing
        }
    }
}
