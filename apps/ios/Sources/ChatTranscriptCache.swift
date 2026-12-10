import SwiftUI

/// A small most-recently-used store: reading or writing a key makes it the
/// newest, and the oldest is dropped once there are more than `capacity`.
struct RecentCache<Key: Hashable, Value> {
    let capacity: Int
    /// Keys from the least to the most recently used.
    private(set) var order: [Key] = []
    private var values: [Key: Value] = [:]

    init(capacity: Int) {
        self.capacity = max(capacity, 1)
    }

    var count: Int { values.count }

    /// The value for `key`, which becomes the most recently used.
    mutating func value(for key: Key) -> Value? {
        guard let value = values[key] else { return nil }
        touch(key)
        return value
    }

    func contains(_ key: Key) -> Bool { values[key] != nil }

    /// The value for `key`, without making it more recently used.
    func peek(_ key: Key) -> Value? { values[key] }

    mutating func insert(_ value: Value, for key: Key) {
        values[key] = value
        touch(key)
        while order.count > capacity {
            values[order.removeFirst()] = nil
        }
    }

    /// Keeps `value` only where there is room, as the least recently used:
    /// something fetched on a guess never pushes out something used, and is
    /// the first to go. A key already held is left as it is.
    mutating func insertIfRoom(_ value: Value, for key: Key) {
        guard values[key] == nil, order.count < capacity else { return }
        values[key] = value
        order.insert(key, at: 0)
    }

    /// Replaces the value for `key` without making it more recently used.
    mutating func update(_ value: Value, for key: Key) {
        guard values[key] != nil else { return }
        values[key] = value
    }

    mutating func remove(_ key: Key) {
        guard values.removeValue(forKey: key) != nil else { return }
        order.removeAll { $0 == key }
    }

    mutating func removeAll() {
        values.removeAll()
        order.removeAll()
    }

    private mutating func touch(_ key: Key) {
        order.removeAll { $0 == key }
        order.append(key)
    }
}

/// The transcripts of recently opened conversations, kept in memory so going
/// back to one draws it in the first frame instead of after a round trip. The
/// conversation still refetches in the background and replaces what is shown
/// if the server has something newer, so a cached copy is only ever a head
/// start. Nothing is written to disk, and the cache is emptied under memory
/// pressure.
final class ChatTranscriptCache: @unchecked Sendable {
    /// Enough for an evening of going back and forth plus the rows in view,
    /// fetched ahead; a long transcript is about a hundred kilobytes.
    static let capacity = 24
    /// How many of the newest conversations are fetched ahead of a first open.
    static let prefetchCount = 3
    /// How long a tap on a conversation may go unanswered while its
    /// transcript is fetched: a fetch already under way (started on touch
    /// down, or ahead) usually lands inside it, and it is too short to feel.
    static let holdLimit: Duration = .milliseconds(120)
    /// How long, from the tap, the pane waits for a transcript before the
    /// conversation is opened without one and loads itself.
    static let arrivalLimit: Duration = .milliseconds(600)
    /// How many conversations are fetched ahead at once.
    static let prefetchWidth = 3

    private let lock = NSLock()
    private var recent = RecentCache<Int, ChatThreadDetail>(capacity: ChatTranscriptCache.capacity)
    private var memoryWarning: NSObjectProtocol?
    private var rememberedList: ThreadList?
    /// Fetches under way, so a row touched while it is being fetched ahead
    /// shares that request instead of starting another.
    private var fetches: [Int: Task<ChatThreadDetail?, Never>] = [:]
    /// Counts `removeAll`, so a fetch that began for one account never
    /// stores into the cache of the next.
    private var generation = 0

    /// The conversation list as it was last loaded.
    struct ThreadList {
        var threads: [ChatThread]
        var loadedAt: Date
    }

