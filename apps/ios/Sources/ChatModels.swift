import Foundation
import SwiftUI

struct ChatThread: Decodable, Identifiable, Hashable {
    let id: Int
    let title: String?
    let updatedAt: Date
    let messageCount: Int
    let lastPreview: String?

    enum CodingKeys: String, CodingKey {
        case id, title
        case updatedAt = "updated_at"
        case messageCount = "message_count"
        case lastPreview = "last_preview"
    }

    var displayTitle: String {
        if let trimmed = title?.trimmingCharacters(in: .whitespaces), !trimmed.isEmpty {
            return trimmed
        }
        return "Untitled thread"
    }

    /// The same thread under a new title.
    func retitled(_ title: String) -> ChatThread {
        ChatThread(id: id, title: title, updatedAt: updatedAt, messageCount: messageCount, lastPreview: lastPreview)
    }
}

struct ChatMessage: Decodable, Identifiable, Hashable {
    let id: Int
    let role: Role
    let content: String
    let createdAt: Date
    let attachments: [ChatAttachment]
    let workLog: CoachWorkLog?
    let presentationBlocks: [CoachPresentationBlock]
    let status: Status

    enum Role: String, Decodable, Hashable {
        case user
        case assistant
    }

    /// Server-side outcome of the row. `error` is a stored failed-turn notice
    /// (terminal: the turn ended without an answer). Missing or unknown values
    /// decode as `complete` so a newer server never breaks history.
    enum Status: Hashable {
        case complete
        case aborted
        case error

        init(raw: String?) {
            switch raw {
            case "aborted": self = .aborted
            case "error": self = .error
            default: self = .complete
            }
        }
    }

    enum CodingKeys: String, CodingKey {
        case id, role, content, attachments, status
        case createdAt = "created_at"
        case workLog = "work_log"
        case presentationBlocks = "presentation_blocks"
    }

    init(
        id: Int,
        role: Role,
        content: String,
        createdAt: Date,
        attachments: [ChatAttachment] = [],
        workLog: CoachWorkLog? = nil,
        presentationBlocks: [CoachPresentationBlock] = [],
        status: Status = .complete
    ) {
        self.status = status
        self.id = id
        self.role = role
        self.content = content
        self.createdAt = createdAt
        self.attachments = attachments
        self.workLog = workLog
        self.presentationBlocks = presentationBlocks
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(Int.self, forKey: .id)
        role = try container.decode(Role.self, forKey: .role)
        content = try container.decode(String.self, forKey: .content)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        status = Status(raw: try? container.decodeIfPresent(String.self, forKey: .status))
        attachments = try container.decodeIfPresent(
            [ChatAttachment].self,
            forKey: .attachments
        ) ?? []
        // Historical or future work-log versions must not make the entire
        // conversation fail to load. The web client follows the same
        // fail-closed behavior for malformed activity metadata.
        do {
            workLog = try container.decodeIfPresent(CoachWorkLog.self, forKey: .workLog)
        } catch {
            workLog = nil
        }
        do {
            presentationBlocks = try container.decodeIfPresent(CoachPresentationBlockList.self, forKey: .presentationBlocks)?.blocks ?? []
        } catch {
            presentationBlocks = []
        }
    }
}

struct CoachWorkLog: Decodable, Hashable {
    let version: Int
    let status: Status
    let durationMs: Int?
    let notes: [String]
    let tools: [CoachToolActivity]

    enum Status: String, Decodable, Hashable {
        case running
        case complete
        case error
        case aborted
    }

    enum CodingKeys: String, CodingKey {
        case version, status, notes, tools
        case durationMs = "duration_ms"
    }
}

struct CoachToolActivity: Decodable, Identifiable, Hashable {
    let id: String
    let name: String
    let state: State
    let status: String?
    let durationMs: Int?
    let rows: Int?
    let stage: String?
    let stageMessage: String?
    let error: String?

    enum State: String, Decodable, Hashable {
        case running
        case complete
    }

    enum CodingKeys: String, CodingKey {
        case id, name, state, status, rows, stage, error
        case durationMs = "duration_ms"
        case stageMessage = "stage_message"
    }
}

