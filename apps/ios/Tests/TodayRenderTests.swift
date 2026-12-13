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

    /// 30 recovery readings ending today, as a real month looks: a slow drift
    /// under swings of ±15 that flip sign almost every day. A landform that
    /// plots the readings instead of a trend comes out as a comb.
    private func trend(ending last: Double = 52) -> [TrendPoint] {
        var values = (0..<30).map { i -> Double in
            let drift = 60 + 9 * sin(Double(i) / 5)
            let swing: Double = i % 2 == 0 ? 15 : -15
            let jitter = Double((i * 7) % 5) - 2
            return min(98, max(8, drift + swing + jitter))
        }
        values[29] = last
        return values.enumerated().map { index, value in
            let date = calendar.date(byAdding: .day, value: index - 29, to: now)!
            return TrendPoint(date: ChartDate.key(date), raw: value, ma7: nil, ma30: nil)
        }
    }

    private func facts(score: Double? = 52, average: Double? = 61, fallback: Bool = false) -> TodayFacts {
        TodayFacts(
            score: score, scoreDate: fallback ? day("2026-12-06") : day("2026-12-07"), isFallback: fallback,
            recoveryAverage: average, sleepHours: 6.1, sleepNeedHours: 8.4,
            hrv: 41, hrvChange: -1, hrvAverage: 43, rhr: 58, rhrChange: 1, rhrAverage: 59,
            strain: 17.2, strainDay: day("2026-12-06"), hardest: .since(day("2026-03-09")), hasBrief: true,
            stepsToday: 812, stepsYesterday: 6240,
            yesterdayWorkouts: [.init(sport: "soccer", distanceM: nil, durationSec: 3600),
                                .init(sport: "running", distanceM: 6_840, durationSec: 3000)],
            yesterday: day("2026-12-06"))
    }

    /// A synthetic Fuel day: 1,550 of 1,940 eaten.
    private func fuelDay() throws -> FuelDay {
        let json = #"""
        {"date":"2026-12-07","profile":null,
         "target":{"kcal":1940,"base_kcal":1940,"workout_kcal":0,"workouts":[],"protein_g":130,"carbs_g":240,"fat_g":65},
         "totals":{"kcal":1550,"protein_g":90,"carbs_g":170,"fat_g":50},
         "meals":[{"meal":"lunch","kcal":1550,"protein_g":90,"carbs_g":170,"fat_g":50,"first_eaten_at":null,"place":null,"entries":[]}],
         "history":[]}
        """#
        return try JSONDecoder().decode(FuelDay.self, from: Data(json.utf8))
    }

    private var threeWorkouts: [StrainPayload.TodayWorkout] {
        todaysWorkouts + [.fixture(id: "w3", sport: "cycling", durationSec: 3600, distanceM: 20_000, avgHr: 130, strain: 8.2)]
    }

    private let phone = Pose(name: "phone", window: CGSize(width: 402, height: 812), insets: .zero,
                             hinge: nil, band: nil, regular: false)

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
                       trend: [TrendPoint]? = nil, loading: Bool = false, fuel: FuelDay? = nil,
                       bottomBar: CGFloat = 0, textSize: DynamicTypeSize? = nil, range: TodayRangeData? = nil,
                       scrubUnit: Int? = nil) -> some View {
        let trend = trend ?? self.trend()
        let calendar = self.calendar
        let now = self.now
        return GeometryReader { viewport in
            let resolved = PaneGeometry.resolve(size: viewport.size, hinge: pose.hinge, band: pose.band, isRegular: pose.regular)
            let pane: PaneGeometry = { var pane = resolved; pane.bottomBar = bottomBar; return pane }()
            TodayScreen(
                facts: facts, trend: trend, workouts: workouts,
                analysisTitle: "Last analysis, Dec 3", analysisShortTitle: "Last analysis", loading: loading, now: now, pane: pane,
                context: TodayCopyContext(locale: Locale(identifier: "en_US"), calendar: calendar),
                scrubUnit: scrubUnit, fuel: fuel, range: range)
                .environment(\.dynamicTypeSize, textSize ?? .large)
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .environment(\.horizontalSizeClass, pose.regular ? .regular : .compact)
        .background(Theme.Palette.canvas)
    }


    /// Renders `view` in the pose's window. `scrollTo` scrolls the first
    /// scroll view that can move, clamped to its end; `write: false` keeps the
    /// image in memory (for measuring) so it needs no output directory.
    @discardableResult
    private func render<V: View>(_ view: V, pose: Pose, dark: Bool, scrollTo offset: CGFloat? = nil,
                                 name: String, write: Bool = true, settle: TimeInterval = 1.4) throws -> UIImage {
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
        RunLoop.main.run(until: Date().addingTimeInterval(settle))
        if let offset, let scroll = firstScrollView(in: host.view) {
            let end = max(0, scroll.contentSize.height - scroll.bounds.height)
            scroll.setContentOffset(CGPoint(x: 0, y: min(offset, end)), animated: false)
            RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let image = UIGraphicsImageRenderer(size: pose.window, format: format).image { _ in
            host.view.drawHierarchy(in: CGRect(origin: .zero, size: pose.window), afterScreenUpdates: true)
        }
        if write {
            let data = try XCTUnwrap(image.pngData())
            try data.write(to: outputDirectory().appendingPathComponent("\(name).png"))
        }
        window.isHidden = true
        return image
    }

    /// The vertical extent, in points, of the ink-dark pixels inside `rect`
    /// (the hero digits, which nothing else shares a rect with).
    private func inkExtent(of image: UIImage, in rect: CGRect) throws -> ClosedRange<CGFloat> {
        let cg = try XCTUnwrap(image.cgImage)
        let scale = image.scale
        let crop = try XCTUnwrap(cg.cropping(to: CGRect(x: rect.minX * scale, y: rect.minY * scale,
                                                        width: rect.width * scale, height: rect.height * scale)))
        let width = crop.width, height = crop.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let context = try XCTUnwrap(CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8,
                                              bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(crop, in: CGRect(x: 0, y: 0, width: width, height: height))
        var first = height, last = -1
        for y in 0..<height {
            for x in 0..<width {
                let i = (y * width + x) * 4
                if pixels[i] < 90, pixels[i + 1] < 90, pixels[i + 2] < 90 { first = min(first, y); last = max(last, y); break }
            }
        }
        XCTAssertGreaterThanOrEqual(last, 0, "no ink in \(rect)")
        return (rect.minY + CGFloat(first) / scale) ... (rect.minY + CGFloat(last + 1) / scale)
    }

    private func firstScrollView(in view: UIView) -> UIScrollView? {
        if let scroll = view as? UIScrollView, scroll.contentSize.height > scroll.bounds.height { return scroll }
        for sub in view.subviews { if let found = firstScrollView(in: sub) { return found } }
        return nil
    }

    // MARK: Tests

    /// The hero figure is set at its spec size and never scaled to fit: the
    /// digits of a rounded face are 0.725 em tall, so 140 pt is about 101 pt
    /// of ink (it was 84 when `minimumScaleFactor` shrank them to fit a one-em frame).
    func testHeroDigitsRenderAtTheirFullSize() throws {
        let cases: [(Pose, CGFloat, CGRect)] = [
            (land, 140, CGRect(x: 24, y: 110, width: 300, height: 175)),
            (port, 168, CGRect(x: 24, y: 160, width: 280, height: 250)),
            (outer, 108, CGRect(x: 24, y: 95, width: 230, height: 110)),
        ]
        for (pose, size, rect) in cases {
            let image = try render(today(pose, facts: facts()), pose: pose, dark: false, name: "hero-\(pose.name)",
                                   write: false, settle: 0.4)
            let extent = try inkExtent(of: image, in: rect)
            let height = extent.upperBound - extent.lowerBound
            XCTAssertEqual(height, size * 0.725, accuracy: size * 0.03, "\(pose.name): digits are \(height) pt tall at \(size) pt")
        }
    }

    func testRenderPoses() throws {
        _ = try outputDirectory()
        for pose in [land, port, outer] {
            for dark in [false, true] {
                try render(today(pose, facts: facts()), pose: pose, dark: dark,
                           name: "today-\(pose.name)\(dark ? "-dark" : "")")
            }
        }
        try render(today(outer, facts: facts(), workouts: []), pose: outer, dark: false, scrollTo: 90, name: "today-outer-scrolled")
        try render(today(outer, facts: facts(), workouts: todaysWorkouts), pose: outer, dark: false,
                   scrollTo: 12, name: "today-outer-scrolling")
        try render(today(outer, facts: facts(), workouts: todaysWorkouts), pose: outer, dark: false,
                   scrollTo: .infinity, name: "today-outer-scrolled-workouts")
        try render(today(land, facts: facts(), workouts: todaysWorkouts), pose: land, dark: false,
                   name: "today-land-workouts")
        try render(today(land, facts: facts(), workouts: todaysWorkouts), pose: land, dark: true,
                   name: "today-land-workouts-dark")
        try render(today(port, facts: facts(), workouts: todaysWorkouts), pose: port, dark: false,
                   name: "today-port-workouts")
    }

    /// The folded page that fits one screen, on the cover display and an iPhone.
    func testRenderOneScreen() throws {
        _ = try outputDirectory()
        let fuel = try fuelDay()
        for dark in [false, true] {
            let suffix = dark ? "-dark" : ""
            try render(today(outer, facts: facts(), workouts: [], fuel: fuel), pose: outer, dark: dark,
                       name: "onescreen-outer\(suffix)")
            try render(today(outer, facts: facts(), workouts: Array(todaysWorkouts.prefix(1)), fuel: fuel), pose: outer, dark: dark,
                       name: "onescreen-outer-1workout\(suffix)")
            try render(today(outer, facts: facts(), workouts: todaysWorkouts, fuel: fuel), pose: outer, dark: dark,
                       name: "onescreen-outer-2workouts\(suffix)")
            try render(today(phone, facts: facts(), workouts: [], fuel: fuel, bottomBar: 83), pose: phone, dark: dark,
                       name: "onescreen-phone\(suffix)")
            try render(today(phone, facts: facts(), workouts: todaysWorkouts, fuel: fuel, bottomBar: 83), pose: phone, dark: dark,
                       name: "onescreen-phone-2workouts\(suffix)")
        }
        try render(today(phone, facts: facts(), workouts: threeWorkouts, fuel: fuel, bottomBar: 83), pose: phone, dark: false,
                   name: "onescreen-phone-3workouts")
        try render(today(outer, facts: facts(), workouts: threeWorkouts, fuel: fuel), pose: outer, dark: false,
                   name: "onescreen-outer-3workouts")
        try render(today(outer, facts: facts(), workouts: threeWorkouts, fuel: fuel), pose: outer, dark: true,
                   name: "onescreen-outer-3workouts-dark")
        try render(today(outer, facts: facts(), workouts: nil), pose: outer, dark: false, name: "onescreen-outer-nofuel")
        try render(today(outer, facts: facts(fallback: true), workouts: [], fuel: fuel), pose: outer, dark: false,
                   name: "onescreen-outer-fallback")
        try render(today(outer, facts: TodayFacts(), workouts: nil, trend: [], loading: true), pose: outer, dark: false,
                   name: "onescreen-outer-loading")
        try render(today(outer, facts: facts(), workouts: todaysWorkouts, fuel: fuel, textSize: .xxxLarge), pose: outer, dark: false,
                   name: "onescreen-outer-xxxlarge")
        try render(today(outer, facts: facts(), workouts: todaysWorkouts, fuel: fuel, textSize: .accessibility2), pose: outer, dark: false,
                   name: "onescreen-outer-accessibility2")
    }

    /// A month of sleep and strain as the server sends them: hours in bed that
    /// dip midweek, and strain that climbs to a hard weekend.
    private var rangeData: TodayRangeData {
        let dates = (0..<30).map { ChartDate.key(calendar.date(byAdding: .day, value: $0 - 29, to: now)!) }
        return TodayRangeData(
            sleep: dates.enumerated().map { i, date in
                SleepPayload.DurationPoint(date: date, rawHours: 7.2 + 0.9 * cos(Double(i) / 3.4) + (i % 2 == 0 ? 0.5 : -0.5),
                                           ma7: nil)
            },
            strain: dates.enumerated().map { i, date in
                TrendPoint(date: date, raw: 10.5 + 4.5 * sin(Double(i) / 2.6 + 1) + (i % 3 == 0 ? 2.5 : -1.5), ma7: nil, ma30: nil)
            })
    }

    /// A day with enough rows to push the chart below the lower display.
    func testRenderPortraitScrolling() throws {
        _ = try outputDirectory()
        let busy = today(port, facts: facts(), workouts: todaysWorkouts, fuel: try fuelDay(), range: rangeData)
        try render(busy, pose: port, dark: true, name: "portrait-busy")
        try render(busy, pose: port, dark: true, scrollTo: 1000, name: "portrait-busy-end")
    }

    /// Today as a range: recovery in front, sleep and strain behind it.
    func testRenderRange() throws {
        _ = try outputDirectory()
        for pose in [land, port, outer] {
            for dark in [false, true] {
                try render(today(pose, facts: facts(), workouts: todaysWorkouts, range: rangeData), pose: pose, dark: dark,
                           name: "range-\(pose.name)\(dark ? "-dark" : "")")
            }
        }
        let high = trend(ending: 92), low = trend(ending: 30)
        try render(today(outer, facts: facts(score: 92, average: 56), trend: high, range: rangeData), pose: outer,
                   dark: false, name: "range-outer-high")
        try render(today(outer, facts: facts(score: 30, average: 60), trend: low, range: rangeData), pose: outer,
                   dark: true, name: "range-outer-low-dark")
        // A finger on the ground reads every hill, each in its hue: early in the month, mid-month,
        // near the trailing edge, and on today (no strain yet).
        for (unit, dark) in [(3, true), (12, false), (12, true), (16, true), (22, false), (27, true), (29, false)] {
            try render(today(outer, facts: facts(), range: rangeData, scrubUnit: unit), pose: outer, dark: dark,
                       name: "range-outer-scrub-\(unit)\(dark ? "-dark" : "")")
        }
        for dark in [false, true] {
            try render(today(land, facts: facts(), workouts: todaysWorkouts, range: rangeData, scrubUnit: 14),
                       pose: land, dark: dark, name: "range-land-scrub\(dark ? "-dark" : "")")
            try render(today(port, facts: facts(), workouts: todaysWorkouts, range: rangeData, scrubUnit: 14),
                       pose: port, dark: dark, name: "range-port-scrub\(dark ? "-dark" : "")")
            // The other two recovery states: the hills behind must not be taken for either.
            try render(today(outer, facts: facts(score: 92, average: 56), trend: high, range: rangeData, scrubUnit: 16),
                       pose: outer, dark: dark, name: "range-outer-scrub-high\(dark ? "-dark" : "")")
            try render(today(outer, facts: facts(score: 30, average: 60), trend: low, range: rangeData, scrubUnit: 16),
                       pose: outer, dark: dark, name: "range-outer-scrub-low\(dark ? "-dark" : "")")
        }
        // A watch in its first days: no recovery yet, so sleep leads and its row carries the dot.
        var waiting = facts(score: nil, average: nil)
        waiting.vitalsHero = true
        for dark in [false, true] {
            try render(today(outer, facts: waiting, trend: [], range: rangeData), pose: outer, dark: dark,
                       name: "range-outer-sleep-leads\(dark ? "-dark" : "")")
            // Sleep in front takes its own hue under a finger.
            try render(today(outer, facts: waiting, trend: [], range: rangeData, scrubUnit: 16), pose: outer, dark: dark,
                       name: "range-outer-sleep-leads-scrub\(dark ? "-dark" : "")")
        }
        try render(today(land, facts: waiting, trend: [], range: rangeData), pose: land, dark: false,
                   name: "range-land-sleep-leads")
        // The one-screen page at its fullest: Fuel, workouts and a tab bar leave the range its least room.
        let fuel = try fuelDay()
        for dark in [false, true] {
            let suffix = dark ? "-dark" : ""
            try render(today(phone, facts: facts(), workouts: todaysWorkouts, fuel: fuel, bottomBar: 83, range: rangeData),
                       pose: phone, dark: dark, name: "range-phone\(suffix)")
            try render(today(phone, facts: facts(), workouts: todaysWorkouts, fuel: fuel, bottomBar: 83, range: rangeData,
                             scrubUnit: 16), pose: phone, dark: dark, name: "range-phone-scrub\(suffix)")
            try render(today(outer, facts: facts(), workouts: threeWorkouts, fuel: fuel, range: rangeData, scrubUnit: 16),
                       pose: outer, dark: dark, name: "range-outer-full-scrub\(suffix)")
        }
        // Only sleep behind (strain has not arrived).
        try render(today(outer, facts: facts(), range: TodayRangeData(sleep: rangeData.sleep)), pose: outer, dark: false,
                   name: "range-outer-sleep-only")
    }

    func testRenderStates() throws {
        _ = try outputDirectory()
        let high = trend(ending: 92)
        let low = trend(ending: 30)
        try render(today(outer, facts: facts(score: 92, average: 56), trend: high), pose: outer, dark: false, name: "state-high")
        try render(today(outer, facts: facts(score: 30, average: 60), trend: low), pose: outer, dark: false, name: "state-low")
        try render(today(outer, facts: facts(score: 92, average: 56), trend: high), pose: outer, dark: true, name: "state-high-dark")
        try render(today(outer, facts: facts(score: 30, average: 60), trend: low), pose: outer, dark: true, name: "state-low-dark")
        try render(today(land, facts: facts(score: 92, average: 56), trend: high), pose: land, dark: true, name: "state-high-land-dark")
        try render(today(land, facts: facts(score: 30, average: 60), trend: low), pose: land, dark: true, name: "state-low-land-dark")
        // Today's reading hasn't arrived: the latest day, labeled with its name.
        try render(today(land, facts: facts(fallback: true), trend: Array(trend().dropLast())), pose: land, dark: false, name: "state-fallback-land")
        // Nothing at all yet.
        var empty = facts(score: nil, average: nil)
        empty.sleepHours = nil; empty.hrv = nil; empty.rhr = nil; empty.strain = nil; empty.stepsToday = nil
        empty.stepsYesterday = nil; empty.yesterdayWorkouts = nil; empty.hardest = .unknown
        try render(today(land, facts: empty, workouts: [], trend: []), pose: land, dark: false, name: "state-empty-land")
        try render(today(land, facts: empty, workouts: [], trend: []), pose: land, dark: true, name: "state-empty-land-dark")
        // Waiting for the first load: dashes only, nothing pulses.
        try render(today(land, facts: TodayFacts(), trend: [], loading: true), pose: land, dark: false, name: "state-loading-land")
        try render(today(outer, facts: TodayFacts(), trend: [], loading: true), pose: outer, dark: false, name: "state-loading-outer")
    }

    /// The month's raw readings (a thin line) over the landform they become,
    /// to see that the ridge is a trend and the dot lands on today's reading.
    func testRenderRidgeAgainstRawReadings() throws {
        _ = try outputDirectory()
        let series = trend()
        let values = series.compactMap(\.raw)
        let pane = PaneGeometry.resolve(size: CGSize(width: 867, height: 670), hinge: 455 ... 495, isRegular: true)
        let layout = LandformShape.Layout.pane(pane, frame: CGSize(width: 455, height: 670))
        let samples = values.enumerated().map { LandformShape.Sample(day: $0.offset, value: $0.element) }
        let shape = try XCTUnwrap(LandformShape.make(samples: samples, days: 30, average: 61, layout: layout))
        let step = (layout.nowX - layout.startX) / 29
        // The shape's own scale: today's reading and the average are both on it, so two points fix the line.
        let nowValue = values[29]
        let perValue = (try XCTUnwrap(shape.averageY) - shape.nowPoint.y) / CGFloat(61 - nowValue)
        let raw = Path { p in
            for (i, v) in values.enumerated() {
                let y = shape.nowPoint.y + CGFloat(v - nowValue) * perValue
                let point = CGPoint(x: layout.startX + CGFloat(i) * step, y: y)
                if i == 0 { p.move(to: point) } else { p.addLine(to: point) }
            }
        }
        let view = ZStack(alignment: .topLeading) {
            Landform(shape: shape, fill: .moderate, averageLabel: "Average 61", startLabel: "Nov 8", endLabel: "Today",
                     leadingEdge: 32, trailingEdge: 431)
            raw.stroke(Theme.Palette.ink, lineWidth: 1)
        }
        .frame(width: 455, height: 670, alignment: .topLeading)
        .background(Theme.Palette.canvas)
        try render(view, pose: land, dark: false, name: "ridge-noisy-30-land")
        try render(view, pose: land, dark: true, name: "ridge-noisy-30-land-dark")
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
