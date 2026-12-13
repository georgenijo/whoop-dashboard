import XCTest

/// Live frame-rate, hitch, main-thread RunLoop work, and SwiftUI body-count
/// benchmarks across the app's primary interactions against scale fixtures.
///
/// Run on a phone simulator (e.g. iPhone 18 Pro) with:
///   xcodebuild test -scheme CoachUI -destination 'id=<sim>' -only-testing CoachUITests/PerformanceBenchmarkUITests
final class PerformanceBenchmarkUITests: CoachUITestCase {
    override var fixtures: String { "scale" }

    private func launchBench() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-COACH_UI_FIXTURES", fixtures,
            "-COACH_UI_PROBES", "1",
            "-COACH_UI_FPS_PROBE", "1",
            "-COACH_DEBUG_TOKEN", "ui-test-fixture",
            "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
        ]
        app.launch()
        XCTAssertNotNil(waitForTab("Today", in: app, timeout: 30), "the tab bar never appeared")
        // Let Today's 3-way range (recovery + sleep + strain) finish loading and draw in.
        Thread.sleep(forTimeInterval: 1.5)
        print("BENCH_DEVICE window=\(app.windows.firstMatch.frame.size)")
        return app
    }

    private struct Sample {
        var frames = 0
        var frameMs = 0.0
        var drop60 = 0
        var hitchMs = 0.0
        var over8 = 0
        var over16 = 0
        var winP95 = 0.0
        var winMax = 0.0
        var winWorkP95 = 0.0
        var winWorkMax = 0.0
        var todayB = 0
        var lfB = 0
        var actB = 0
        var plansB = 0

        static func parse(_ text: String) -> Sample {
            var s = Sample()
            for part in text.split(separator: " ") {
                let kv = part.split(separator: "=", maxSplits: 1)
                guard kv.count == 2 else { continue }
                let k = String(kv[0]), v = String(kv[1])
                switch k {
                case "frames": s.frames = Int(v) ?? 0
                case "frameMs": s.frameMs = Double(v) ?? 0
                case "drop60": s.drop60 = Int(v) ?? 0
                case "hitchMs": s.hitchMs = Double(v) ?? 0
                case "over8": s.over8 = Int(v) ?? 0
                case "over16": s.over16 = Int(v) ?? 0
                case "winP95": s.winP95 = Double(v) ?? 0
                case "winMax": s.winMax = Double(v) ?? 0
                case "winWorkP95": s.winWorkP95 = Double(v) ?? 0
                case "winWorkMax": s.winWorkMax = Double(v) ?? 0
                case "todayB": s.todayB = Int(v) ?? 0
                case "lfB": s.lfB = Int(v) ?? 0
                case "actB": s.actB = Int(v) ?? 0
                case "plansB": s.plansB = Int(v) ?? 0
                default: break
                }
            }
            return s
        }
    }

    private func readSample(_ app: XCUIApplication) -> Sample {
        let readout = app.otherElements["ui-fps"]
        guard readout.waitForExistence(timeout: 5) else { return Sample() }
        return Sample.parse(readout.label)
    }

    private func runScenario(_ name: String, in app: XCUIApplication, _ action: () -> Void) -> String {
        Thread.sleep(forTimeInterval: 0.2)
        let before = readSample(app)
        action()
        Thread.sleep(forTimeInterval: 0.3)
        let after = readSample(app)
        let df = max(0, after.frames - before.frames)
        let dMs = max(0.001, after.frameMs - before.frameMs)
        let fps = df > 0 ? Double(df) / (dMs / 1000.0) : 0
        let dDrop60 = max(0, after.drop60 - before.drop60)
        let dHitchMs = max(0.0, after.hitchMs - before.hitchMs)
        let hitchRatio = dHitchMs / (dMs / 1000.0)
        let dOver8 = max(0, after.over8 - before.over8)
        let dOver16 = max(0, after.over16 - before.over16)
        let dToday = max(0, after.todayB - before.todayB)
        let dLf = max(0, after.lfB - before.lfB)
        let dAct = max(0, after.actB - before.actB)
        let dPlans = max(0, after.plansB - before.plansB)
        let formatted = String(
            format: "FPS_BENCH %-34s | fps=%4.1f drop60=%3d hitch=%5.1f over8=%3d over16=%3d winMax=%5.1f workMax=%5.1f frames=%4d todayB=%3d lfB=%3d actB=%2d plansB=%3d",
            (name as NSString).utf8String!, fps, dDrop60, hitchRatio, dOver8, dOver16,
            after.winMax, after.winWorkMax, df, dToday, dLf, dAct, dPlans
        )
        print(formatted)
        return formatted
    }

    func testFullAppFPSBenchmarks() {
        XCUIDevice.shared.orientation = .portrait
        let app = launchBench()
        var lines: [String] = []
        let win = app.windows.firstMatch

        // 1. Today home page with 3-way colored graph: swipe up & down (user's #1 pain point!)
        lines.append(runScenario("01_today_swipe_up_down", in: app) {
            let mid = win.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
            let lower = win.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.72))
            let upper = win.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.22))
            for _ in 0..<4 {
                mid.press(forDuration: 0.02, thenDragTo: upper, withVelocity: .default, thenHoldForDuration: 0)
                mid.press(forDuration: 0.02, thenDragTo: lower, withVelocity: .default, thenHoldForDuration: 0)
            }
        })

        // 2. Today 3-way colored graph: scrub horizontally across the range
        lines.append(runScenario("02_today_scrub_3way_range", in: app) {
            let left = win.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.84))
            let right = win.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.84))
            left.press(forDuration: 0.22, thenDragTo: right, withVelocity: .slow, thenHoldForDuration: 0.05)
            right.press(forDuration: 0.22, thenDragTo: left, withVelocity: .slow, thenHoldForDuration: 0.05)
        })

        // 3. Today day stepping (prev / next day capsule)
        lines.append(runScenario("03_today_day_stepping", in: app) {
            let prev = app.buttons["today-day-prev"]
            let next = app.buttons["today-day-next"]
            if prev.waitForExistence(timeout: 3) {
                for _ in 0..<4 { prev.tap(); Thread.sleep(forTimeInterval: 0.12) }
                for _ in 0..<4 { next.tap(); Thread.sleep(forTimeInterval: 0.12) }
            }
        })

        // 4. Tab switching across Today, Coach, Activity, Plans (3 full rounds)
        lines.append(runScenario("04_tab_switching_3_rounds", in: app) {
            for round in 0..<3 {
                for tab in ["Coach", "Activity", "Plans", "Today"] {
                    press(tab, in: app, by: false, round: round)
                    Thread.sleep(forTimeInterval: 0.15)
                }
            }
        })

        // 5. Activity tab: fast vertical scroll through scale workout history
        press("Activity", in: app, by: false, round: 0)
        Thread.sleep(forTimeInterval: 0.8)
        lines.append(runScenario("05_activity_scroll_history", in: app) {
            for _ in 0..<5 { app.swipeUp(velocity: .fast) }
            for _ in 0..<3 { app.swipeDown(velocity: .fast) }
        })

        // 6. Activity tab: lens switching (swipe / tap All -> Runs -> Steps -> Other -> All)
        lines.append(runScenario("06_activity_lens_switch", in: app) {
            for label in ["Runs", "Steps", "Other", "All sessions"] {
                let btn = app.buttons[label].firstMatch
                if btn.exists { btn.tap() }
                Thread.sleep(forTimeInterval: 0.2)
            }
        })

        // 7. Plans tab: vertical scroll up and down
        press("Plans", in: app, by: false, round: 0)
        Thread.sleep(forTimeInterval: 0.6)
        lines.append(runScenario("07_plans_scroll", in: app) {
            for _ in 0..<3 { app.swipeUp(velocity: .default) }
            for _ in 0..<3 { app.swipeDown(velocity: .default) }
        })

        // 8. Coach tab: drawer open, open 60-msg thread, scroll long Markdown transcript
        press("Coach", in: app, by: false, round: 0)
        Thread.sleep(forTimeInterval: 0.5)
        lines.append(runScenario("08_coach_drawer_and_thread_scroll", in: app) {
            let threads = app.buttons["coach-threads"].firstMatch
            if threads.waitForExistence(timeout: 3) {
                threads.tap()
                Thread.sleep(forTimeInterval: 0.4)
                let row = app.descendants(matching: .any)
                    .matching(NSPredicate(format: "label BEGINSWITH %@", "Easy week plan")).firstMatch
                if row.waitForExistence(timeout: 3) {
                    row.tap()
                    Thread.sleep(forTimeInterval: 0.6)
                    for _ in 0..<4 { app.swipeDown(velocity: .fast) }
                    for _ in 0..<2 { app.swipeUp(velocity: .fast) }
                }
            }
        })

        // 9. Push & pop pages from Today (Metric History + Settings)
        press("Today", in: app, by: false, round: 0)
        Thread.sleep(forTimeInterval: 0.5)
        lines.append(runScenario("09_push_pop_pages_and_settings", in: app) {
            let sleepCell = app.buttons["today-cell-sleep"].firstMatch
            if sleepCell.waitForExistence(timeout: 3) {
                sleepCell.tap()
                Thread.sleep(forTimeInterval: 0.45)
                app.swipeUp(velocity: .default)
                app.swipeDown(velocity: .default)
                let back = app.navigationBars.buttons.element(boundBy: 0)
                if back.exists { back.tap() }
                Thread.sleep(forTimeInterval: 0.35)
            }
            let settingsBtn = app.buttons["Settings"].firstMatch
            if settingsBtn.waitForExistence(timeout: 3) {
                settingsBtn.tap()
                Thread.sleep(forTimeInterval: 0.45)
                app.swipeUp(velocity: .default)
                app.swipeDown(velocity: .default)
                let back = app.navigationBars.buttons.element(boundBy: 0)
                if back.exists { back.tap() }
                Thread.sleep(forTimeInterval: 0.35)
            }
        })

        let summary = lines.joined(separator: "\n")
        print("\n=== FULL APP FPS BENCHMARK SUMMARY ===\n\(summary)\n======================================\n")
        let attachment = XCTAttachment(string: summary)
        attachment.name = "fps-benchmark-summary"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
