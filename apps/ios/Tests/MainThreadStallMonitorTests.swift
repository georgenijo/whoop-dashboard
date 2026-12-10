import XCTest
@testable import Coach

final class MainThreadStallMonitorTests: XCTestCase {
    private final class MemoryStore: StallMarkerStore {
        var marker: StallMarker?
        func load() -> StallMarker? { marker }
        func save(_ marker: StallMarker) { self.marker = marker }
        func clear() { marker = nil }
    }

    private var uptime: TimeInterval = 1000
    private var store = MemoryStore()
    private var events: [StallEvent] = []
    private var tracker = ScreenTracker()

    override func setUp() {
        uptime = 1000
        store = MemoryStore()
        events = []
        tracker = ScreenTracker()
        tracker.select(tab: "coach")
        tracker.enter("coach.chat", tab: "coach")
        tracker.setPose("inner-portrait")
    }

    private func makeMonitor(minEventGap: TimeInterval = 30) -> MainThreadStallMonitor {
        MainThreadStallMonitor(
            store: store,
            build: "9.9(1)",
            snapshot: { [tracker] in tracker.snapshot() },
            emit: { [unowned self] in events.append($0) },
            uptime: { [unowned self] in uptime },
            wallClock: { Date(timeIntervalSince1970: 5_000_000) },
            minEventGap: minEventGap
        )
    }

    func testAnsweredPingsLeaveNothing() throws {
        let monitor = makeMonitor()
        for _ in 0..<10 {
            let generation = try XCTUnwrap(monitor.tick())
            uptime += 0.5
            monitor.acknowledge(generation: generation)
        }
        XCTAssertNil(store.marker)
        XCTAssertTrue(events.isEmpty)
    }

    func testSlowButUnderThresholdIsNotAStall() throws {
        let monitor = makeMonitor()
        let generation = try XCTUnwrap(monitor.tick())
        uptime += 1.9
        XCTAssertNil(monitor.tick())
        XCTAssertNil(store.marker)
        monitor.acknowledge(generation: generation)
        XCTAssertTrue(events.isEmpty)
    }

    func testStallWritesMarkerThenLogsWhenItRecovers() throws {
        let monitor = makeMonitor()
        let generation = try XCTUnwrap(monitor.tick())
        uptime += 2
        XCTAssertNil(monitor.tick(), "one ping in flight at a time")
        let marker = try XCTUnwrap(store.marker)
        XCTAssertEqual(marker.screen, "coach.chat")
        XCTAssertEqual(marker.pose, "inner-portrait")
        XCTAssertEqual(marker.build, "9.9(1)")
        XCTAssertEqual(marker.startedAt, 5_000_000 - 2, accuracy: 0.001)
        XCTAssertTrue(events.isEmpty, "nothing is logged until the main thread answers")

        uptime += 1.5
        monitor.acknowledge(generation: generation)
        XCTAssertNil(store.marker, "recovery clears the marker")
        XCTAssertEqual(events, [.stall(seconds: 3.5, marker: marker)])
    }

    func testMarkerSurvivesUntilKilledReport() throws {
        let monitor = makeMonitor()
        _ = monitor.tick()
        uptime += 2.5
        _ = monitor.tick()
        let marker = try XCTUnwrap(store.marker)

        // The process dies here; the next launch has a new monitor on the same store.
        let next = makeMonitor()
        next.reportKilledStall()
        XCTAssertEqual(events, [.killed(marker: marker)])
        XCTAssertNil(store.marker)
        next.reportKilledStall()
        XCTAssertEqual(events.count, 1, "reported once")
    }

    func testNoMarkerNoKilledReport() {
        makeMonitor().reportKilledStall()
        XCTAssertTrue(events.isEmpty)
    }

