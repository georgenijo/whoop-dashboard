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
    /// The "<provider>:<model>" that wrote a reply. Nil on questions, and on
    /// replies from before the server recorded it.
    var model: String? = nil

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
        case id, role, content, attachments, status, model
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
        status: Status = .complete,
        model: String? = nil
    ) {
        self.status = status
        self.model = model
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
        model = (try? container.decodeIfPresent(String.self, forKey: .model)) ?? nil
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
    /// What the call looked at and found. Optional and lossy: a log from
    /// before digests, or a digest of a shape this build doesn't know, reads
    /// as a call with no digest instead of failing the message.
    let digest: CoachDigest?
    /// How many of the log's `notes` Coach had said when this call started,
    /// which puts the notes and the calls back in the order they happened.
    /// Nil on a log from before it.
    let notesBefore: Int?

    enum State: String, Decodable, Hashable {
        case running
        case complete
    }

    enum CodingKeys: String, CodingKey {
        case id, name, state, status, rows, stage, error, digest
        case notesBefore = "notes_before"
        case durationMs = "duration_ms"
        case stageMessage = "stage_message"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        state = try container.decode(State.self, forKey: .state)
        status = try container.decodeIfPresent(String.self, forKey: .status)
        durationMs = try container.decodeIfPresent(Int.self, forKey: .durationMs)
        rows = try container.decodeIfPresent(Int.self, forKey: .rows)
        stage = try container.decodeIfPresent(String.self, forKey: .stage)
        stageMessage = try container.decodeIfPresent(String.self, forKey: .stageMessage)
        error = try container.decodeIfPresent(String.self, forKey: .error)
        digest = (try? container.decodeIfPresent(CoachDigest.self, forKey: .digest)) ?? nil
        notesBefore = (try? container.decodeIfPresent(Int.self, forKey: .notesBefore)) ?? nil
    }
}

/// The days a lookup covered, as the server sends them ("2026-11-26").
struct CoachDigestRange: Decodable, Hashable {
    let start: String?
    let end: String?

    init(start: String?, end: String?) {
        self.start = start
        self.end = end
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        start = (try? container.decodeIfPresent(String.self, forKey: .start)) ?? nil
        end = (try? container.decodeIfPresent(String.self, forKey: .end)) ?? nil
    }

    enum CodingKeys: String, CodingKey { case start, end }
}

/// What one tool call looked at and found, computed by the server from the
/// full data: the days it covered, one sentence about them, and the series
/// itself. Every part is optional and none of it may break a message.
struct CoachDigest: Decodable, Hashable {
    let range: CoachDigestRange?
    let summary: String?
    let series: Series?

    struct Series: Decodable, Hashable {
        let label: String?
        let unit: String?
        let points: [Point]

        init(label: String?, unit: String?, points: [Point]) {
            self.label = label
            self.unit = unit
            self.points = points
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            label = (try? container.decodeIfPresent(String.self, forKey: .label)) ?? nil
            unit = (try? container.decodeIfPresent(String.self, forKey: .unit)) ?? nil
            // A point that doesn't read is left out; the rest still draw.
            let lossy = (try? container.decodeIfPresent([Lossy<Point>].self, forKey: .points)) ?? nil
            points = (lossy ?? []).compactMap(\.value)
        }

        enum CodingKeys: String, CodingKey { case label, unit, points }
    }

    struct Point: Decodable, Hashable, Identifiable {
        /// "2026-12-06".
        let date: String
        let value: Double
        /// What the day is set against ("of 2,150").
        let note: String?

        var id: String { date }

        init(date: String, value: Double, note: String? = nil) {
            self.date = date
            self.value = value
            self.note = note
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            date = try container.decode(String.self, forKey: .date)
            value = try container.decode(Double.self, forKey: .value)
            note = (try? container.decodeIfPresent(String.self, forKey: .note)) ?? nil
        }

        enum CodingKeys: String, CodingKey { case date, value, note }
    }

    init(range: CoachDigestRange? = nil, summary: String? = nil, series: Series? = nil) {
        self.range = range
        self.summary = summary
        self.series = series
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        range = (try? container.decodeIfPresent(CoachDigestRange.self, forKey: .range)) ?? nil
        summary = (try? container.decodeIfPresent(String.self, forKey: .summary)) ?? nil
        series = (try? container.decodeIfPresent(Series.self, forKey: .series)) ?? nil
    }

    enum CodingKeys: String, CodingKey { case range, summary, series }

    /// The series, when it has enough points to draw and list.
    var chartSeries: Series? {
        guard let series, series.points.count >= 2 else { return nil }
        return series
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
    /// The days the call is reading, from `tool_use_start`.
    var range: CoachDigestRange? = nil
    /// What it found, from `tool_use_end`.
    var digest: CoachDigest? = nil
    /// How many notes Coach had said when the call started, so the live steps
    /// read in the order they happened.
    var notesBefore: Int? = nil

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

    struct ThreadInfo: Decodable {
        let id: Int
        let title: String?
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
    case toolUseStart(id: String?, name: String, range: CoachDigestRange?)
    case toolUseEnd(id: String?, name: String, status: String, rows: Int?, durationMs: Int, error: String?,
                    digest: CoachDigest?)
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
    let range: CoachDigestRange?

    enum CodingKeys: String, CodingKey { case id, name, range }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        range = (try? container.decodeIfPresent(CoachDigestRange.self, forKey: .range)) ?? nil
    }
}

struct SSEToolUseEnd: Decodable {
    let id: String?
    let name: String
    let durationMs: Int
    let rows: Int?
    let status: String
    let error: String?
    let digest: CoachDigest?

    enum CodingKeys: String, CodingKey {
        case id, name, rows, status, error, digest
        case durationMs = "duration_ms"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        durationMs = try container.decode(Int.self, forKey: .durationMs)
        rows = try container.decodeIfPresent(Int.self, forKey: .rows)
        status = try container.decode(String.self, forKey: .status)
        error = try container.decodeIfPresent(String.self, forKey: .error)
        digest = (try? container.decodeIfPresent(CoachDigest.self, forKey: .digest)) ?? nil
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
