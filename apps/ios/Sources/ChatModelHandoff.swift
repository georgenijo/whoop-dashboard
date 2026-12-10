import SwiftUI

/// Where a conversation moved to another model. The server stamps each reply
/// with the "<provider>:<model>" that wrote it; a turn answered by a
/// different model than the reply before it opens with a divider naming
/// both, so the reader sees the conversation was handed over. Pure, so
/// which turns get one is testable without a view.
enum ChatModelHandoff {
    struct Change: Equatable {
        let from: String
        let to: String
    }

    /// The model that answered a turn: its stored reply's, or, for the turn
    /// still being sent and answered here, the model it was sent with.
    /// Nil when unknown (replies from before the server recorded it).
    static func model(of turn: [ChatView.ChatRow], live: String?) -> String? {
        var isLive = false
        for row in turn.reversed() {
            switch row {
            case .persisted(let message), .completed(_, let message):
                if message.role == .assistant, let model = message.model { return model }
                if case .completed = row { isLive = true }
            case .optimistic, .sent, .streaming, .typing:
                isLive = true
            }
        }
        return isLive ? live : nil
    }

    /// The turns that open on another model than the last known one, by
    /// index into `turns`. A turn with no known model neither starts nor
    /// breaks a run.
    static func changes(_ turns: [[ChatView.ChatRow]], live: String?) -> [Int: Change] {
        var result: [Int: Change] = [:]
        var last: String?
        for (index, turn) in turns.enumerated() {
            guard let model = model(of: turn, live: live) else { continue }
            if let last, last != model { result[index] = Change(from: last, to: model) }
            last = model
        }
        return result
    }

    /// The catalog's entry for a stored model, or one made from its id when
    /// the catalog no longer lists it.
    static func option(_ pref: String, in options: [CoachModelOption]) -> CoachModelOption {
        if let listed = options.first(where: { $0.id == pref }) { return listed }
        let provider = CoachModelProvider.allCases.first { pref.hasPrefix($0.preferencePrefix) } ?? .anthropic
        let rawID = pref.hasPrefix(provider.preferencePrefix) ? String(pref.dropFirst(provider.preferencePrefix.count)) : pref
        let label = provider == .anthropic ? CoachModelSelection.friendlyName(rawID) : readable(rawID)
        return CoachModelOption(id: pref, label: label, detail: nil, provider: provider)
    }

    /// "gpt-6.2-sol" as "GPT-6.2 Sol"; other ids as they are.
    static func readable(_ rawID: String) -> String {
        let parts = rawID.split(separator: "-").map(String.init)
        guard parts.count >= 2, parts[0].lowercased() == "gpt" else { return rawID }
        return (["GPT-" + parts[1]] + parts.dropFirst(2).map(\.capitalized)).joined(separator: " ")
    }

    /// The short name the divider shows: "Sonnet 5.5", not "Claude Sonnet 5.5",
    /// the same as the composer's picker.
    static func shortName(_ option: CoachModelOption) -> String {
        option.provider == .chatGPT ? option.label : option.label.replacingOccurrences(of: "Claude ", with: "")
    }
}

/// "⇆ [mark] Sonnet 5.5 → [mark] GPT-6.2 Sol" between two turns, centered on
/// a hairline. Quiet, like a timestamp: it marks the page, it is not a reply.
struct ModelHandoffDivider: View {
    let from: CoachModelOption
    let to: CoachModelOption

    private static let logoSize: CGFloat = 14

    var body: some View {
        HStack(spacing: 10) {
            rule
            HStack(spacing: 6) {
                Image(systemName: "arrow.left.arrow.right")
                    .font(.caption)
                    .accessibilityHidden(true)
                model(from)
                Image(systemName: "arrow.right")
                    .font(.caption2)
                    .accessibilityHidden(true)
                model(to)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .layoutPriority(1)
            rule
        }
        .typeRole(.rowNote)
        .foregroundStyle(Theme.Palette.ink2)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Switched from \(from.label) to \(to.label)")
        .accessibilityIdentifier("coach-model-handoff")
    }

    private var rule: some View {
        Rectangle()
            .fill(Theme.Palette.separator)
            .frame(height: 1)
            .frame(minWidth: 12)
    }

    private func model(_ option: CoachModelOption) -> some View {
        HStack(spacing: 4) {
            if let logo = ModelLogo(option) { logo.image(size: Self.logoSize) }
            Text(ChatModelHandoff.shortName(option))
        }
    }
}
