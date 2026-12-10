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

    /// Where the conversation's column starts inside the `width` it was given.
    ///
    /// Beside the list the column already starts after the fold. With the
    /// list hidden it is given the whole pane and would run across a real
    /// hinge, so it starts where the hinge ends: the same place it has beside
    /// the list, with the same text edges, and nothing on the crease. A
    /// display with no hinge (iPad) has nothing to avoid.
    static func columnStart(hinge: ClosedRange<CGFloat>?, width: CGFloat) -> CGFloat {
        guard let hinge, width > hinge.upperBound else { return 0 }
        return hinge.upperBound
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

    /// Clear space above and below a single line of the draft.
    static let fieldPadding: CGFloat = 8
    /// Attach, the model and Send are 44 pt targets.
    static let controlHeight: CGFloat = 44

    /// Height of the composer's one-line row. The controls take this height
    /// and stay beside the last line as a draft grows, so their centers are
    /// on the first line's center at every text size.
    static func rowHeight(lineHeight: CGFloat) -> CGFloat {
        max(controlHeight, lineHeight.rounded(.up) + 2 * fieldPadding)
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
