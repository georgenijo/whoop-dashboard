import Foundation
import os

/// Times a thread switch: from the tap on a conversation in the list to the
/// first frame that shows its transcript. Each switch is an `OSSignposter`
/// interval ("ThreadSwitch" in Instruments) and one log line with the
/// duration, so a regression shows up in a trace or in `log stream` without a
/// debugger attached.
@MainActor
enum ThreadSwitchTrace {
    private static let signposter = OSSignposter(subsystem: "com.georgenijo.coach", category: "ThreadSwitch")
    private static let logger = Logger(subsystem: "com.georgenijo.coach", category: "ThreadSwitch")

    private struct Pending {
        let thread: Int
        let id: OSSignpostID
        let state: OSSignpostIntervalState
        let start: ContinuousClock.Instant
    }

    private static var pending: Pending?

    /// The person picked `thread` in the list.
    static func begin(thread: Int) {
        if let stale = pending { signposter.endInterval("ThreadSwitch", stale.state, "superseded") }
        let id = signposter.makeSignpostID()
        let state = signposter.beginInterval("ThreadSwitch", id: id, "thread \(thread)")
        pending = Pending(thread: thread, id: id, state: state, start: .now)
    }

    /// A step inside the switch under way ("history requested", "history
    /// decoded"), as a signpost event and a debug log line with the time so far.
    static func mark(_ step: StaticString, thread: Int?) {
        guard let current = pending, current.thread == thread else { return }
        signposter.emitEvent(step, id: current.id)
        let ms = milliseconds(since: current.start)
        logger.debug("thread \(current.thread, privacy: .public) \(step.description, privacy: .public) at \(ms, format: .fixed(precision: 1), privacy: .public) ms")
    }

    private static func milliseconds(since start: ContinuousClock.Instant) -> Double {
        let elapsed = ContinuousClock.now - start
        return Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15
    }

    /// The transcript of `thread` entered the view tree. The interval ends on
    /// the next turn of the main queue, after the commit that lays the
    /// transcript out and draws its text, which is where the time goes.
    static func transcriptAppeared(thread: Int?, cached: Bool) {
        guard let current = pending, current.thread == thread else { return }
        pending = nil
        DispatchQueue.main.async {
            let ms = milliseconds(since: current.start)
            signposter.endInterval("ThreadSwitch", current.state, "\(cached ? "cached" : "fetched")")
            logger.log("thread \(current.thread, privacy: .public) first transcript frame in \(ms, format: .fixed(precision: 1), privacy: .public) ms (\(cached ? "cached" : "fetched", privacy: .public))")
        }
    }
}
