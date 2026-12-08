import SwiftUI

/// Where the app is right now, as a short string a background thread can read.
///
/// The stall watchdog (`StallWatchdog`) runs off the main thread and must name
/// the screen the main thread was stuck on, so this is a lock-protected value,
/// not `@MainActor` state. Screens are named `today`, `coach.list`,
/// `coach.chat`, `activity.log`, `activity.run`, `activity.year`, `plans` and
/// `settings`; the pose is `folded`, `inner-portrait` or `inner-landscape`.
///
/// Each tab keeps its own stack of pushed screens, so a screen that appears or
/// disappears in a tab that isn't selected can't rename the one on show. The
/// current screen is the top of the selected tab's stack, or the tab's root.
final class ScreenTracker: @unchecked Sendable {
    static let shared = ScreenTracker()

    struct Snapshot: Equatable {
        var screen: String
        var pose: String
    }

    /// The root screen of each tab, by tab name.
    static let roots: [String: String] = [
        "today": "today",
        "coach": "coach.list",
        "activity": "activity.log",
        "plans": "plans",
    ]

    private let lock = NSLock()
    private var tab = "today"
    private var stacks: [String: [String]] = [:]
    private var pose = "unknown"

    init() {}

    func select(tab: String) {
        lock.lock(); defer { lock.unlock() }
        self.tab = tab
    }

    /// A screen came on show in `tab`, or in the selected tab when nil. Entering
    /// twice leaves one entry. Returns the tab it was entered in.
    @discardableResult
    func enter(_ screen: String, tab: String? = nil) -> String {
        lock.lock(); defer { lock.unlock() }
        let tab = tab ?? self.tab
        var stack = stacks[tab, default: []]
        stack.removeAll { $0 == screen }
        stack.append(screen)
        stacks[tab] = stack
        return tab
    }

    /// A screen went off show. Leaving one that isn't there does nothing.
    func leave(_ screen: String, tab: String) {
        lock.lock(); defer { lock.unlock() }
        stacks[tab]?.removeAll { $0 == screen }
    }

    func setPose(_ pose: String) {
        lock.lock(); defer { lock.unlock() }
        self.pose = pose
    }

    func snapshot() -> Snapshot {
        lock.lock(); defer { lock.unlock() }
        let screen = stacks[tab]?.last ?? Self.roots[tab] ?? tab
        return Snapshot(screen: screen, pose: pose)
    }
}

extension PaneGeometry.Pose {
    /// The pose's name in telemetry.
    var telemetryName: String {
        switch self {
        case .landscape: "inner-landscape"
        case .portrait: "inner-portrait"
        case .folded: "folded"
        }
    }
}

extension View {
    /// Marks `screen` as the one on show in `tab` (the selected tab when nil)
    /// while this view is on screen, and keeps the pose current from the
    /// view's own frame.
    func trackScreen(_ screen: String, tab: String? = nil) -> some View {
        modifier(TrackScreen(screen: screen, tab: tab))
    }
}

private struct TrackScreen: ViewModifier {
    let screen: String
    let tab: String?
    @State private var enteredTab: String?
    @Environment(\.horizontalSizeClass) private var sizeClass

    func body(content: Content) -> some View {
        content
            .onAppear { enteredTab = ScreenTracker.shared.enter(screen, tab: tab) }
            .onDisappear {
                if let enteredTab { ScreenTracker.shared.leave(screen, tab: enteredTab) }
                enteredTab = nil
            }
            .onGeometryChange(for: FoldGeometry.self) { FoldGeometry.measure($0) } action: { fold in
                guard fold.width > 0 else { return }
                ScreenTracker.shared.setPose(
                    PaneGeometry.resolve(fold: fold, isRegular: sizeClass == .regular).pose.telemetryName)
            }
    }
}
