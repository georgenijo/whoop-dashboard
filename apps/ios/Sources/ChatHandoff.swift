import SwiftUI

/// The transcript last on screen, kept for the moment the next conversation
/// takes to load. A conversation opened for the first time has nothing to
/// draw until its history arrives, and for those frames the page was a blank
/// canvas between two transcripts. The one being left stays up instead, until
/// the new one has loaded and come to rest at its end. A load slow enough to
/// show "Loading conversation" clears the page first.
///
/// Each conversation is its own `ChatView`, so the one arriving cannot ask
/// the one leaving; both meet here.
@MainActor
final class ChatHandoff {
    static let shared = ChatHandoff()

    struct Held {
        let rows: [ChatView.ChatRow]
        /// The name the transcript was shown under. It stays with the
        /// transcript, so the page never names one conversation over
        /// another's words.
        let title: String?
        /// The signed-in client the transcript belongs to, so one account's
        /// conversation is never drawn for another. Weak, and compared by
        /// identity: a released client's address can be given to a new one.
        private(set) weak var owner: AnyObject?

        init(rows: [ChatView.ChatRow], title: String?, owner: AnyObject) {
            self.rows = rows
            self.title = title
            self.owner = owner
        }

        func belongs(to client: AnyObject) -> Bool { owner === client }
    }

    private var onScreen: Held?
    private weak var scroll: ChatScrollState?

    nonisolated init() {}

    /// Called by the conversation on screen whenever its transcript changes.
    func show(_ rows: [ChatView.ChatRow], title: String?, owner: AnyObject, scroll: ChatScrollState) {
        onScreen = Held(rows: rows, title: title, owner: owner)
        self.scroll = scroll
    }

    /// Signing out forgets the transcript: nothing of one session is kept
    /// for the next.
    func clear() {
        onScreen = nil
        scroll = nil
    }

    /// What a conversation that has to load may draw until it has: the
    /// transcript on screen now, or nil when there is nothing fit to hold.
    func held() -> Held? {
        guard let onScreen else { return nil }
        guard onScreen.owner != nil else {
            clear()
            return nil
        }
        return Self.holds(onScreen.rows, atEnd: scroll?.isAtBottom ?? false) ? onScreen : nil
    }

    /// Only a settled transcript read at its end is held. The held copy is
    /// drawn from its end, so one read further up would jump; and a reply
    /// still arriving belongs to a conversation that is no longer in front.
    nonisolated static func holds(_ rows: [ChatView.ChatRow], atEnd: Bool) -> Bool {
        guard atEnd, !rows.isEmpty else { return false }
        return !rows.contains { row in
            switch row {
            case .typing, .streaming, .optimistic: return true
            case .persisted, .completed, .sent: return false
            }
        }
    }

    /// One display frame, near enough.
    nonisolated static let frameMilliseconds = 16
    /// How many frames the new transcript gets to come to rest at its end
    /// before the held one is taken away regardless (about 0.3 s).
    nonisolated static let settleChecks = 18
}
