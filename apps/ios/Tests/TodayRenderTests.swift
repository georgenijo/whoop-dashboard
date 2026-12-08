import SwiftUI
import UIKit
import XCTest
@testable import Coach

/// Renders Today in every pose, light and dark, from synthetic fixtures, so it
/// can be compared with the design mockups. Skipped unless `COACH_SHOT_DIR` is
/// set (pass it as `TEST_RUNNER_COACH_SHOT_DIR` to `xcodebuild test`), so it
/// never runs in CI.
@MainActor
final class TodayRenderTests: XCTestCase {
    // MARK: Synthetic fixtures (no real user data)

    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .current
        return c
    }

    /// Monday, December 7, noon.
    private var now: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 12))! }

    private func day(_ key: String) -> Date { ChartDate.parse(key)! }

    /// 30 recovery readings ending today: a drift up, one spike, then a drop.
    private func trend(ending last: Double = 45) -> [TrendPoint] {
        var values: [Double] = [47, 49, 55, 60, 58, 56, 61, 65, 62, 57, 54, 56, 59, 64, 66, 68, 63, 60, 62, 68, 74, 78, 69, 66, 71, 80, 86, 72, 58]
        values.append(last)
        return values.enumerated().map { index, value in
            let date = calendar.date(byAdding: .day, value: index - 29, to: now)!
            return TrendPoint(date: ChartDate.key(date), raw: value, ma7: nil, ma30: nil)
        }
    }

    private func facts(score: Double? = 45, average: Double? = 57, fallback: Bool = false) -> TodayFacts {
        TodayFacts(
            score: score, scoreDate: fallback ? day("2026-12-06") : day("2026-12-07"), isFallback: fallback,
            recoveryAverage: average, sleepHours: 5.6, sleepNeedHours: 10.8,
            hrv: 37, hrvChange: -1, hrvAverage: 38, rhr: 63, rhrChange: 1, rhrAverage: 63,
            strain: 20.5, strainDay: day("2026-12-06"), hardest: .since(day("2026-02-21")), hasBrief: true,
            stepsToday: 676, stepsYesterday: 5013,
            yesterdayWorkouts: [.init(sport: "soccer", distanceM: nil, durationSec: 3600),
                                .init(sport: "running", distanceM: 10_060, durationSec: 3000)],
            yesterday: day("2026-12-06"))
    }

    private var todaysWorkouts: [StrainPayload.TodayWorkout] {
        [.fixture(id: "w1", sport: "running", durationSec: 2700, distanceM: 6000, avgHr: 152, strain: 11.4),
         .fixture(id: "w2", sport: "yoga", durationSec: 1800, distanceM: nil, avgHr: 96, strain: 3.1)]
    }

    // MARK: Rendering

    private struct Pose {
        var name: String
        var window: CGSize
        /// System chrome beside or under the content: the rail, or the tab bar.
        var insets: UIEdgeInsets
        var hinge: ClosedRange<CGFloat>?
        var band: ClosedRange<CGFloat>?
        var regular: Bool
    }

    private let land = Pose(name: "land", window: CGSize(width: 952, height: 670),
                            insets: UIEdgeInsets(top: 0, left: 0, bottom: 0, right: 85), hinge: 455 ... 495, band: nil, regular: true)
    private let port = Pose(name: "port", window: CGSize(width: 662, height: 941),
                            insets: .zero, hinge: nil, band: 451 ... 491, regular: true)
    private let outer = Pose(name: "outer", window: CGSize(width: 458, height: 667),
                             insets: UIEdgeInsets(top: 0, left: 0, bottom: 0, right: 72), hinge: nil, band: nil, regular: false)

    private func outputDirectory() throws -> URL {
        guard let path = ProcessInfo.processInfo.environment["COACH_SHOT_DIR"], !path.isEmpty else {
            throw XCTSkip("COACH_SHOT_DIR not set; renders are a local design check, not a CI test")
        }
        let url = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func today(_ pose: Pose, facts: TodayFacts, workouts: [StrainPayload.TodayWorkout]? = nil,
                       trend: [TrendPoint]? = nil, earlier: Bool = false) -> some View {
        let trend = trend ?? self.trend()
        let calendar = self.calendar
        let now = self.now
        return GeometryReader { viewport in
            let pane = PaneGeometry.resolve(size: viewport.size, hinge: pose.hinge, band: pose.band, isRegular: pose.regular)
            TodayScreen(
                facts: facts, trend: trend, workouts: workouts, earlierDay: earlier ? "2026-12-06" : nil,
                analysisTitle: "Last analysis, Dec 3", now: now, pane: pane,
                context: TodayCopyContext(locale: Locale(identifier: "en_US"), calendar: calendar))
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .environment(\.horizontalSizeClass, pose.regular ? .regular : .compact)
        .background(Theme.Palette.canvas)
    }


    private func render<V: View>(_ view: V, pose: Pose, dark: Bool, scrollTo offset: CGFloat? = nil,
                                 name: String) throws {
        // The simulator's own screen insets leak into a bare window, so the
        // pose's chrome is modelled in SwiftUI instead: ignore every system
        // inset, then add back exactly the rail (or nothing).
        let host = UIHostingController(rootView: ZStack {
            Theme.Palette.canvas
            view
                .safeAreaInset(edge: .trailing, spacing: 0) { Color.clear.frame(width: pose.insets.right) }
                .safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: pose.insets.bottom) }
        }
        .environment(\.colorScheme, dark ? .dark : .light)
        .ignoresSafeArea())
        host.overrideUserInterfaceStyle = dark ? .dark : .light
        let window = UIWindow(frame: CGRect(origin: .zero, size: pose.window))
        window.overrideUserInterfaceStyle = dark ? .dark : .light
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        // The landform draws in over 0.9 s; let it finish.
        RunLoop.main.run(until: Date().addingTimeInterval(1.4))
        if let offset, let scroll = firstScrollView(in: host.view) {
            scroll.setContentOffset(CGPoint(x: 0, y: offset), animated: false)
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let image = UIGraphicsImageRenderer(size: pose.window, format: format).image { _ in
            host.view.drawHierarchy(in: CGRect(origin: .zero, size: pose.window), afterScreenUpdates: true)
        }
        let data = try XCTUnwrap(image.pngData())
        try data.write(to: outputDirectory().appendingPathComponent("\(name).png"))
        window.isHidden = true
    }

    private func firstScrollView(in view: UIView) -> UIScrollView? {
        if let scroll = view as? UIScrollView, scroll.contentSize.height > scroll.bounds.height { return scroll }
        for sub in view.subviews { if let found = firstScrollView(in: sub) { return found } }
        return nil
    }

    // MARK: Tests

    func testRenderPoses() throws {
        _ = try outputDirectory()
        for pose in [land, port, outer] {
            for dark in [false, true] {
                try render(today(pose, facts: facts()), pose: pose, dark: dark,
                           name: "today-\(pose.name)\(dark ? "-dark" : "")")
            }
        }
        try render(today(outer, facts: facts(), workouts: []), pose: outer, dark: false, scrollTo: 420, name: "today-outer-scrolled")
        try render(today(outer, facts: facts(), workouts: todaysWorkouts, earlier: true), pose: outer, dark: false,
                   scrollTo: 420, name: "today-outer-scrolled-workouts")
        try render(today(land, facts: facts(), workouts: todaysWorkouts, earlier: true), pose: land, dark: false,
                   name: "today-land-workouts")
        try render(today(port, facts: facts(), workouts: todaysWorkouts, earlier: true), pose: port, dark: false,
                   name: "today-port-workouts")
    }

    func testRenderStates() throws {
        _ = try outputDirectory()
        let high = trend(ending: 92)
        let low = trend(ending: 30)
        try render(today(outer, facts: facts(score: 92, average: 56), trend: high), pose: outer, dark: false, name: "state-high")
        try render(today(outer, facts: facts(score: 30, average: 60), trend: low), pose: outer, dark: false, name: "state-low")
        try render(today(outer, facts: facts(score: 92, average: 56), trend: high), pose: outer, dark: true, name: "state-high-dark")
        try render(today(outer, facts: facts(score: 30, average: 60), trend: low), pose: outer, dark: true, name: "state-low-dark")
        // Today's reading hasn't arrived: the latest day, labeled with its name.
        try render(today(land, facts: facts(fallback: true), trend: Array(trend().dropLast())), pose: land, dark: false, name: "state-fallback-land")
        // Nothing at all yet.
        var empty = facts(score: nil, average: nil)
        empty.sleepHours = nil; empty.hrv = nil; empty.rhr = nil; empty.strain = nil; empty.stepsToday = nil
        empty.stepsYesterday = nil; empty.yesterdayWorkouts = nil; empty.hardest = .unknown
        try render(today(land, facts: empty, workouts: [], trend: []), pose: land, dark: false, name: "state-empty-land")
    }

    func testRenderUntouchedScreenStillHolds() throws {
        _ = try outputDirectory()
        let pose = land
        let view = CoachView()
            .environment(\.horizontalSizeClass, .regular)
            .environment(\.foldGeometry, FoldGeometry(width: 867, hinge: 455 ... 495, height: 670))
        try render(view, pose: pose, dark: false, name: "coach-land")
        try render(view, pose: pose, dark: true, name: "coach-land-dark")
        // A screen still on the old primitives: grouped cards and the shared chart.
        let series = trend()
        let legacy = ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                LedgerHeader(title: "Recovery", subtitle: "30 days")
                LedgerGroup {
                    MetricChart(title: "Recovery", unit: "%", accent: Theme.Palette.recovery, points: series, height: 180)
                        .glassCard()
                    LedgerRule()
                    MetricChart(title: "Strain", unit: "", accent: Theme.Palette.strain, points: series, style: .bars, precision: 1)
                        .glassCard()
                }
            }
            .padding(.horizontal, 32)
        }
        .background(Theme.Palette.canvas)
        try render(legacy, pose: pose, dark: false, name: "legacy-charts-land")
    }
}
