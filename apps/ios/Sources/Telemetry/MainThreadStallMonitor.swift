import Foundation

/// What a stall leaves in `UserDefaults` while it is going on. If the process
/// dies mid-stall (the watchdog kills an app whose main thread won't answer),
/// the next launch finds this and reports the kill.
struct StallMarker: Equatable {
    /// Wall-clock seconds since 1970 at which the main thread stopped answering.
    var startedAt: TimeInterval
    var screen: String
    var pose: String
    var build: String
}

protocol StallMarkerStore: AnyObject {
    func load() -> StallMarker?
    func save(_ marker: StallMarker)
    func clear()
}

final class UserDefaultsStallMarkerStore: StallMarkerStore {
    private let defaults: UserDefaults

    private enum Key {
        static let startedAt = "stall_started_at"
        static let screen = "stall_screen"
        static let pose = "stall_pose"
        static let build = "stall_build"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load() -> StallMarker? {
        guard defaults.object(forKey: Key.startedAt) != nil else { return nil }
        return StallMarker(
            startedAt: defaults.double(forKey: Key.startedAt),
            screen: defaults.string(forKey: Key.screen) ?? "unknown",
            pose: defaults.string(forKey: Key.pose) ?? "unknown",
            build: defaults.string(forKey: Key.build) ?? "unknown"
        )
    }

    func save(_ marker: StallMarker) {
        defaults.set(marker.startedAt, forKey: Key.startedAt)
        defaults.set(marker.screen, forKey: Key.screen)
        defaults.set(marker.pose, forKey: Key.pose)
        defaults.set(marker.build, forKey: Key.build)
    }

    func clear() {
        for key in [Key.startedAt, Key.screen, Key.pose, Key.build] {
            defaults.removeObject(forKey: key)
        }
    }
}

enum StallEvent: Equatable {
    /// The main thread was unresponsive for `seconds` and has recovered.
    case stall(seconds: Double, marker: StallMarker)
    /// The previous run was killed while the main thread was unresponsive.
    case killed(marker: StallMarker)
}

/// The stall state machine, with no timers or threads of its own.
///
/// A prober calls `tick()` on a fixed beat from a background thread. When
/// `tick()` returns a generation, the prober sends a ping to the main queue
/// that calls `acknowledge(generation:)`. A ping that is still unanswered
/// after `threshold` seconds is a stall: the marker is written. When the ping
/// is finally answered the stall has ended: the marker is cleared and the
/// event is emitted, at most once per `minEventGap` seconds.
///
/// `suspend()` throws away the ping in flight. Call it when the app leaves the
/// foreground or terminates, so a normal exit leaves no marker and a ping that
/// sat in a suspended process is never read as a stall.
final class MainThreadStallMonitor: @unchecked Sendable {
    static let threshold: TimeInterval = 2
    static let minEventGap: TimeInterval = 30

    private let store: StallMarkerStore
    private let uptime: () -> TimeInterval
    private let wallClock: () -> Date
    private let build: String
    private let snapshot: () -> ScreenTracker.Snapshot
    private let emit: (StallEvent) -> Void
    private let threshold: TimeInterval
    private let minEventGap: TimeInterval

    private let lock = NSLock()
    private var generation = 0
    private var outstandingSince: TimeInterval?
    private var stalled = false
    private var lastEmittedAt: TimeInterval?

    init(
        store: StallMarkerStore,
        build: String,
        snapshot: @escaping () -> ScreenTracker.Snapshot,
        emit: @escaping (StallEvent) -> Void,
        uptime: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        wallClock: @escaping () -> Date = { Date() },
        threshold: TimeInterval = MainThreadStallMonitor.threshold,
        minEventGap: TimeInterval = MainThreadStallMonitor.minEventGap
    ) {
        self.store = store
        self.build = build
        self.snapshot = snapshot
        self.emit = emit
        self.uptime = uptime
        self.wallClock = wallClock
        self.threshold = threshold
        self.minEventGap = minEventGap
    }

    /// One beat of the prober. Returns the generation to ping the main queue
    /// with, or nil when the previous ping is still unanswered.
    func tick() -> Int? {
        lock.lock(); defer { lock.unlock() }
        let now = uptime()
        guard let since = outstandingSince else {
            outstandingSince = now
            return generation
        }
        if !stalled, now - since >= threshold {
            stalled = true
            let at = snapshot()
            store.save(StallMarker(
                startedAt: wallClock().timeIntervalSince1970 - (now - since),
                screen: at.screen,
                pose: at.pose,
                build: build
            ))
        }
        return nil
    }

    /// The main queue answered the ping sent with `generation`.
    func acknowledge(generation answered: Int) {
        var event: StallEvent?
        lock.lock()
        let now = uptime()
        if answered == generation, let since = outstandingSince {
            outstandingSince = nil
            if stalled {
                stalled = false
                let marker = store.load()
                store.clear()
                if let marker, lastEmittedAt.map({ now - $0 >= minEventGap }) ?? true {
                    lastEmittedAt = now
                    event = .stall(seconds: now - since, marker: marker)
                }
            }
        }
        lock.unlock()
        if let event { emit(event) }
    }

    /// The app is leaving the foreground or terminating. Forget the ping in
    /// flight and leave no marker behind.
    func suspend() {
        lock.lock(); defer { lock.unlock() }
        generation += 1
        outstandingSince = nil
        if stalled {
            stalled = false
            store.clear()
        }
    }

    /// At launch: a marker still set means the last run died mid-stall.
    func reportKilledStall() {
        lock.lock()
        let marker = store.load()
        if marker != nil { store.clear() }
        lock.unlock()
        if let marker { emit(.killed(marker: marker)) }
    }
}
