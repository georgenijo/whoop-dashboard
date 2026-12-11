import XCTest

/// The behaviours that used to be left for a person to try on an iPhone Duo,
/// as XCUITests against the offline fixtures (`-COACH_UI_FIXTURES 1`, with the
/// richer `-COACH_UI_DEVICE_CHECKS 1` data, see `DeviceCheckFixtures.swift`).
///
///     xcodebuild test -scheme CoachUI -destination 'id=<simulator>' -only-testing:CoachUITests/DeviceChecksUITests
///
/// Poses. A simulator shows one display, so a pose is a simulator:
/// - folded: the Duo simulator's cover display (466 x 678, a rail on the
///   trailing edge), or any compact iPhone (a tab bar along the bottom);
/// - landscape and portrait, the wide poses: an iPad simulator (regular width,
///   no hinge, so the layout assumes the fold band). The Duo's inner display
///   cannot be shown by the simulator, so the checks that depend on its real
///   hinge are listed as needing a person (see the PR).
///
/// A check runs in every pose it applies to on the simulator it is given, and
/// is skipped where it does not apply.
final class DeviceChecksUITests: XCTestCase {
    enum Pose: String { case landscape, portrait, folded }

    override func setUp() {
        continueAfterFailure = false
        addUIInterruptionMonitor(withDescription: "system alerts") { alert in
            for label in ["Allow", "OK", "Don’t Allow"] where alert.buttons[label].exists {
                alert.buttons[label].tap()
                return true
            }
            return false
        }
    }

    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
    }

    // MARK: Poses and launching

    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    /// Runs `body` in each of `wanted` that this simulator can show.
    private func eachPose(_ wanted: Set<Pose>, _ body: (XCUIApplication, Pose) throws -> Void) throws {
        let available: [(Pose, UIDeviceOrientation)] = isPad
            ? [(.landscape, .landscapeLeft), (.portrait, .portrait)] : [(.folded, .portrait)]
        let runs = available.filter { wanted.contains($0.0) }
        guard !runs.isEmpty else {
            throw XCTSkip("this check applies to \(wanted.map(\.rawValue).sorted()); this simulator shows \(available.map(\.0.rawValue))")
        }
        for (pose, orientation) in runs {
            XCUIDevice.shared.orientation = orientation
            let app = launch()
            print("POSE \(pose.rawValue) window=\(app.windows.firstMatch.frame.size)")
            try XCTContext.runActivity(named: "pose: \(pose.rawValue)") { _ in try body(app, pose) }
            app.terminate()
        }
    }

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-COACH_UI_FIXTURES", "1", "-COACH_UI_DEVICE_CHECKS", "1", "-COACH_UI_PROBES", "1",
                               "-COACH_DEBUG_TOKEN", "ui-test-fixture",
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        XCTAssertNotNil(tabButton("Today", in: app, timeout: 30), "the tab bar never appeared")
        // Let the first loads finish before switching tabs: a tab opened in the first second can stay blank (see the PR).
        Thread.sleep(forTimeInterval: 3)
        return app
    }

    private static let tabs = ["Today", "Coach", "Activity", "Plans"]

    /// The real tab button, in a bar or a rail; the hidden keyboard-shortcut
    /// buttons share the labels but have no size.
    private func tabButton(_ name: String, in app: XCUIApplication, timeout: TimeInterval = 10) -> XCUIElement? {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            let candidates = app.buttons.matching(NSPredicate(format: "label == %@", name)).allElementsBoundByIndex
            if let real = candidates.first(where: { $0.frame.width > 1 && $0.frame.height > 1 }) { return real }
            Thread.sleep(forTimeInterval: 0.25)
        } while Date() < deadline
        return nil
    }

    private func open(_ tab: String, in app: XCUIApplication) {
        guard let button = tabButton(tab, in: app) else { return XCTFail("no \(tab) tab") }
        button.tap()
        let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isSelected == true"), object: button)
        XCTAssertEqual(XCTWaiter().wait(for: [selected], timeout: 6), .completed, "\(tab) did not become the selected tab")
        Thread.sleep(forTimeInterval: 1)
    }

    /// The tab bar or rail: the box around the four tab buttons.
    private func chrome(_ app: XCUIApplication) -> CGRect {
        let bar = app.tabBars.firstMatch
        if bar.exists, bar.frame.width > 1 { return bar.frame }
        let frames = Self.tabs.compactMap { tabButton($0, in: app, timeout: 5)?.frame }
        return frames.dropFirst().reduce(frames.first ?? .zero) { $0.union($1) }
    }

    /// The folded layout is built for the Duo's rail on the trailing edge; a
    /// compact iPhone's tab bar along the bottom is not a device it supports.
    private func skipUnderABottomTabBar(_ app: XCUIApplication) throws {
        let bar = chrome(app), w = window(app)
        if !isPad, bar.width > bar.height, bar.minY > w.height / 2 {
            throw XCTSkip("this simulator draws the tab bar along the bottom; the Duo draws a rail, which is what the layout is built around")
        }
    }

    private var window: (XCUIApplication) -> CGRect { { $0.windows.firstMatch.frame } }

    private func shot(_ app: XCUIApplication, _ name: String, _ pose: Pose) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "\(name)-\(pose.rawValue)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// The page's own title: the tallest text with that label (the tab has one too).
    private func pageTitle(_ name: String, in app: XCUIApplication) -> XCUIElement? {
        app.staticTexts.matching(NSPredicate(format: "label == %@", name)).allElementsBoundByIndex
            .filter { $0.frame.height > 1 }.max { $0.frame.height < $1.frame.height }
    }

    private func element(_ id: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    // MARK: Gestures

    private func point(_ app: XCUIApplication, _ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
        let size = window(app).size
        return app.windows.firstMatch.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: x * size.width, dy: y * size.height))
    }

    private func point(_ app: XCUIApplication, at p: CGPoint) -> XCUICoordinate {
        app.windows.firstMatch.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: p.x, dy: p.y))
    }

    /// A press, a drag and a hold. XCUITest runs a gesture to its end before it
    /// returns, so what the app showed meanwhile is read from its probe.
    private func drag(from start: CGPoint, to end: CGPoint, in app: XCUIApplication, press: TimeInterval,
                      velocity: XCUIGestureVelocity, hold: TimeInterval = 0) {
        point(app, at: start).press(forDuration: press, thenDragTo: point(app, at: end), withVelocity: velocity,
                                    thenHoldForDuration: hold)
    }

    /// The notes the app's probe holds under `key` (`UIProbe`), oldest first.
    private func probe(_ key: String, in app: XCUIApplication) -> [String] {
        let label = element("ui-probe-\(key)", in: app)
        guard label.waitForExistence(timeout: 5) else { return [] }
        Thread.sleep(forTimeInterval: 0.6)   // the probe label refreshes a few times a second
        // The first line is a clock that keeps the label refreshing.
        return label.label.split(separator: "\n").map(String.init).filter { !$0.hasPrefix("t=") }
    }

    // MARK: 1. Folded Activity lenses

    private let lenses = ["All sessions", "Runs", "Steps", "Other"]

    private func lens(_ name: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@", name)).allElementsBoundByIndex
            .first { $0.frame.width > 1 } ?? app.buttons[name]
    }

    /// The log's rows that are on this page (one for each session).
    private func visibleRows(_ app: XCUIApplication) -> [XCUIElement] {
        let w = window(app)
        return app.buttons.matching(NSPredicate(format: "label MATCHES %@", "^[0-9]+, (Mon|Tue|Wed|Thu|Fri|Sat|Sun), .*"))
            .allElementsBoundByIndex.filter { $0.frame.minX >= 0 && $0.frame.maxX <= w.width && $0.frame.height > 1 }
    }

    func testFoldedActivityLensesPageByHorizontalSwipe() throws {
        try eachPose([.folded]) { app, pose in
            open("Activity", in: app)
            XCTAssertTrue(lens("All sessions", in: app).waitForExistence(timeout: 10), "no lens words")
            XCTAssertTrue(lens("All sessions", in: app).isSelected, "All sessions should start selected")
            shot(app, "lens-all", pose)

            func swipe(forward: Bool) {
                let (from, to) = forward ? (0.72, 0.12) : (0.12, 0.72)
                point(app, from, 0.55).press(forDuration: 0.05, thenDragTo: point(app, to, 0.55), withVelocity: .fast, thenHoldForDuration: 0)
                Thread.sleep(forTimeInterval: 1.2)
            }
            for next in lenses.dropFirst() {
                swipe(forward: true)
                XCTAssertTrue(lens(next, in: app).isSelected, "swiping left should select \(next)")
                shot(app, "lens-\(next.lowercased().replacingOccurrences(of: " ", with: "-"))", pose)
            }
            for previous in lenses.dropLast().reversed() {
                swipe(forward: false)
                XCTAssertTrue(lens(previous, in: app).isSelected, "swiping right should select \(previous)")
            }
        }
    }

    func testFoldedActivityRowsStillScrollVertically() throws {
        try eachPose([.folded]) { app, pose in
            open("Activity", in: app)
            XCTAssertTrue(lens("All sessions", in: app).waitForExistence(timeout: 10))
            Thread.sleep(forTimeInterval: 1)
            let rows = visibleRows(app)
            XCTAssertGreaterThanOrEqual(rows.count, 3, "the log should show rows to scroll")
            let lower = rows[min(2, rows.count - 1)]
            let before = lower.frame
            let label = lower.label
            shot(app, "rows-before", pose)

            // A vertical drag that starts on the rows.
            let startY = max(before.midY, window(app).height * 0.55)
            point(app, at: CGPoint(x: before.minX + 60, y: startY))
                .press(forDuration: 0.05, thenDragTo: point(app, at: CGPoint(x: before.minX + 60, y: startY - 230)),
                       withVelocity: .slow, thenHoldForDuration: 0)
            Thread.sleep(forTimeInterval: 0.8)
            shot(app, "rows-after", pose)

            let moved = app.buttons.matching(NSPredicate(format: "label == %@", label)).allElementsBoundByIndex
                .first { $0.frame.height > 1 && $0.frame.minX >= 0 && $0.frame.maxX <= window(app).width }
            let after = moved?.frame
            XCTAssertNotNil(after, "the row \(label) left the page")
            if let after {
                XCTAssertLessThan(after.minY, before.minY - 20, "the lower row did not move up: \(before) -> \(after)")
                XCTAssertEqual(after.minX, before.minX, accuracy: 1, "the page changed sideways during a vertical swipe")
            }
            XCTAssertTrue(lens("All sessions", in: app).isSelected, "a vertical swipe changed the lens")
        }
    }

    // MARK: 2. Graph scrub

    /// The ground (`landform`) that fills the visible page.
    private func visibleGround(_ app: XCUIApplication) -> XCUIElement? {
        let w = window(app)
        return app.descendants(matching: .any).matching(identifier: "landform").allElementsBoundByIndex
            .filter { $0.frame.height > 50 && $0.frame.intersects(w) && $0.frame.midX > 0 && $0.frame.midX < w.width }
            .max { $0.frame.height < $1.frame.height }
    }

    /// A point on the fill of the ground at the left: low on the frame, above the chrome.
    private func fillPoint(_ app: XCUIApplication, ground: CGRect, x: CGFloat) -> CGPoint {
        let bar = chrome(app)
        var y = ground.maxY - 30
        // A bar along the bottom edge covers the foot of the ground.
        if bar.width > bar.height, bar.minY > window(app).height / 2 { y = min(y, bar.minY - 14) }
        return CGPoint(x: x, y: y)
    }

    private func scrubChecks(_ app: XCUIApplication, pose: Pose, name: String, expectsPageScroll: Bool, pageProbe: () -> CGRect?) {
        guard let ground = visibleGround(app) else { return XCTFail("no ground on \(name)") }
        let w = window(app)
        let readout = element("landform-readout", in: app)
        XCTAssertFalse(readout.exists, "the readout is up before any touch")
        shot(app, "\(name)-rest", pose)

        // Press and drag across: the readout shows, and its text follows the finger.
        let before = probe("scrub", in: app).count
        let start = fillPoint(app, ground: ground.frame, x: w.width * 0.14)
        drag(from: start, to: CGPoint(x: w.width * 0.58, y: start.y), in: app, press: 0.4, velocity: .slow, hold: 0.3)
        let notes = Array(probe("scrub", in: app).dropFirst(before))
        let readings = notes.filter { $0 != "end" }
        print("SCRUB \(name) \(pose.rawValue) notes: \(notes)")
        XCTAssertGreaterThanOrEqual(Set(readings).count, 3, "\(name): the readout never showed, or its text did not follow the finger: \(notes)")
        XCTAssertEqual(notes.last, "end", "\(name): the readout was not hidden when the finger lifted: \(notes)")
        let gone = waitGone(readout)
        shot(app, "\(name)-released", pose)
        if !gone { print("READOUT STILL THERE frame=\(readout.frame) label=\(readout.label) hittable=\(readout.isHittable)") }
        XCTAssertTrue(gone, "\(name): the readout stayed on screen after the finger lifted")

        // A vertical drag that starts on the ground scrolls the page, and does not scrub.
        let pageBefore = pageProbe()
        let notesBefore = probe("scrub", in: app).count
        drag(from: start, to: CGPoint(x: start.x + 6, y: max(w.height * 0.2, start.y - 330)), in: app, press: 0.05, velocity: .slow)
        Thread.sleep(forTimeInterval: 0.8)
        let extra = Array(probe("scrub", in: app).dropFirst(notesBefore))
        XCTAssertEqual(extra, [], "\(name): a vertical drag on the ground scrubbed: \(extra)")
        XCTAssertTrue(waitGone(readout), "\(name): the readout is up after a vertical drag")
        shot(app, "\(name)-vertical", pose)
        if expectsPageScroll {
            if let pageBefore, let pageAfter = pageProbe() {
                XCTAssertLessThan(pageAfter.minY, pageBefore.minY - 20, "\(name): the page did not scroll: \(pageBefore) -> \(pageAfter)")
            } else {
                XCTFail("\(name): no page element to watch")
            }
        }
    }

    func testScrubOnTodaysThirtyDayGround() throws {
        try eachPose([.folded, .portrait, .landscape]) { app, pose in
            open("Today", in: app)
            XCTAssertNotNil(pageTitle("Today", in: app), "no Today title")
            Thread.sleep(forTimeInterval: 2)   // the ground draws in
            // No page scrolls from the ground: the folded page fits one screen (the ground gives up
            // height before it would scroll) and the wide poses keep it fixed under their own scrolling rows.
            scrubChecks(app, pose: pose, name: "today", expectsPageScroll: false) {
                pageTitle("Today", in: app)?.frame
            }
        }
    }

    func testScrubOnTheActivityLogsWeeklyGround() throws {
        try eachPose([.folded, .portrait, .landscape]) { app, pose in
            // On a compact phone the bottom tab bar floats over the foot of this ground.
            try skipUnderABottomTabBar(app)
            open("Activity", in: app)
            XCTAssertTrue(lens("All sessions", in: app).waitForExistence(timeout: 10))
            Thread.sleep(forTimeInterval: 2)
            // Only portrait's page scrolls from the ground; folded's ground sits under a fixed window.
            scrubChecks(app, pose: pose, name: "activity", expectsPageScroll: pose == .portrait) {
                pageTitle("Activity", in: app)?.frame
            }
        }
    }

    // MARK: 3. Landscape run detail: back swipe

    func testLandscapeRunDetailKeepsItsPlateDuringABackSwipe() throws {
        try eachPose([.landscape]) { app, pose in
            open("Activity", in: app)
            XCTAssertTrue(lens("All sessions", in: app).waitForExistence(timeout: 10))
            Thread.sleep(forTimeInterval: 1)
            // A run: its fixture has a route.
            guard let row = visibleRows(app).first(where: { $0.label.contains("Run,") }) else {
                return XCTFail("no run row in the log")
            }
            row.tap()
            let plate = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Route'")).firstMatch
            XCTAssertTrue(plate.waitForExistence(timeout: 15), "the run page has no route plate")
            Thread.sleep(forTimeInterval: 2)
            let title = app.staticTexts["Run"].firstMatch
            XCTAssertTrue(title.exists, "no title on the plate")
            let plateBefore = plate.frame, titleBefore = title.frame
            shot(app, "run-before-back-swipe", pose)

            // An edge swipe held at about an eighth of the width, then let go short of the threshold.
            let w = window(app)
            let baseline = probe("plate", in: app)
            XCTAssertFalse(baseline.isEmpty, "the plate reported no frame")
            let resting = Self.parsePlate(baseline.last ?? "")
            drag(from: CGPoint(x: 1, y: w.height * 0.5), to: CGPoint(x: w.width * 0.12, y: w.height * 0.5), in: app,
                 press: 0.05, velocity: .slow, hold: 1.5)
            let during = probe("plate", in: app).dropFirst(baseline.count).map(Self.parsePlate)
            print("BACKSWIPE frames during the swipe: \(during.count), resting \(resting), shifts \(during.map { Int($0.x - resting.x) })")
            XCTAssertFalse(during.isEmpty, "the plate reported nothing during the swipe")
            XCTAssertGreaterThan(during.map { $0.x - resting.x }.max() ?? 0, 40, "the back swipe never moved the page: \(during)")
            for frame in during {
                XCTAssertEqual(frame.w, resting.w, accuracy: 1, "the plate's width changed mid-swipe (\(frame), resting \(resting))")
            }
            shot(app, "run-after-cancelled-swipe", pose)
            Thread.sleep(forTimeInterval: 1)
            XCTAssertTrue(plate.exists, "the cancelled swipe left the run page")
            XCTAssertEqual(plate.frame.width, plateBefore.width, accuracy: 1)
            XCTAssertEqual(plate.frame.minX, plateBefore.minX, accuracy: 2, "the page did not settle back")
            XCTAssertEqual(title.frame.width, titleBefore.width, accuracy: 1, "the title's width changed")

            // A full back swipe returns to the log. Done slowly, so the plate is measured all the way.
            let beforeFull = probe("plate", in: app).count
            drag(from: CGPoint(x: 1, y: w.height * 0.5), to: CGPoint(x: w.width * 0.6, y: w.height * 0.5), in: app,
                 press: 0.05, velocity: .slow, hold: 0.3)
            let log = lens("All sessions", in: app)
            XCTAssertTrue(log.waitForExistence(timeout: 8), "the full back swipe did not return to the log")
            XCTAssertTrue(waitGone(plate, timeout: 8), "the plate is still up after going back")
            let whilePopping = probe("plate", in: app).dropFirst(beforeFull).map(Self.parsePlate)
            print("BACKSWIPE full swipe frames: \(whilePopping.count), widths \(Set(whilePopping.map { Int($0.w) }))")
            XCTAssertGreaterThan(whilePopping.count, 5, "the plate reported almost nothing during the full back swipe")
            for frame in whilePopping where frame.x - resting.x < w.width * 0.9 {
                XCTAssertEqual(frame.w, resting.w, accuracy: 1, "the plate's width changed during the full back swipe (\(frame))")
            }
            shot(app, "run-after-back", pose)
        }
    }

    /// "x=12.0 w=480.0" from the plate's probe.
    private static func parsePlate(_ note: String) -> (x: CGFloat, w: CGFloat) {
        func value(_ key: String) -> CGFloat {
            note.split(separator: " ").first { $0.hasPrefix(key + "=") }
                .flatMap { Double($0.dropFirst(key.count + 1)) }.map { CGFloat($0) } ?? -1
        }
        return (value("x"), value("w"))
    }

    // MARK: 4. Portrait Coach composer

    private func openChat(_ app: XCUIApplication) {
        open("Coach", in: app)
        // Coach opens on a blank conversation, composer and all.
        _ = element("chat-composer", in: app).waitForExistence(timeout: 8)
    }

    func testPortraitCoachComposerSitsClearOfTheTabBar() throws {
        try eachPose([.portrait, .folded]) { app, pose in
            try skipUnderABottomTabBar(app)
            openChat(app)
            let composer = element("chat-composer", in: app)
            XCTAssertTrue(composer.exists, "no chat composer")
            Thread.sleep(forTimeInterval: 1)
            let bar = chrome(app)
            func assertClear(_ when: String) {
                let frame = composer.frame
                XCTAssertFalse(frame.intersects(bar), "composer \(frame) overlaps the tab bar \(bar) \(when)")
                if bar.width > bar.height, bar.minY > self.window(app).height / 2 {
                    XCTAssertLessThanOrEqual(frame.maxY, bar.minY, "composer is not above the tab bar \(when)")
                }
            }
            assertClear("without the keyboard")
            shot(app, "coach-composer", pose)

            let field = element("chat-message-input", in: app)
            XCTAssertTrue(field.waitForExistence(timeout: 5), "no message field")
            field.tap()
            let keyboard = app.keyboards.firstMatch
            XCTAssertTrue(keyboard.waitForExistence(timeout: 8), "the software keyboard did not appear")
            Thread.sleep(forTimeInterval: 1.5)
            assertClear("with the keyboard")
            XCTAssertLessThanOrEqual(composer.frame.maxY, keyboard.frame.minY + 1, "the composer is under the keyboard")
            shot(app, "coach-composer-keyboard", pose)
        }
    }

    // MARK: Model sheet

    /// The model sheet on the folded display: the providers over one list,
    /// reasoning under it, nothing to scroll for the common case.
    func testModelSheet() throws {
        try eachPose([.folded]) { app, pose in
            openChat(app)
            let trigger = element("coach-model-picker-trigger", in: app)
            XCTAssertTrue(trigger.waitForExistence(timeout: 8), "no model button in the composer")
            trigger.tap()
            let reasoning = element("coach-reasoning", in: app)
            XCTAssertTrue(reasoning.waitForExistence(timeout: 10), "the sheet never showed its reasoning choice")
            Thread.sleep(forTimeInterval: 1)

            // a. Open: providers, list and reasoning, all on screen. Six
            // levels are one stepped track, not a second list of rows.
            for provider in ["anthropic", "cursor", "chatgpt"] {
                XCTAssertTrue(element("coach-provider-\(provider)", in: app).exists, "no \(provider) choice")
            }
            XCTAssertFalse(app.staticTexts["Now using"].exists)
            let fable = element("coach-model-anthropic:claude-fable-5-2", in: app)
            let opus = element("coach-model-anthropic:claude-opus-5-5", in: app)
            let older = element("coach-models-older-anthropic", in: app)
            XCTAssertTrue(fable.exists, "no Claude Fable 5.2 row")
            XCTAssertTrue(opus.exists, "no Claude Opus 5.5 row")
            XCTAssertTrue(older.isHittable, "the older models are out of reach")
            XCTAssertFalse(element("coach-reasoning-high", in: app).exists, "six levels are laid out as rows or segments")
            XCTAssertTrue(reasoning.isHittable, "the reasoning choice is not reachable")
            XCTAssertLessThanOrEqual(reasoning.frame.maxY, window(app).height, "reasoning is below the window: \(reasoning.frame)")
            XCTAssertLessThan(older.frame.maxY, reasoning.frame.minY, "the list runs under reasoning: \(older.frame) \(reasoning.frame)")
            XCTAssertEqual(reasoning.value as? String, "Medium", "the saved level is not the chosen one")
            let providers = element("coach-provider-anthropic", in: app).frame
            XCTAssertEqual(reasoning.frame.minX, providers.minX - 3, accuracy: 1, "the two controls do not share a leading edge")
            shot(app, "model-sheet", pose)

            // b. A tap on the track sets a level: High is the fourth of six
            // stops (None to Max), on a line inset 11 pt from each end.
            let width = reasoning.frame.width
            let highX = (11 + 3 * (width - 22) / 5) / width
            reasoning.coordinate(withNormalizedOffset: CGVector(dx: highX, dy: 0.5)).tap()
            let chosen = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == 'High'"), object: reasoning)
            XCTAssertEqual(XCTWaiter().wait(for: [chosen], timeout: 6), .completed, "choosing High did not set it")
            Thread.sleep(forTimeInterval: 0.6)
            shot(app, "model-sheet-high", pose)

            // c. Another provider's list keeps reasoning on the chosen model,
            // under the same label, with no caption under it, and leaves the control under the finger exactly where it was.
            // Reasoning follows straight under the listed provider's rows:
            // a shorter list leaves its spare room at the sheet's end.
            let controlBefore = element("coach-provider-cursor", in: app).frame
            element("coach-provider-cursor", in: app).tap()
            let fix = element("coach-provider-fix-cursor", in: app)
            XCTAssertTrue(fix.waitForExistence(timeout: 5), "no fix link for Cursor's usage")
            Thread.sleep(forTimeInterval: 0.6)
            XCTAssertEqual(element("coach-provider-cursor", in: app).frame, controlBefore, "the control moved under the finger")
            XCTAssertLessThan(fix.frame.maxY, reasoning.frame.minY, "the fix is not with its provider")
            let lastRow = app.descendants(matching: .any).matching(
                NSPredicate(format: "identifier BEGINSWITH 'coach-model-cursor:'")).allElementsBoundByIndex
                .filter(\.isHittable).map(\.frame.maxY).max() ?? fix.frame.maxY
            XCTAssertLessThan(reasoning.frame.minY - lastRow, 80,
                              "a hole between the listed models and reasoning: \(lastRow) \(reasoning.frame)")
            XCTAssertTrue(app.staticTexts["Reasoning"].exists, "the label changed with the provider")
            XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH 'Applies to'")).firstMatch.exists,
                           "the reasoning caption is back")
            XCTAssertTrue(element("coach-model-recheck", in: app).exists, "a broken provider offers no recheck")
            Thread.sleep(forTimeInterval: 0.6)
            shot(app, "model-sheet-cursor", pose)
        }
    }

    // MARK: 5. Portrait Plans

    func testPortraitPlansDayLabelsClearTheTabBarAtTheEndOfTheScroll() throws {
        try eachPose([.portrait, .folded]) { first, pose in
            try skipUnderABottomTabBar(first)
            let app = first
            // Opened straight after a launch: Plans used to stay blank when a load finished
            // before the screen had appeared, so this also guards that.
            open("Plans", in: app)
            let labels = app.staticTexts.matching(identifier: "landform-day-label")
            XCTAssertTrue(labels.firstMatch.waitForExistence(timeout: 10), "no day labels on Plans (is the screen blank?)")
            Thread.sleep(forTimeInterval: 1.5)
            // To the end of the scroll: the page's own scrolling, as far as it goes.
            for _ in 0..<4 {
                point(app, 0.3, 0.7).press(forDuration: 0.05, thenDragTo: point(app, 0.3, 0.15), withVelocity: .fast, thenHoldForDuration: 0)
                Thread.sleep(forTimeInterval: 0.5)
            }
            shot(app, "plans-end-of-scroll", pose)
            let bar = chrome(app)
            let w = window(app)
            let frames = labels.allElementsBoundByIndex.map(\.frame)
            XCTAssertEqual(frames.count, 7, "the week should have seven day labels")
            for (i, frame) in frames.enumerated() {
                XCTAssertTrue(w.contains(frame), "day label \(i) \(frame) is off the screen")
                XCTAssertFalse(frame.intersects(bar), "day label \(i) \(frame) overlaps the tab bar \(bar)")
            }
        }
    }

    // MARK: 6. Settings

    func testSettingsOpensAsAPushedPageWithBackAndBackReturns() throws {
        try eachPose([.folded, .portrait, .landscape]) { app, pose in
            open("Today", in: app)
            guard let today = pageTitle("Today", in: app) else { return XCTFail("no Today title") }
            let settings = app.buttons["open-settings"]
            XCTAssertTrue(settings.waitForExistence(timeout: 5), "no account button on Today")
            settings.tap()

            // The page draws its own title and the bar keeps only Back (on
            // iPhone Duo the bar is the side rail), so there is no navigation
            // bar named Settings to find.
            guard let title = waitForPageTitle("Settings", in: app) else {
                return XCTFail("Settings did not open as a pushed page (no drawn title)")
            }
            let back = app.buttons["BackButton"]
            XCTAssertTrue(back.waitForExistence(timeout: 5), "Settings has no Back button")
            XCTAssertTrue(back.isHittable, "the Back button cannot be tapped")
            XCTAssertFalse(today.isHittable, "Today is still on top of Settings")
            shot(app, "settings-open", pose)

            back.tap()
            XCTAssertNotNil(waitForPageTitle("Today", in: app), "Back did not return to Today")
            XCTAssertTrue(waitGone(title), "Settings is still showing after Back")
            shot(app, "settings-back", pose)
        }
    }

    /// Settings opened while Coach is in front (⌘,) is pushed onto Coach's
    /// stack: the tab doesn't change and Back returns to what was showing,
    /// the list on a compact width and the conversation beside it otherwise.
    func testSettingsOpenedFromCoachStaysOnCoachAndBackReturnsToIt() throws {
        try eachPose([.folded, .portrait, .landscape]) { app, pose in
            open("Coach", in: app)
            guard let coach = tabButton("Coach", in: app) else { return XCTFail("no Coach tab") }
            app.typeKey(",", modifierFlags: .command)

            guard let title = waitForPageTitle("Settings", in: app) else {
                return XCTFail("Settings did not open from Coach")
            }
            XCTAssertTrue(coach.isSelected, "opening Settings from Coach left the Coach tab")
            XCTAssertTrue(element("settings-sync", in: app).waitForExistence(timeout: 5), "Settings opened without its rows")
            shot(app, "settings-from-coach", pose)

            let back = app.buttons["BackButton"]
            XCTAssertTrue(back.waitForExistence(timeout: 5), "Settings has no Back button on Coach")
            back.tap()
            XCTAssertTrue(waitGone(title), "Settings is still showing after Back")
            XCTAssertTrue(coach.isSelected, "Back from Settings left the Coach tab")
            if pose == .folded {
                let search = element("thread-search", in: app)
                XCTAssertTrue(search.waitForExistence(timeout: 5), "Back did not return to the conversation list")
                XCTAssertTrue(search.isHittable, "the conversation list is not in front after Back")
            } else {
                XCTAssertTrue(element("coach-new-chat", in: app).waitForExistence(timeout: 5), "Back did not return to the conversation")
            }
            shot(app, "settings-from-coach-back", pose)
        }
    }

    private func waitForPageTitle(_ name: String, in app: XCUIApplication, timeout: TimeInterval = 8) -> XCUIElement? {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if let title = pageTitle(name, in: app), title.frame.height > 30 { return title }
            Thread.sleep(forTimeInterval: 0.25)
        } while Date() < deadline
        return nil
    }

    private func waitGone(_ element: XCUIElement, timeout: TimeInterval = 5) -> Bool {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element)
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }
}