struct LiveToolActivity: Identifiable, Hashable {
    let id: String
    let name: String
    var stage: String?
    var message: String? = nil
    var isComplete = false
    var error: String? = nil
    /// Rows the finished call returned, when the server said.
    var rows: Int? = nil

    /// A terminal failure may have no error text in the SSE payload.
    var hasFailed: Bool { error != nil || (isComplete && stage == "Failed") }

    init(id: String = UUID().uuidString, name: String, stage: String?) {
        self.id = id
        self.name = name
        self.stage = stage
    }
}

struct ChatAttachment: Decodable, Identifiable, Hashable {
    let id: String
    let url: String
    let mimeType: String
    let width: Int
    let height: Int
    let sizeBytes: Int

    enum CodingKeys: String, CodingKey {
        case id, url, width, height
        case mimeType = "mime_type"
        case sizeBytes = "size_bytes"
    }
}

struct ChatThreadDetail: Decodable {
    let thread: ThreadInfo
    let messages: [ChatMessage]
    /// How much of the model's context the latest turn used; nil until one reports it.
    let context: ChatThreadContext?

    struct ThreadInfo: Decodable {
        let id: Int
        let title: String?
    }

    init(thread: ThreadInfo, messages: [ChatMessage], context: ChatThreadContext? = nil) {
        self.thread = thread
        self.messages = messages
        self.context = context
    }

    enum CodingKeys: String, CodingKey { case thread, messages, context }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        thread = try c.decode(ThreadInfo.self, forKey: .thread)
        messages = try c.decode([ChatMessage].self, forKey: .messages)
        // A figure that doesn't read only leaves the meter out; the transcript still loads.
        context = (try? c.decodeIfPresent(ChatThreadContext.self, forKey: .context)) ?? nil
    }
}

struct ChatSendResponse: Decodable {
    let threadId: Int
    let reply: String

    enum CodingKeys: String, CodingKey {
        case threadId = "thread_id"
        case reply
    }
}

enum ChatStreamEvent {
    case threadId(Int)
    case textDelta(String)
    /// What Coach says it is doing, held back from the answer by the server:
    /// the whole status line so far, replacing the last one.
    case status(String)
    case toolUseStart(id: String?, name: String)
    case toolUseEnd(id: String?, name: String, status: String, rows: Int?, durationMs: Int, error: String?)
    case toolProgress(id: String?, tool: String, stage: String, message: String?)
    case done(reply: String, workLog: CoachWorkLog?, presentationBlocks: [CoachPresentationBlock])
    case error(kind: String, message: String, origin: String?, reason: String? = nil, provider: String? = nil,
               status: Int? = nil)
}

struct SSETextDelta: Decodable {
    let text: String
}

struct SSEToolUseStart: Decodable {
    let id: String?
    let name: String
}

struct SSEToolUseEnd: Decodable {
    let id: String?
    let name: String
    let durationMs: Int
    let rows: Int?
    let status: String
    let error: String?

    enum CodingKeys: String, CodingKey {
        case id, name, rows, status, error
        case durationMs = "duration_ms"
    }
}

struct SSEToolProgress: Decodable {
    let id: String?
    let tool: String
    let stage: String
    let message: String?
}

struct SSEDone: Decodable {
    let reply: String
    let workLog: CoachWorkLog?
    let presentationBlocks: [CoachPresentationBlock]

    enum CodingKeys: String, CodingKey {
        case reply
        case workLog = "work_log"
        case presentationBlocks = "presentation_blocks"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        reply = try container.decode(String.self, forKey: .reply)
        workLog = try? container.decodeIfPresent(CoachWorkLog.self, forKey: .workLog)
        do {
            presentationBlocks = try container.decodeIfPresent(
                CoachPresentationBlockList.self,
                forKey: .presentationBlocks
            )?.blocks ?? []
        } catch {
            presentationBlocks = []
        }
    }
}

struct SSEError: Decodable {
    let kind: String
    let message: String
    let origin: String?
    /// Finer failure class (`missing_key`, `quota`, `timeout`, …); absent on older servers.
    var reason: String?
    /// Which provider ran the turn (`cursor`, `anthropic`); absent on older servers.
    var provider: String?
    /// The HTTP status the same failure gets outside a stream; absent on older servers.
    var status: Int?
}

