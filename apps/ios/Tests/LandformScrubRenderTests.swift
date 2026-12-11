import SwiftUI
import UIKit
import XCTest
@testable import Coach

/// Renders the ground with the scrub held on a day (no finger), on Today, the
/// Activity log and Metric history, light and dark. Skipped unless
/// `COACH_SHOT_DIR` is set (pass it as `TEST_RUNNER_COACH_SHOT_DIR` to
/// `xcodebuild test`), so it never runs in CI. Synthetic values only.
@MainActor
final class LandformScrubRenderTests: XCTestCase {
    private let en = Locale(identifier: "en_US")

    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .current
        return c
    }

    /// Monday, December 7, noon.
    private var now: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 12))! }
    private var today: CalendarDay { CalendarDay(key: ActivityFixtures.today)! }

    // MARK: Poses

    private struct Pose {
        var name: String
        var window: CGSize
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

    // MARK: Fixtures

    private func trend() -> [TrendPoint] {
        (0..<30).map { i -> TrendPoint in
            let drift = 60 + 9 * sin(Double(i) / 5)
            let swing: Double = i % 2 == 0 ? 15 : -15
            let value = min(98, max(8, drift + swing + Double((i * 7) % 5) - 2))
            let date = calendar.date(byAdding: .day, value: i - 29, to: now)!
            return TrendPoint(date: ChartDate.key(date), raw: i == 29 ? 52 : value, ma7: nil, ma30: nil)
        }
    }

    private func facts() -> TodayFacts {
        func day(_ key: String) -> Date { ChartDate.parse(key)! }
        return TodayFacts(
            score: 52, scoreDate: day("2026-12-07"), isFallback: false,
            recoveryAverage: 61, sleepHours: 6.1, sleepNeedHours: 8.4,
            hrv: 41, hrvChange: -1, hrvAverage: 43, rhr: 58, rhrChange: 1, rhrAverage: 59,
            strain: 17.2, strainDay: day("2026-12-06"), hardest: .since(day("2026-03-09")), hasBrief: true,
            stepsToday: 812, stepsYesterday: 6240,
            yesterdayWorkouts: [.init(sport: "running", distanceM: 6_840, durationSec: 3000)],
            yesterday: day("2026-12-06"))
    }

    private func todayView(_ pose: Pose, unit: Int?) -> some View {
        let calendar = self.calendar, now = self.now, trend = self.trend(), facts = self.facts()
        return GeometryReader { viewport in
            let pane = PaneGeometry.resolve(size: viewport.size, hinge: pose.hinge, band: pose.band, isRegular: pose.regular)
            TodayScreen(
                facts: facts, trend: trend, workouts: [], analysisTitle: nil, now: now, pane: pane,
                interactive: false, context: TodayCopyContext(locale: Locale(identifier: "en_US"), calendar: calendar),
                scrubUnit: unit)
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .environment(\.horizontalSizeClass, pose.regular ? .regular : .compact)
        .background(Theme.Palette.canvas)
    }

    private struct LensHost<Content: View>: View {
        @State var lens: ActivityLens
        let content: (Binding<ActivityLens>) -> Content
        var body: some View { content($lens) }
    }

    private struct WindowHost<Content: View>: View {
        @State var window: MetricWindow
        let content: (Binding<MetricWindow>) -> Content
        var body: some View { content($window) }
    }

    private func logView(_ pose: Pose, unit: Int?) -> some View {
        let payload = ActivityFixtures.payload()
        let model = ActivityLogBuilder.build(
            weeks: payload.weeks, runDistanceByWeek: payload.runDistanceByWeek, records: payload.records, year: payload.year,
            today: payload.today, lens: .all, context: .init(units: ActivityFixtures.units, locale: en))
        return GeometryReader { viewport in
            let pane = PaneGeometry.resolve(size: viewport.size, hinge: pose.hinge, band: pose.band, isRegular: pose.regular)
            LensHost(lens: .all) { ActivityScreen(model: model, lens: $0, pane: pane, interactive: false, scrubUnit: unit) }
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .environment(\.horizontalSizeClass, pose.regular ? .regular : .compact)
        .background(Theme.Palette.canvas)
    }

    private func metricView(_ pose: Pose, window: MetricWindow, unit: Int?) -> some View {
        let days = window.days
        let series = MetricSeries(points: ActivityFixtures.recoveryPoints(days: days, today: today), unit: "%")
        let model = MetricHistoryBuilder.build(kind: .recovery, window: window, series: series, related: [], today: today, locale: en)!
        return GeometryReader { viewport in
            let pane = PaneGeometry.resolve(size: viewport.size, hinge: pose.hinge, band: pose.band, isRegular: pose.regular)
            WindowHost(window: window) {
                MetricHistoryScreen(kind: .recovery, model: model, window: $0, pane: pane, interactive: false, scrubUnit: unit)
            }
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .environment(\.horizontalSizeClass, pose.regular ? .regular : .compact)
        .background(Theme.Palette.canvas)
    }

    // MARK: Rendering

    private func render<V: View>(_ view: V, pose: Pose, dark: Bool, name: String) throws {
        let directory = try outputDirectory()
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
        // The ground draws in over 0.9 s and the readout fades in over 0.15 s.
        RunLoop.main.run(until: Date().addingTimeInterval(1.6))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let image = UIGraphicsImageRenderer(size: pose.window, format: format).image { _ in
            host.view.drawHierarchy(in: CGRect(origin: .zero, size: pose.window), afterScreenUpdates: true)
        }
        try XCTUnwrap(image.pngData()).write(to: directory.appendingPathComponent("\(name).png"))
        window.isHidden = true
    }

    private func renderBoth<V: View>(_ view: V, pose: Pose, name: String) throws {
        try render(view, pose: pose, dark: false, name: name)
        try render(view, pose: pose, dark: true, name: "\(name)-dark")
    }

    func testRenderTodayScrubbed() throws {
        _ = try outputDirectory()
        try renderBoth(todayView(land, unit: 21), pose: land, name: "scrub-today-land")
        try renderBoth(todayView(land, unit: 1), pose: land, name: "scrub-today-land-start")
        try renderBoth(todayView(land, unit: 28), pose: land, name: "scrub-today-land-end")
        try renderBoth(todayView(outer, unit: 21), pose: outer, name: "scrub-today-outer")
        try renderBoth(todayView(port, unit: 21), pose: port, name: "scrub-today-port")
        // Not scrubbed: the ground as it was.
        try renderBoth(todayView(land, unit: nil), pose: land, name: "scrub-today-land-rest")
    }

    func testRenderActivityLogScrubbed() throws {
        _ = try outputDirectory()
        try renderBoth(logView(land, unit: 7), pose: land, name: "scrub-log-land")
        try renderBoth(logView(outer, unit: 7), pose: outer, name: "scrub-log-outer")
        try renderBoth(logView(port, unit: 9), pose: port, name: "scrub-log-port")
    }

    func testRenderMetricHistoryScrubbed() throws {
        _ = try outputDirectory()
        try renderBoth(metricView(land, window: .d30, unit: 14), pose: land, name: "scrub-metric-30-land")
        try renderBoth(metricView(land, window: .d90, unit: 60), pose: land, name: "scrub-metric-90-land")
    }

    // MARK: Mounting (runs everywhere)

    /// A scrubbable ground hangs its recognizer on the window while it is
    /// there and takes it off when it goes; a frozen one hangs none.
    func testGroundInstallsAndRemovesItsRecognizer() throws {
        let pane = PaneGeometry.resolve(size: land.window, hinge: land.hinge, band: nil, isRegular: true)
        let samples = TodayLandform.samples(trend: trend(), now: now, calendar: calendar)
        let layout = LandformShape.Layout.pane(pane, frame: CGSize(width: pane.bleedTrailing, height: land.window.height))
        let shape = LandformShape.make(samples: samples, days: 30, average: 61, layout: layout)
        let readings = TodayLandform.readings(trend: trend(), now: now, calendar: calendar, locale: en)

        func mount(_ scrub: Landform.Scrub?) -> (UIWindow, UIHostingController<AnyView>) {
            let host = UIHostingController(rootView: AnyView(
                Landform(shape: shape, fill: .moderate, averageLabel: nil, startLabel: nil, endLabel: nil,
                         leadingEdge: 32, trailingEdge: 431, scrub: scrub).background(Theme.Palette.canvas)))
            let window = UIWindow(frame: CGRect(origin: .zero, size: land.window))
            window.rootViewController = host
            window.makeKeyAndVisible()
            host.view.layoutIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            return (window, host)
        }
        func count(_ window: UIWindow) -> Int {
            (window.gestureRecognizers ?? []).filter { $0 is LandformScrubRecognizer }.count
        }

        let (live, liveHost) = mount(.init(readings: readings))
        XCTAssertEqual(count(live), 1)
        liveHost.rootView = AnyView(Color.clear)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertEqual(count(live), 0, "gone with the ground")
        live.isHidden = true

        let (frozen, _) = mount(.init(readings: readings, frozenUnit: 5))
        XCTAssertEqual(count(frozen), 0)
        frozen.isHidden = true

        let (plain, _) = mount(nil)
        XCTAssertEqual(count(plain), 0)
        plain.isHidden = true
    }

    /// On a pushed page the back swipe waits for the scrub to fail, so a
    /// sideways drag on the ground reads it instead of leaving; on a root page
    /// there is no back to hold.
    func testBackSwipeWaitsForTheScrubOnAPushedPage() throws {
        let pane = PaneGeometry.resolve(size: land.window, hinge: land.hinge, band: nil, isRegular: true)
        let samples = TodayLandform.samples(trend: trend(), now: now, calendar: calendar)
        let layout = LandformShape.Layout.pane(pane, frame: CGSize(width: pane.bleedTrailing, height: land.window.height))
        let shape = LandformShape.make(samples: samples, days: 30, average: 61, layout: layout)
        let readings = TodayLandform.readings(trend: trend(), now: now, calendar: calendar, locale: en)
        let ground = UIHostingController(rootView: AnyView(
            Landform(shape: shape, fill: .moderate, averageLabel: nil, startLabel: nil, endLabel: nil,
                     leadingEdge: 32, trailingEdge: 431, scrub: .init(readings: readings))))

        let navigation = UINavigationController(rootViewController: UIViewController())
        let window = UIWindow(frame: CGRect(origin: .zero, size: land.window))
        window.rootViewController = navigation
        window.makeKeyAndVisible()
        navigation.pushViewController(ground, animated: false)
        ground.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        defer { window.isHidden = true }

        let scrub = try XCTUnwrap((window.gestureRecognizers ?? []).compactMap { $0 as? LandformScrubRecognizer }.first)
        let pop = try XCTUnwrap(navigation.interactivePopGestureRecognizer)
        XCTAssertTrue(scrub.shouldBeRequiredToFail(by: pop), "edge back swipe waits")
        if #available(iOS 26.0, *), let content = navigation.interactiveContentPopGestureRecognizer {
            XCTAssertTrue(scrub.shouldBeRequiredToFail(by: content), "content back swipe waits")
        }
        XCTAssertFalse(scrub.shouldBeRequiredToFail(by: UIPanGestureRecognizer()), "other pans don't")

        navigation.setViewControllers([ground], animated: false)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        let rootScrub = try XCTUnwrap((window.gestureRecognizers ?? []).compactMap { $0 as? LandformScrubRecognizer }.first)
        XCTAssertFalse(rootScrub.shouldBeRequiredToFail(by: pop), "nothing to go back to")
    }
}
