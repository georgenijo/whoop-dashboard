import Foundation

/// Stop, for one chat screen: the decision for the reply in flight, and the
/// turns stopped here whose questions get a "Stopped early." placeholder.
///
/// Pure, so the order of a Stop and the stream's events is testable.
struct ChatStopState {
    /// What a Stop does with its turn. Decided when Stop is pressed, from
    /// what is known then, and never changed by events that arrive after.
    enum Plan: Equatable {
        /// No thread id had arrived. The message goes back to the composer;
        /// no thread is looked for (matching one by its text could adopt an
        /// unrelated thread).
        case restoreDraft
        /// Re-read this thread so the transcript matches what the server kept.
        case reread(threadId: Int)
    }

    /// A turn stopped here, in a known thread. Its question gets a
    /// placeholder only once a re-read has found it (`questionId`): an
    /// unanswered question alone never proves a stop.
    struct Marker: Equatable {
        let turn: UUID
        let threadId: Int
        let baselineMessageId: Int?
        var questionId: Int?
    }

    /// Markers kept at most; the oldest go first.
    static let markerLimit = 8

    private(set) var turn: UUID?
    private var threadId: Int?
    private var baselineMessageId: Int?
    private(set) var plan: Plan?
    private(set) var markers: [Marker] = []

    /// A reply starts. A marker in this thread that never found its question
    /// is retired, so it cannot label this turn's question instead.
    mutating func turnStarted(_ turn: UUID, threadId: Int?, baselineMessageId: Int?) {
        self.turn = turn
        self.threadId = threadId
        self.baselineMessageId = baselineMessageId
        plan = nil
        markers.removeAll { $0.questionId == nil && $0.threadId == threadId }
    }

    mutating func turnEnded(_ turn: UUID) {
        guard self.turn == turn else { return }
        self.turn = nil
        plan = nil
    }

    /// Stop pressed. The plan is fixed now, from the thread id known now, and
    /// the queue pauses, even if empty, so a follow-up queued while the
    /// stopped reply unwinds waits for Resume. Pressing again returns the
    /// same plan.
    @discardableResult
    mutating func stop<Payload>(queue: inout ChatSendQueue<Payload>) -> Plan? {
        guard let turn else { return nil }
        if let plan { return plan }
        let plan: Plan = threadId.map { .reread(threadId: $0) } ?? .restoreDraft
        self.plan = plan
        queue.pause()
        if case .reread(let id) = plan {
            markers.append(Marker(turn: turn, threadId: id, baselineMessageId: baselineMessageId))
            if markers.count > Self.markerLimit { markers.removeFirst(markers.count - Self.markerLimit) }
        }
        return plan
    }

    /// The plan if `turn` was stopped.
    func plan(for turn: UUID) -> Plan? {
        self.turn == turn ? plan : nil
    }

    /// A stream event to apply, or nil once Stop is pressed: an event the
    /// stream had already delivered (a thread id, `done`, text) must not undo
    /// the decision or let the queue send. A thread id is recorded here.
    mutating func admit(_ event: ChatStreamEvent) -> ChatStreamEvent? {
        guard plan == nil else { return nil }
        if case .threadId(let id) = event { threadId = id }
        return event
    }

    /// A re-read after the stop of `turn`. True when history has its question,
    /// which the marker now names; false while the server has not stored it.
    mutating func resolve(turn: UUID, history: [ChatMessage]) -> Bool {
        guard let index = markers.firstIndex(where: { $0.turn == turn }) else { return false }
        let baseline = markers[index].baselineMessageId
        guard let question = history.first(where: { message in
            message.role == .user && (baseline.map { message.id > $0 } ?? true)
        }) else { return false }
        markers[index].questionId = question.id
        // One record per question.
        markers.removeAll { $0.turn != turn && $0.questionId == question.id }
        return true
    }

    /// The re-reads for `turn` ended. A marker that never found its question
    /// is retired.
    mutating func rereadsFinished(turn: UUID) {
        markers.removeAll { $0.turn == turn && $0.questionId == nil }
    }

    /// Questions in `history` that get a stopped placeholder. A marker whose
    /// question now has a visible answer (the server's aborted row) is done.
    mutating func placeholders(in history: [ChatMessage]) -> Set<Int> {
        let answered: Set<Int> = Set(history.indices.compactMap { index in
            guard history[index].role == .user, index + 1 < history.count,
                  history[index + 1].role == .assistant else { return nil }
            return history[index].id
        })
        markers.removeAll { marker in marker.questionId.map(answered.contains) ?? false }
        let ids = Set(history.map(\.id))
        return Set(markers.compactMap(\.questionId).filter(ids.contains))
    }
}

/// How a send ended, from what its stream delivered and what it threw. One
/// ordered decision, so a Stop always wins over the error its cancelled
/// request throws.
enum ChatTurnOutcome: Equatable {
    /// Stopped by the person, with the plan fixed when Stop was pressed.
    case stopped(ChatStopState.Plan)
    /// `done` arrived.
    case done
    /// An SSE `error` arrived and was already shown.
    case reportedError
    case unauthorized
    case serverError(Int)
    /// The server ran nothing: its saved model wasn't the one sent with the
    /// message (409 `model_changed`).
    case modelChanged
    /// The server refused the turn (409 `model_changed`) and Stop was pressed
    /// too. Nothing ran or was saved, so this is not a stopped turn: there is
    /// nothing to re-read, and the message goes back quietly, unsent.
    case refusedAfterStop
    /// The server refused the request before streaming; nothing was stored.
    case rejected(ChatRequestRejected)
    /// The task was cancelled (the view went away); the turn stays in flight.
    case cancelled
    /// The stream ended or broke without a terminal event: recover the reply.
    case dropped
    /// Anything else before a terminal event: a generic banner.
    case failed
    /// An error after a terminal event: nothing more to do.
    case settled

    static func classify(stopped: ChatStopState.Plan?, thrown: Error?, sawDone: Bool, sawError: Bool) -> ChatTurnOutcome {
        // A refusal is the server's word that nothing ran, whatever Stop did;
        // a stopped turn that the server accepted is still re-read (#737).
        if case APIError.conflict(let code)? = thrown, code == "model_changed" {
            return stopped == nil ? .modelChanged : .refusedAfterStop
        }
        if let stopped { return .stopped(stopped) }
        guard let thrown else {
            if sawDone { return .done }
            return sawError ? .reportedError : .dropped
        }
        switch thrown {
        case APIError.unauthorized: return .unauthorized
        case APIError.serverError(let code): return .serverError(code)
        case APIError.conflict(let code): return code == "model_changed" ? .modelChanged : .serverError(409)
        case let rejection as ChatRequestRejected: return .rejected(rejection)
        case is CancellationError: return .cancelled
        default:
            if ChatView.isTransportDrop(thrown) { return .dropped }
            return sawDone || sawError ? .settled : .failed
        }
    }
}