    init() {
        memoryWarning = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: nil
        ) { [weak self] _ in
            self?.removeAll()
        }
    }

    deinit {
        if let memoryWarning { NotificationCenter.default.removeObserver(memoryWarning) }
    }

    func transcript(for thread: Int) -> ChatThreadDetail? {
        lock.withLock { recent.value(for: thread) }
    }

    func contains(_ thread: Int) -> Bool {
        lock.withLock { recent.contains(thread) }
    }

    func store(_ detail: ChatThreadDetail, for thread: Int) {
        lock.withLock { recent.insert(detail, for: thread) }
    }

    func remove(_ thread: Int) {
        lock.withLock { recent.remove(thread) }
    }

    func removeAll() {
        let cancelled = lock.withLock {
            recent.removeAll()
            rememberedList = nil
            generation += 1
            defer { fetches.removeAll() }
            return Array(fetches.values)
        }
        cancelled.forEach { $0.cancel() }
    }

    /// Gives a cached conversation its new title, so reopening it does not
    /// show the old one until the refresh lands.
    func rename(_ thread: Int, to title: String) {
        lock.withLock {
            guard let detail = recent.peek(thread) else { return }
            recent.update(ChatThreadDetail(thread: .init(id: detail.thread.id, title: title),
                                           messages: detail.messages, context: detail.context), for: thread)
        }
    }

    /// The list the thread list last showed, so the sidebar and the drawer
    /// (one of them is in use at a time) pick up where the other left off.
    var threadList: ThreadList? {
        lock.withLock { rememberedList }
    }

    func remember(_ threads: [ChatThread], loadedAt: Date) {
        lock.withLock { rememberedList = ThreadList(threads: threads, loadedAt: loadedAt) }
    }

    /// The conversations fetched ahead of a first open: the newest few.
    static func newest(_ threads: [ChatThread]) -> [Int] {
        threads.sorted { $0.updatedAt > $1.updatedAt }.prefix(prefetchCount).map(\.id)
    }

    /// Fetches the conversations in `threads` that are not cached yet,
    /// quietly and a few at a time in the order given, so the first open of
    /// a likely conversation is as fast as a return to it. A failure here is
    /// not an error: the conversation loads itself when it is opened.
    func prefetch(_ threads: [Int], api: APIClient) async {
        for batch in Self.batches(threads.filter { !contains($0) }) {
            guard !Task.isCancelled else { return }
            let fetches = batch.map { fetch($0, api: api) }
            for fetch in fetches { _ = await fetch.value }
        }
    }

    /// `threads` in the order given, `prefetchWidth` at a time.
    static func batches(_ threads: [Int], width: Int = prefetchWidth) -> [[Int]] {
        guard width > 0 else { return [] }
        return stride(from: 0, to: threads.count, by: width).map { Array(threads[$0 ..< min($0 + width, threads.count)]) }
    }

    /// Starts fetching one conversation now, ahead of the others: the row
    /// under a finger is about to be opened.
    func warm(_ thread: Int, api: APIClient) {
        guard !contains(thread) else { return }
        _ = fetch(thread, api: api, priority: .userInitiated)
    }

    /// The transcript of `thread`: from memory, or fetched, waiting at most
    /// `limit`. Nil when it has not arrived in time (the fetch carries on and
    /// is kept for the next open) or could not be fetched.
    func transcript(for thread: Int, api: APIClient, within limit: Duration) async -> ChatThreadDetail? {
        if let cached = transcript(for: thread) { return cached }
        let fetch = fetch(thread, api: api, priority: .userInitiated)
        let first = FirstResult<ChatThreadDetail?>()
        let detail = await withCheckedContinuation { continuation in
            first.continuation = continuation
            Task(priority: .userInitiated) { first.resume(await fetch.value) }
            Task(priority: .userInitiated) {
                try? await Task.sleep(for: limit)
                first.resume(nil)
            }
        }
        // It is about to be shown, so it is kept even where a transcript
        // fetched on a guess would not have been.
        if let detail {
            lock.withLock {
                if !recent.contains(thread) { recent.insert(detail, for: thread) }
            }
        }
        return detail
    }

    /// The one fetch of `thread` under way, started if there is none. What
    /// it brings back is stored unless an open conversation stored something
    /// newer meanwhile, and never at the cost of a transcript already in use.
    private func fetch(_ thread: Int, api: APIClient, priority: TaskPriority = .utility) -> Task<ChatThreadDetail?, Never> {
        lock.withLock {
            if let running = fetches[thread] { return running }
            let started = generation
            let task = Task(priority: priority) { [weak self] () -> ChatThreadDetail? in
                let detail = try? await ChatService(api: api).threadDetail(id: thread)
                guard let self else { return detail }
                return self.lock.withLock {
                    guard self.generation == started else { return nil }
                    self.fetches[thread] = nil
                    if let detail { self.recent.insertIfRoom(detail, for: thread) }
                    return detail
                }
            }
            fetches[thread] = task
            return task
        }
    }
}

/// Resumes a continuation with whichever of several answers comes first.
private final class FirstResult<Value>: @unchecked Sendable {
    private let lock = NSLock()
    var continuation: CheckedContinuation<Value, Never>?

    func resume(_ value: Value) {
        let waiting = lock.withLock {
            defer { continuation = nil }
            return continuation
        }
        waiting?.resume(returning: value)
    }
}

private struct ChatTranscriptCacheKey: EnvironmentKey {
    static let defaultValue: ChatTranscriptCache? = nil
}

extension EnvironmentValues {
    /// The transcripts cached for the signed-in Coach tab; nil anywhere else,
    /// where nothing is kept.
    var chatTranscripts: ChatTranscriptCache? {
        get { self[ChatTranscriptCacheKey.self] }
        set { self[ChatTranscriptCacheKey.self] = newValue }
    }
}
