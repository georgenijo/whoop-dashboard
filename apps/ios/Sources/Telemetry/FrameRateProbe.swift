#if DEBUG
import QuartzCore
import SwiftUI
import UIKit

/// Measures live frame pacing (`CADisplayLink`), main-thread RunLoop turn
/// durations (`CFRunLoopObserver`), and SwiftUI body re-evaluation counts
/// during UI benchmark runs (`-COACH_UI_FPS_PROBE 1`).
///
/// Purely read-only from accessibility queries (no side effects during XCUITest
/// tree snapshots). Tests compute exact per-scenario deltas by reading before
/// and after each gesture.
final class FrameRateProbe: @unchecked Sendable {
    static let shared = FrameRateProbe()

    private let lock = NSLock()
    private var started = false
    private var displayLink: CADisplayLink?
    private var lastFrameTimestamp: CFTimeInterval = 0

    // Cumulative counters (monotonically increasing, diffed by XCUITest per scenario)
    private var totalFrames = 0
    private var totalFrameTimeMs = 0.0
    private var totalDrop60 = 0
    private var totalHitchMs = 0.0
    private var totalOver8 = 0
    private var totalOver16 = 0
    private var totalTodayBodies = 0
    private var totalLandformBodies = 0
    private var totalActivityBodies = 0
    private var totalPlansBodies = 0

    // Timestamped recent samples for sliding-window max/p95
    private var recentFrames: [(at: CFTimeInterval, dtMs: Double)] = []
    private var recentWork: [(at: CFTimeInterval, workMs: Double)] = []

    private var runLoopObserver: CFRunLoopObserver?
    private var turnStart: CFTimeInterval = 0

    private(set) var isActive = false

    func start() {
        lock.lock()
        guard !started else { lock.unlock(); return }
        started = true
        isActive = true
        lock.unlock()

        DispatchQueue.main.async { [self] in
            let link = CADisplayLink(target: self, selector: #selector(onDisplayLink(_:)))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
            link.add(to: .main, forMode: .common)
            self.displayLink = link

            let activities: CFRunLoopActivity = [.afterWaiting, .beforeWaiting]
            let observer = CFRunLoopObserverCreateWithHandler(kCFAllocatorDefault, activities.rawValue, true, 0) { [weak self] _, activity in
                guard let self else { return }
                let now = CACurrentMediaTime()
                if activity == .afterWaiting {
                    self.turnStart = now
                } else if activity == .beforeWaiting, self.turnStart > 0 {
                    let ms = (now - self.turnStart) * 1000.0
                    self.turnStart = 0
                    if ms >= 0.25 {
                        self.lock.lock()
                        if ms > 8.33 { self.totalOver8 += 1 }
                        if ms > 16.67 { self.totalOver16 += 1 }
                        self.recentWork.append((now, ms))
                        if self.recentWork.count > 2000 { self.recentWork.removeFirst(500) }
                        self.lock.unlock()
                    }
                }
            }
            if let observer {
                CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
                self.runLoopObserver = observer
            }
        }
    }

    func noteTodayBody() {
        guard isActive else { return }
        lock.lock(); totalTodayBodies += 1; lock.unlock()
    }

    func noteLandformBody() {
        guard isActive else { return }
        lock.lock(); totalLandformBodies += 1; lock.unlock()
    }

    func noteActivityBody() {
        guard isActive else { return }
        lock.lock(); totalActivityBodies += 1; lock.unlock()
    }

    func notePlansBody() {
        guard isActive else { return }
        lock.lock(); totalPlansBodies += 1; lock.unlock()
    }

    @objc private func onDisplayLink(_ link: CADisplayLink) {
        let ts = link.timestamp
        let now = CACurrentMediaTime()
        lock.lock()
        if lastFrameTimestamp > 0 {
            let dtMs = (ts - lastFrameTimestamp) * 1000.0
            if dtMs > 0 && dtMs < 5000 {
                totalFrames += 1
                totalFrameTimeMs += dtMs
                if dtMs > 20.0 { totalDrop60 += 1 }
                if dtMs > 16.67 { totalHitchMs += (dtMs - 16.67) }
                recentFrames.append((now, dtMs))
                if recentFrames.count > 2000 { recentFrames.removeFirst(500) }
            }
        }
        lastFrameTimestamp = ts
        lock.unlock()
    }

    /// Read-only snapshot formatted as key=value pairs.
    func formattedSnapshot() -> String {
        let now = CACurrentMediaTime()
        let windowCutoff = now - 5.0
        lock.lock()
        let frames = totalFrames
        let frameMs = totalFrameTimeMs
        let drop60 = totalDrop60
        let hitchMs = totalHitchMs
        let over8 = totalOver8
        let over16 = totalOver16
        let tb = totalTodayBodies
        let lb = totalLandformBodies
        let ab = totalActivityBodies
        let pb = totalPlansBodies
        let winFrames = recentFrames.filter { $0.at >= windowCutoff }.map(\.dtMs)
        let winWorks = recentWork.filter { $0.at >= windowCutoff }.map(\.workMs)
        lock.unlock()

        let sortedF = winFrames.sorted()
        let sortedW = winWorks.sorted()
        let p95 = percentile(sortedF, 0.95)
        let maxF = sortedF.last ?? 0
        let workP95 = percentile(sortedW, 0.95)
        let workMax = sortedW.last ?? 0
        return String(
            format: "frames=%d frameMs=%.1f drop60=%d hitchMs=%.1f over8=%d over16=%d winP95=%.1f winMax=%.1f winWorkP95=%.1f winWorkMax=%.1f todayB=%d lfB=%d actB=%d plansB=%d",
            frames, frameMs, drop60, hitchMs, over8, over16, p95, maxF, workP95, workMax, tb, lb, ab, pb
        )
    }

    private func percentile(_ sorted: [Double], _ p: Double) -> Double {
        guard !sorted.isEmpty else { return 0 }
        let idx = min(sorted.count - 1, max(0, Int((Double(sorted.count - 1) * p).rounded())))
        return sorted[idx]
    }
}

/// Pure read-only accessibility element exposing `FrameRateProbe` metrics.
/// Mounted only when `-COACH_UI_FPS_PROBE 1` is passed.
struct FrameRateProbeOverlay: View {
    var body: some View {
        FrameRateReadoutView()
            .frame(width: 2, height: 2)
            .allowsHitTesting(false)
            .onAppear { FrameRateProbe.shared.start() }
    }
}

private struct FrameRateReadoutView: UIViewRepresentable {
    func makeUIView(context: Context) -> ReadoutUIView {
        let view = ReadoutUIView()
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = true
        view.accessibilityIdentifier = "ui-fps"
        return view
    }

    func updateUIView(_ uiView: ReadoutUIView, context: Context) {}

    final class ReadoutUIView: UIView {
        override var accessibilityLabel: String? {
            get { FrameRateProbe.shared.formattedSnapshot() }
            set {}
        }
    }
}
#endif