enum ChatRecovery {
    static func hasNewAssistantReply(
        _ messages: [ChatMessage],
        afterMessageId baselineMessageId: Int?
    ) -> Bool {
        guard let last = messages.last, last.role == .assistant else { return false }
        let messagesAfterBaseline = messages.filter { message in
            guard let baselineMessageId else { return true }
            return message.id > baselineMessageId
        }
        // Requiring a user message after the local baseline prevents an older
        // assistant reply from looking terminal when the local transcript is
        // stale because a prior post-done history reload failed.
        guard
            let currentUser = messagesAfterBaseline.last(where: { $0.role == .user })
        else { return false }
        return last.id > currentUser.id
    }

    /// History holds a question newer than `baselineMessageId`: the server
    /// stored the turn (a stopped turn is stored as `aborted`).
    static func hasUserMessage(_ messages: [ChatMessage], afterMessageId baselineMessageId: Int?) -> Bool {
        messages.contains { message in
            message.role == .user && baselineMessageId.map { message.id > $0 } ?? true
        }
    }

    /// The question of a turn still running server-side that `history` does not
    /// contain yet. The server persists a turn's messages when it finishes, so
    /// a view rebuilt mid-turn would otherwise show no sign of the user's own
    /// message. Nil once history has a user message past the turn's baseline.
    static func pendingUserText(
        history: [ChatMessage],
        turn: ChatInFlightTurn?
    ) -> String? {
        guard
            let turn,
            let text = turn.pendingText?.trimmingCharacters(in: .whitespacesAndNewlines),
            !text.isEmpty
        else { return nil }
        let hasCurrentUser = history.contains { message in
            guard message.role == .user else { return false }
            guard let baseline = turn.baselineMessageId else { return true }
            return message.id > baseline
        }
        return hasCurrentUser ? nil : text
    }
}

/// How CoachView's selection and blank-chat identity change around a new
/// chat. The blank chat's view must keep one identity from its first send to
/// the end of the turn, so its selection is left alone when the server assigns
/// it a thread: the list highlight and the collapsed layout follow `createdThreads`
/// and the compact column instead.
enum CoachIdentity {
    /// Whether the blank chat must become a fresh conversation. True once it
    /// has been used (it has a thread) and the person moves to anything else,
    /// or when a selection that was the blank chat is left.
    static func shouldResetBlankChat(
        old: CoachSelection?,
        new: CoachSelection?,
        blankChat: UUID,
        blankChatHasThread: Bool
    ) -> Bool {
        guard old != new else { return false }
        if case .new(let id, _) = old, id == blankChat { return true }
        return old == nil && new != nil && blankChatHasThread
    }
}

struct ChatInFlightTurn {
    /// Identifies this marker. A reconciler that started on an earlier turn
    /// must not clear the marker of a turn that replaced it.
    let id = UUID()
    let baselineMessageId: Int?
    /// The question awaiting its reply, shown as the preview of the thread's
    /// row in the conversation list while the reply is in flight.
    var pendingText: String? = nil
}

@MainActor
@Observable
final class ChatInFlightStore {
    /// Coach turns in progress, keyed by thread id. The local transcript
    /// baseline lets foreground reconciliation distinguish the new reply from
    /// an older assistant message when a POST drops before response headers.
    var inFlight: [Int: ChatInFlightTurn] = [:]

    nonisolated init() {}
}

extension Notification.Name {
    static let chatThreadNeedsRefresh = Notification.Name("com.georgenijo.coach.chatThreadNeedsRefresh")
    /// A new conversation was saved as a thread; object is `ChatThreadCreated`.
    static let chatThreadCreated = Notification.Name("com.georgenijo.coach.chatThreadCreated")
    /// A turn finished, so thread titles, previews, and order may have changed.
    static let chatThreadListChanged = Notification.Name("com.georgenijo.coach.chatThreadListChanged")
}

private struct ChatInFlightKey: EnvironmentKey {
    static let defaultValue = ChatInFlightStore()
}

extension EnvironmentValues {
    var chatInFlight: ChatInFlightStore {
        get { self[ChatInFlightKey.self] }
        set { self[ChatInFlightKey.self] = newValue }
    }
}