    func testStallEventsAreRateLimited() throws {
        let monitor = makeMonitor()
        func stall(for seconds: TimeInterval) throws {
            let generation = try XCTUnwrap(monitor.tick())
            uptime += 2
            _ = monitor.tick()
            uptime += seconds - 2
            monitor.acknowledge(generation: generation)
        }
        try stall(for: 3)
        uptime += 10
        try stall(for: 3)
        XCTAssertEqual(events.count, 1, "a second stall inside 30 s is not logged")
        XCTAssertNil(store.marker, "but it still clears its marker")
        uptime += 30
        try stall(for: 3)
        XCTAssertEqual(events.count, 2)
    }

    func testSuspendMidStallLeavesNoMarkerAndIgnoresALateAnswer() throws {
        let monitor = makeMonitor()
        let generation = try XCTUnwrap(monitor.tick())
        uptime += 2.5
        _ = monitor.tick()
        XCTAssertNotNil(store.marker)

        monitor.suspend()
        XCTAssertNil(store.marker)

        // The process sat suspended; the old ping is answered long after.
        uptime += 600
        monitor.acknowledge(generation: generation)
        XCTAssertTrue(events.isEmpty)

        // Probing starts over cleanly on foreground.
        let fresh = try XCTUnwrap(monitor.tick())
        XCTAssertNotEqual(fresh, generation)
        uptime += 0.4
        monitor.acknowledge(generation: fresh)
        XCTAssertTrue(events.isEmpty)
    }

    func testMarkerStoreRoundTrip() throws {
        let suite = "stall-marker-tests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = UserDefaultsStallMarkerStore(defaults: defaults)
        XCTAssertNil(store.load())
        let marker = StallMarker(startedAt: 123.5, screen: "today", pose: "folded", build: "1.0(2)")
        store.save(marker)
        XCTAssertEqual(store.load(), marker)
        XCTAssertNotNil(defaults.object(forKey: "stall_started_at"))
        store.clear()
        XCTAssertNil(store.load())
    }

    /// The real thing: a timer on a utility queue, the real main queue, and a
    /// main thread that doesn't answer until the watchdog has seen it stuck.
    ///
    /// The main thread is held until the watchdog notices rather than for a
    /// fixed time: on a busy CI host the utility queue's timer can run late,
    /// and a fixed 2.5 s block then ended before the watchdog had counted 2 s
    /// of it, so nothing was logged.
    func testWatchdogRecordsARealMainThreadBlock() throws {
        let events = Locked<[StallEvent]>([])
        let noticed = Locked(false)
        let answered = expectation(description: "stall logged")
        let monitor = MainThreadStallMonitor(
            store: store,
            build: "test",
            snapshot: {
                // Taken once, when a ping has gone unanswered past the threshold.
                noticed.mutate { $0 = true }
                return ScreenTracker.Snapshot(screen: "plans", pose: "folded")
            },
            emit: { event in
                events.mutate { $0.append(event) }
                answered.fulfill()
            }
        )
        let watchdog = StallWatchdog(monitor: monitor, interval: 0.1)
        watchdog.start()
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        XCTAssertTrue(events.value.isEmpty)

        // Bounded, so a watchdog that never notices fails instead of hanging.
        let blockedAt = Date()
        while !noticed.value, Date().timeIntervalSince(blockedAt) < 10 {
            Thread.sleep(forTimeInterval: 0.05)
        }
        XCTAssertTrue(noticed.value, "the watchdog did not notice a 10 s main-thread block")
        wait(for: [answered], timeout: 5)
        watchdog.stop()

        guard case let .stall(seconds, marker)? = events.value.first else {
            return XCTFail("expected a stall, got \(events.value)")
        }
        XCTAssertGreaterThanOrEqual(seconds, 2)
        XCTAssertLessThan(seconds, 12)
        XCTAssertEqual(marker.screen, "plans")
        XCTAssertNil(store.marker)
    }
}

private final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: Value
    init(_ value: Value) { storage = value }
    var value: Value { lock.lock(); defer { lock.unlock() }; return storage }
    func mutate(_ body: (inout Value) -> Void) { lock.lock(); body(&storage); lock.unlock() }
}
