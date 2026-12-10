import SwiftUI
import UIKit
import XCTest
@testable import Coach

/// Renders the Activity screens in every pose, light and dark, from synthetic
/// fixtures, so they can be compared with the design mockups. Skipped unless
/// `COACH_SHOT_DIR` is set (pass it as `TEST_RUNNER_COACH_SHOT_DIR` to
/// `xcodebuild test`), so it never runs in CI.
@MainActor
final class ActivityRenderTests: XCTestCase {
    private let en = Locale(identifier: "en_US")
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
        guard let path = ProcessInfo.processInfo.environment["COACH_SHOT_DIR"] else {
            throw XCTSkip("COACH_SHOT_DIR not set")
        }
        let url = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    // MARK: Screens

    /// Holds the lens a screen binds to.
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

    private func log(_ pose: Pose, lens: ActivityLens = .all, payload: ActivityPayload = ActivityFixtures.payload()) -> some View {
        let model = ActivityLogBuilder.build(
            weeks: payload.weeks, runDistanceByWeek: payload.runDistanceByWeek, stepsByWeek: payload.stepsByWeek,
            records: payload.records, year: payload.year, today: payload.today, lens: lens, context: .init(units: ActivityFixtures.units, locale: en))
        let locale = en
        return GeometryReader { viewport in
            let pane = PaneGeometry.resolve(size: viewport.size, hinge: pose.hinge, band: pose.band, isRegular: pose.regular)
            LensHost(lens: lens) { selection in
                ActivityScreen(model: model, lens: selection, pane: pane, interactive: false, modelFor: { other in
                    ActivityLogBuilder.build(
                        weeks: payload.weeks, runDistanceByWeek: payload.runDistanceByWeek, stepsByWeek: payload.stepsByWeek,
                        records: payload.records, year: payload.year, today: payload.today, lens: other,
                        context: .init(units: ActivityFixtures.units, locale: locale))
                })
            }
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .environment(\.horizontalSizeClass, pose.regular ? .regular : .compact)
        .background(Theme.Palette.canvas)
    }

    private func run(_ pose: Pose, route: Bool = true, onLand: Bool = false, garmin: Bool = true, longest: Bool = false,
                     map: Bool = false, sport: String = "running", units: ActivityUnits = ActivityFixtures.units) throws -> some View {
        let workout = try ActivityFixtures.workout(
            route: route, onLand: onLand, garmin: garmin, sport: sport, id: longest ? "run-long" : "run-a",
            distanceM: sport == "running" ? (longest ? 10_940 : 8_369) : nil)
        let payload = ActivityFixtures.payload()
        let model = RunDetailBuilder.build(workout, context: .init(
            units: units, locale: en, records: payload.records, today: today, weeks: payload.weeks,
            runDistanceByWeek: payload.runDistanceByWeek, dayStrain: 17.6))
        return GeometryReader { viewport in
            let pane = PaneGeometry.resolve(size: viewport.size, hinge: pose.hinge, band: pose.band, isRegular: pose.regular)
            RunDetailScreen(model: model, pane: pane, usesMap: map)
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .environment(\.horizontalSizeClass, pose.regular ? .regular : .compact)
        .background(Theme.Palette.canvas)
    }

    private func metric(_ pose: Pose, kind: MetricKind = .recovery, window: MetricWindow) -> some View {
        let days = window.days
        let series = MetricSeries(points: ActivityFixtures.recoveryPoints(days: days, today: today), unit: "%")
        func vital(_ label: String, base: Double, unit: String) -> MetricHistoryBuilder.Related {
            let points = (0..<days).map { MetricPoint(day: today.adding(days: -(days - 1 - $0)), value: base + Double($0 % 7)) }
            return .init(label: label, series: MetricSeries(points: points, unit: unit))
        }
        let model = MetricHistoryBuilder.build(
            kind: kind, window: window, series: series,
            related: [vital("Heart rate variability", base: 48, unit: "ms"), vital("Resting heart rate", base: 55, unit: "bpm")],
            today: today, locale: en)!
        return GeometryReader { viewport in
            let pane = PaneGeometry.resolve(size: viewport.size, hinge: pose.hinge, band: pose.band, isRegular: pose.regular)
            WindowHost(window: window) { MetricHistoryScreen(kind: kind, model: model, window: $0, pane: pane, interactive: false) }
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .environment(\.horizontalSizeClass, pose.regular ? .regular : .compact)
        .background(Theme.Palette.canvas)
    }

    private func year(_ pose: Pose) -> some View {
        let payload = ActivityFixtures.payload()
        let first = CalendarDay(key: "2025-12-29")!
        let weeks = (0..<50).map { i -> ActivityPayload.Week in
            let start = first.adding(days: 7 * i)
            let count = max(0, 3 + Int((3 * sin(Double(i) / 3.1)).rounded()) + (i % 4 == 0 ? 1 : 0))
            return ActivityPayload.Week(start: start.key, end: start.adding(days: 6).key, isCurrent: i == 49, sessions: [],
                                        totals: .init(sessions: count, durationSec: 0, runDistanceM: 0),
                                        recoveryAvg: 58 + 14 * sin(Double(i) / 5.3))
        }.reversed() as [ActivityPayload.Week]
        let stats = (try? JSONDecoder().decode(
            [StatsPayload.Record].self,
            from: Data(#"[{"key":"highest_strain","label":"Highest strain","value_display":"19.8","meta":"Saturday, March 14"}]"#.utf8))) ?? []
        let model = YearBuilder.build(year: payload.year, records: payload.records, weeks: weeks, statsRecords: stats,
                                      units: ActivityFixtures.units, today: today, locale: en)
        return GeometryReader { viewport in
            let pane = PaneGeometry.resolve(size: viewport.size, hinge: pose.hinge, band: pose.band, isRegular: pose.regular)
            YearScreen(model: model, pane: pane)
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .environment(\.horizontalSizeClass, pose.regular ? .regular : .compact)
        .background(Theme.Palette.canvas)
    }

    // MARK: Rendering

    private func render<V: View>(_ view: V, pose: Pose, dark: Bool, scrollTo offset: CGFloat? = nil, settle: TimeInterval = 1.4,
                                 name: String) throws {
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
        RunLoop.main.run(until: Date().addingTimeInterval(settle))
        if let offset, let scroll = firstScrollView(in: host.view) {
            scroll.setContentOffset(CGPoint(x: 0, y: offset), animated: false)
            RunLoop.main.run(until: Date().addingTimeInterval(0.4))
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

    /// Hosts `view` in a window of the pose's size and returns the outermost
    /// scroll view, laid out, whatever its content height.
    private func hostedScrollView<V: View>(_ view: V, pose: Pose) -> (UIWindow, UIScrollView?) {
        let host = UIHostingController(rootView: view
            .safeAreaInset(edge: .trailing, spacing: 0) { Color.clear.frame(width: pose.insets.right) }
            .safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: pose.insets.bottom) }
            .ignoresSafeArea())
        let window = UIWindow(frame: CGRect(origin: .zero, size: pose.window))
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(1.0))
        func find(_ v: UIView) -> UIScrollView? {
            if let s = v as? UIScrollView { return s }
            for sub in v.subviews { if let f = find(sub) { return f } }
            return nil
        }
        return (window, find(host.view))
    }

    private func allScrollViews(in view: UIView) -> [UIScrollView] {
        ((view as? UIScrollView).map { [$0] } ?? []) + view.subviews.flatMap { allScrollViews(in: $0) }
    }

    /// The folded Log is a row of pages, one per lens, turned by a sideways-only
    /// pan rather than a scroll view (a scroll view let the page drift up, down
    /// and diagonally). Each page's rows window scrolls on its own: the week's
    /// rows and the earlier weeks stay reachable. Not a render: it runs without
    /// COACH_SHOT_DIR.
    func testFoldedLogPagesByLensAndItsRowsScroll() throws {
        let host = UIHostingController(rootView: log(outer)
            .safeAreaInset(edge: .trailing, spacing: 0) { Color.clear.frame(width: outer.insets.right) }
            .ignoresSafeArea())
        let window = UIWindow(frame: CGRect(origin: .zero, size: outer.window))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(1.2))
        let scrolls = allScrollViews(in: host.view)
        XCTAssertNil(scrolls.first { $0.contentSize.width > $0.bounds.width + 1 },
                     "Nothing on the folded Log scrolls sideways; pages turn only by the pager's pan")
        // One page per lens, side by side: each has its own rows window.
        let pageEdges = Set(scrolls.map { Int(($0.superview?.convert($0.frame, to: nil).minX ?? 0) / outer.window.width) })
        XCTAssertEqual(pageEdges.count, ActivityLens.allCases.count, "The folded Log pages sideways, one page per lens")
        let rows = try XCTUnwrap(scrolls.first { $0.contentSize.height > $0.bounds.height + 100 && $0.contentSize.width <= $0.bounds.width + 1 },
                                 "The rows window scrolls vertically")
        // The rows rest in a window above the ground, but the scroll view
        // itself spans the ground too: a drag that starts on the chart
        // scrolls the page, and the ground sinks out of its way.
        XCTAssertGreaterThan(rows.bounds.height, outer.window.height - 250,
                             "the scroll view reaches down over the ground, so a drag there scrolls the log")
    }

    /// Landscape pins the left page (hero and landform) and scrolls only the
    /// right page, from the fold band to the rail, through one continuous log.
    /// Not a render: it runs without COACH_SHOT_DIR.
    func testLandscapeLogScrollsOnlyTheRightPage() throws {
        let (window, scroll) = hostedScrollView(log(land), pose: land)
        defer { window.isHidden = true }
        let s = try XCTUnwrap(scroll, "The landscape Log has a scroll view")
        let frame = try XCTUnwrap(s.superview).convert(s.frame, to: nil)
        XCTAssertEqual(frame.minX, 495, accuracy: 1, "The right page scrolls from the fold band")
        XCTAssertEqual(frame.maxX - s.verticalScrollIndicatorInsets.right, 867, accuracy: 1.5,
                       "The scroll indicator hugs the rail instead of sitting under it")
        XCTAssertGreaterThan(s.contentSize.height, s.bounds.height,
                             "Earlier weeks follow the hero week in the same scroll")
    }

    private func firstScrollView(in view: UIView) -> UIScrollView? {
        if let scroll = view as? UIScrollView, scroll.contentSize.height > scroll.bounds.height { return scroll }
        for sub in view.subviews { if let found = firstScrollView(in: sub) { return found } }
        return nil
    }

    // MARK: Tests

    func testRenderLog() throws {
        _ = try outputDirectory()
        for pose in [land, port, outer] {
            for dark in [false, true] {
                try render(log(pose), pose: pose, dark: dark, name: "log-\(pose.name)\(dark ? "-dark" : "")")
            }
        }
        try render(log(land, lens: .runs), pose: land, dark: false, name: "log-runs-land")
        try render(log(outer), pose: outer, dark: false, scrollTo: 520, name: "log-outer-scrolled")
        // The right page scrolls on its own; the hero and landform stay put.
        try render(log(land), pose: land, dark: false, scrollTo: 220, name: "history-land")
        try render(log(outer), pose: outer, dark: false, scrollTo: 1100, name: "history-outer")
        // The current week has runs: the hero is this week.
        var busy = ActivityFixtures.payload()
        let thisWeek = ActivityPayload.Week(
            start: "2026-12-07", end: "2026-12-13", isCurrent: true,
            sessions: [ActivityFixtures.session("run-now", "2026-12-07", "running", seconds: 2700, meters: 6000, strain: 11.4)],
            totals: .init(sessions: 1, durationSec: 2700, runDistanceM: 6000))
        busy = ActivityPayload(today: busy.today, weeks: [thisWeek] + busy.weeks.dropFirst(), runDistanceByWeek: busy.runDistanceByWeek,
                               records: busy.records, year: busy.year, nextBefore: busy.nextBefore)
        try render(log(land, payload: busy), pose: land, dark: false, name: "log-thisweek-land")
        try render(log(port, payload: busy), pose: port, dark: false, name: "log-thisweek-port")
        try render(log(outer, payload: busy), pose: outer, dark: false, name: "log-thisweek-outer")
        try render(log(land, lens: .runs), pose: land, dark: true, name: "log-runs-land-dark")
        try render(log(outer, lens: .runs), pose: outer, dark: false, name: "log-runs-outer")
        try render(log(port, lens: .runs), pose: port, dark: false, name: "log-runs-port")
        try render(log(land, lens: .steps), pose: land, dark: false, name: "log-steps-land")
    }

    /// The folded log's lens pages: All and Runs in both appearances, a page
    /// with no ground, and the rows window scrolled.
    func testRenderFoldedPages() throws {
        _ = try outputDirectory()
        for dark in [false, true] {
            let d = dark ? "-dark" : ""
            try render(log(outer), pose: outer, dark: dark, name: "log-folded-all\(d)")
            try render(log(outer, lens: .runs), pose: outer, dark: dark, name: "log-folded-runs\(d)")
        }
        try render(log(outer, lens: .steps), pose: outer, dark: false, name: "log-folded-steps")
        try render(log(outer, lens: .other), pose: outer, dark: false, name: "log-folded-other")
        try render(log(outer), pose: outer, dark: false, scrollTo: 260, name: "log-folded-all-scrolled")
        try render(log(outer), pose: outer, dark: true, scrollTo: 260, name: "log-folded-all-scrolled-dark")
    }

    func testRenderRun() throws {
        _ = try outputDirectory()
        for pose in [land, port, outer] {
            for dark in [false, true] {
                let suffix = "\(pose.name)\(dark ? "-dark" : "")"
                // A route on the plain plate (the open-ocean loop).
                try render(try run(pose), pose: pose, dark: dark, name: "run-\(suffix)")
                try render(try run(pose, longest: true), pose: pose, dark: dark, name: "longest-\(suffix)")
                // No route: Garmin's heart-rate curve is the ground.
                try render(try run(pose, route: false), pose: pose, dark: dark, name: "run-noroute-\(suffix)")
                // Whoop only: no series, so the sport's 12 weeks are the ground.
                try render(try run(pose, route: false, garmin: false), pose: pose, dark: dark, name: "run-whoop-\(suffix)")
                try render(try run(pose, route: false, garmin: false, sport: "soccer"), pose: pose, dark: dark,
                           name: "run-soccer-\(suffix)")
            }
        }
        try render(try run(outer), pose: outer, dark: false, scrollTo: 520, name: "run-outer-scrolled")
        try render(try run(outer, route: false), pose: outer, dark: false, scrollTo: 520, name: "run-noroute-outer-scrolled")
        try render(try run(land, units: ActivityFixtures.kmUnits), pose: land, dark: false, name: "run-km-land")
    }

    /// With the real map underneath, on a made-up loop over land (tiles need the network).
    func testRenderRunOnMap() throws {
        _ = try outputDirectory()
        for pose in [land, port, outer] {
            for dark in [false, true] {
                try render(try run(pose, onLand: true, map: true), pose: pose, dark: dark, settle: 5,
                           name: "run-map-\(pose.name)\(dark ? "-dark" : "")")
            }
        }
        try render(try run(land, onLand: true, longest: true, map: true), pose: land, dark: false, settle: 5,
                   name: "longest-map-land")
    }

    func testRenderMetricAndYear() throws {
        _ = try outputDirectory()
        for dark in [false, true] {
            let d = dark ? "-dark" : ""
            for pose in [land, port, outer] {
                try render(metric(pose, window: .d30), pose: pose, dark: dark, name: "recovery-30-\(pose.name)\(d)")
                try render(metric(pose, window: .d90), pose: pose, dark: dark, name: "recovery-90-\(pose.name)\(d)")
                try render(year(pose), pose: pose, dark: dark, name: "year-\(pose.name)\(d)")
            }
        }
        try render(year(outer), pose: outer, dark: false, scrollTo: 520, name: "year-outer-scrolled")
        try render(metric(outer, window: .d30), pose: outer, dark: false, scrollTo: 520, name: "recovery-30-outer-scrolled")
    }
}
