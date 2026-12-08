import UIKit

/// Pings the main queue every 500 ms from a utility queue and reports when it
/// doesn't answer for 2 s. Runs in release builds. See `MainThreadStallMonitor`
/// for what is written and when.
///
/// A ping is one closure per beat, and only one is ever in flight, so a stuck
/// main thread never builds up a backlog.
final class StallWatchdog {
    static let interval: TimeInterval = 0.5

    /// Reports through `ClientLogger`, the screen and pose from `ScreenTracker`.
    static let shared = StallWatchdog(monitor: MainThreadStallMonitor(
        store: UserDefaultsStallMarkerStore(),
        build: ClientLogger.appVersion() ?? "unknown",
        snapshot: { ScreenTracker.shared.snapshot() },
        emit: { StallWatchdog.log($0) }
    ))

    private let monitor: MainThreadStallMonitor
    private let interval: TimeInterval
    private let queue = DispatchQueue(label: "com.georgenijo.coach.stallwatchdog", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var observers: [NSObjectProtocol] = []

    init(monitor: MainThreadStallMonitor, interval: TimeInterval = StallWatchdog.interval) {
        self.monitor = monitor
        self.interval = interval
    }

    /// Call once at launch, on the main thread: report a stall the last run
    /// was killed in, then start probing and follow the app's lifecycle.
    func launch() {
        monitor.reportKilledStall()
        start()
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
                self?.stop()
            },
            center.addObserver(forName: UIApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
                self?.stop()
            },
            center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
                self?.start()
            },
        ]
    }

    func start() {
        queue.async { [self] in
            guard timer == nil else { return }
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + interval, repeating: interval, leeway: .milliseconds(50))
            timer.setEventHandler { [monitor] in
                guard let generation = monitor.tick() else { return }
                DispatchQueue.main.async { monitor.acknowledge(generation: generation) }
            }
            timer.resume()
            self.timer = timer
        }
    }

    func stop() {
        queue.async { [self] in
            timer?.cancel()
            timer = nil
            monitor.suspend()
        }
    }

    private static func log(_ event: StallEvent) {
        switch event {
        case let .stall(seconds, marker):
            ClientLogger.shared.warn("main_thread_stall", details: [
                "duration_ms": Int((seconds * 1000).rounded()),
                "screen": marker.screen,
                "pose": marker.pose,
                "app_build": marker.build,
                "started_at": isoString(marker.startedAt),
            ])
        case let .killed(marker):
            ClientLogger.shared.error("main_thread_stall_killed", details: [
                "screen": marker.screen,
                "pose": marker.pose,
                "app_build": marker.build,
                "started_at": isoString(marker.startedAt),
                "relaunch_build": ClientLogger.appVersion() ?? "unknown",
            ])
        }
    }

    private static func isoString(_ seconds: TimeInterval) -> String {
        Date(timeIntervalSince1970: seconds).formatted(.iso8601)
    }
}
