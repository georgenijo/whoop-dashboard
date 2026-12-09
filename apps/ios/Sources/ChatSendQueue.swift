import Foundation

/// Messages typed while a reply is still running. Held in memory by the chat
/// screen that owns them: leaving the thread discards the queue.
struct ChatSendQueue<Payload> {
    struct Item: Identifiable {
        let id: UUID
        var payload: Payload
    }

    private(set) var items: [Item] = []
    /// Set after a failed or abandoned turn. A halted queue never drains by
    /// itself; the person resumes or clears it.
    private(set) var isHalted = false
    /// Bumped whenever the queue is halted or cleared, so an asynchronous
    /// Resume that started earlier can tell its queue was replaced.
    private(set) var epoch = 0
    /// The epoch the last Resume released. Equal to `epoch` when nothing has
    /// halted, paused or cleared the queue since that Resume.
    private(set) var resumedEpoch = 0

    var isEmpty: Bool { items.isEmpty }
    var count: Int { items.count }

    @discardableResult
    mutating func enqueue(_ payload: Payload, id: UUID = UUID()) -> UUID {
        items.append(Item(id: id, payload: payload))
        return id
    }

    mutating func remove(_ id: UUID) {
        items.removeAll { $0.id == id }
        if items.isEmpty { isHalted = false }
    }

    mutating func popNext() -> Item? {
        guard !items.isEmpty else { return nil }
        let next = items.removeFirst()
        if items.isEmpty { isHalted = false }
        return next
    }

    /// Returns a message whose send failed to the front so order is kept.
    mutating func requeueFront(_ item: Item) {
        items.insert(item, at: 0)
    }

    mutating func halt() {
        epoch &+= 1
        if !items.isEmpty { isHalted = true }
    }

    /// Pauses even when empty: messages added later wait for Resume too.
    /// Stop uses it, so a follow-up queued while the stopped reply unwinds
    /// does not send by itself.
    mutating func pause() {
        epoch &+= 1
        isHalted = true
    }

    mutating func resume() {
        isHalted = false
        resumedEpoch = epoch
    }

    /// True when the queue was halted, paused or cleared after `start` and no
    /// Resume has released it since. Lets a slow asynchronous action that
    /// began at `start` tell a Stop or failure that still stands from one the
    /// person already resumed past.
    func wasInterrupted(since start: Int) -> Bool {
        epoch != start && resumedEpoch != epoch
    }

    mutating func clear() {
        epoch &+= 1
        items.removeAll()
        isHalted = false
    }

    /// True when the next queued message should be sent now.
    func shouldDrain(isSending: Bool, isRecovering: Bool, isPreparingImages: Bool) -> Bool {
        !items.isEmpty && !isHalted && !isSending && !isRecovering && !isPreparingImages
    }

    /// A new message joins the queue instead of sending when a reply is in
    /// flight, or when earlier messages are still waiting (including a halted
    /// queue), so order is never inverted.
    func shouldQueueNewMessage(isSending: Bool, isRecovering: Bool) -> Bool {
        isSending || isRecovering || !items.isEmpty
    }

    enum FailurePlacement: Equatable {
        case composer
        case queueFront
    }

    /// Where a message whose send failed goes back to. The composer keeps its
    /// historical role only when nothing else would be displaced or reordered.
    func failurePlacement(fromQueue: Bool, composerIsEmpty: Bool) -> FailurePlacement {
        if fromQueue || !items.isEmpty || !composerIsEmpty { return .queueFront }
        return .composer
    }
}

extension ChatSendQueue where Payload == ChatSubmission {
    func firstNeedsModelConfirmation(currentModelPref: String) -> Bool {
        guard let first = items.first else { return false }
        return first.payload.modelPref != currentModelPref
    }

    mutating func confirmModel(_ modelPref: String, forFirst id: UUID) -> Bool {
        guard let first = items.first, first.id == id else { return false }
        items[0].payload = ChatSubmission(draft: first.payload.draft, modelPref: modelPref)
        return true
    }

    /// Return the draft for the composer or keep its original model in the paused queue.
    mutating func restoreFailed(_ submission: ChatSubmission, fromQueue: Bool, composerIsEmpty: Bool) -> ChatDraft? {
        let placement = failurePlacement(fromQueue: fromQueue, composerIsEmpty: composerIsEmpty)
        if placement == .queueFront {
            requeueFront(.init(id: UUID(), payload: submission))
        }
        halt()
        return placement == .composer ? submission.draft : nil
    }
}
