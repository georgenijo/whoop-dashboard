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

    mutating func insert(_ value: Value, for key: Key) {
        values[key] = value
        touch(key)
        while order.count > capacity {
            values[order.removeFirst()] = nil
        }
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
    /// Enough for an evening of going back and forth; a long transcript is
    /// about a hundred kilobytes.
    static let capacity = 12
    /// How many of the newest conversations are fetched ahead of a first open.
    static let prefetchCount = 3

    private let lock = NSLock()
    private var recent = RecentCache<Int, ChatThreadDetail>(capacity: ChatTranscriptCache.capacity)
    private var memoryWarning: NSObjectProtocol?
    private var rememberedList: ThreadList?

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
        lock.withLock {
            recent.removeAll()
            rememberedList = nil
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

    /// Fetches the newest conversations that are not cached yet, quietly and
    /// one at a time, so the first open of a likely conversation is as fast
    /// as a return to it. A failure here is not an error: the conversation
    /// loads itself when it is opened.
    func prefetch(_ threads: [ChatThread], api: APIClient) async {
        let wanted = threads.sorted { $0.updatedAt > $1.updatedAt }
            .prefix(Self.prefetchCount)
            .map(\.id)
            .filter { !contains($0) }
        for id in wanted {
            guard !Task.isCancelled else { return }
            guard !contains(id), let detail = try? await ChatService(api: api).threadDetail(id: id) else { continue }
            // An open conversation may have stored something newer meanwhile.
            lock.withLock {
                if !recent.contains(id) { recent.insert(detail, for: id) }
            }
        }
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
