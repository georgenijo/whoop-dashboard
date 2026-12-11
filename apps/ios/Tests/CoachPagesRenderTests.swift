import SwiftUI
import UIKit
import XCTest
@testable import Coach

/// Renders Coach, Plans and Settings in every pose, light and dark, from
/// synthetic fixtures, so they can be compared with the design mockups.
/// Skipped unless `COACH_SHOT_DIR` is set (pass it as
/// `TEST_RUNNER_COACH_SHOT_DIR` to `xcodebuild test`), so it never runs in CI.
@MainActor
final class CoachPagesRenderTests: XCTestCase {
    // MARK: Poses

    private struct Pose {
        var name: String
        var window: CGSize
        /// System chrome beside or under the content: the rail.
        var insets: UIEdgeInsets
        var hinge: ClosedRange<CGFloat>?
        var band: ClosedRange<CGFloat>?
        var regular: Bool

        var content: CGSize {
            CGSize(width: window.width - insets.right, height: window.height - insets.bottom)
        }
        var pane: PaneGeometry {
            PaneGeometry.resolve(size: content, hinge: hinge, band: band, isRegular: regular)
        }
        var fold: FoldGeometry {
            FoldGeometry(width: content.width, hinge: hinge, height: content.height, band: band)
        }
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

    private func render<V: View>(_ view: V, pose: Pose, dark: Bool, settle: TimeInterval = 1.4,
                                 name: String) throws {
        let directory = try outputDirectory()
        // The simulator's own screen insets leak into a bare window, so the
        // pose's chrome is modelled in SwiftUI instead: ignore every system
        // inset, then add back exactly the rail, as a safe-area inset (which is
        // how the app's rail reaches a chart that bleeds under it).
        // A bare window can also place the root off (0, 0): read where it really
        // sits and put the pose back at the window's corner.
        let host = UIHostingController(rootView: GeometryReader { proxy in
            let origin = proxy.frame(in: .global).origin
            ZStack {
                Theme.Palette.canvas
                view
                    .safeAreaInset(edge: .trailing, spacing: 0) { Color.clear.frame(width: pose.insets.right) }
                    .safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: pose.insets.bottom) }
            }
            .frame(width: pose.window.width, height: pose.window.height, alignment: .topLeading)
            .offset(x: -origin.x, y: -origin.y)
        }
        .background(Theme.Palette.canvas)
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
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let image = UIGraphicsImageRenderer(size: pose.window, format: format).image { _ in
            host.view.drawHierarchy(in: CGRect(origin: .zero, size: pose.window), afterScreenUpdates: true)
        }
        let data = try XCTUnwrap(image.pngData())
        try data.write(to: directory.appendingPathComponent("\(name).png"))
        window.isHidden = true
    }

    // MARK: Synthetic fixtures (no real user data)

    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .current
        return c
    }

    /// Monday, December 7, noon.
    private var now: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 12))! }

    private func at(_ dayOffset: Int, hour: Int = 9, minute: Int = 0) -> Date {
        let base = calendar.date(byAdding: .day, value: dayOffset, to: calendar.startOfDay(for: now))!
        return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: base)!
    }

    private let question = "Why is my recovery 52% today?"

    private var threads: [ChatThread] {
        [
            ChatThread(id: 1, title: question, updatedAt: at(0, hour: 8, minute: 14), messageCount: 4,
                       lastPreview: "Yesterday’s strain was 17.2, your hardest day since March 9."),
            ChatThread(id: 2, title: "Should I run tomorrow?", updatedAt: at(0, hour: 7, minute: 2), messageCount: 2,
                       lastPreview: "Keep it easy: 30 minutes in zone 2."),
            ChatThread(id: 3, title: "Build me a 4 day lifting plan", updatedAt: at(-1, hour: 19, minute: 40), messageCount: 6,
                       lastPreview: "Saved a workout plan."),
            ChatThread(id: 4, title: "How did I sleep this week?", updatedAt: at(-3, hour: 21, minute: 5), messageCount: 2,
                       lastPreview: "6.8 hours on average, 90 minutes under your need."),
            ChatThread(id: 5, title: "Compare this month with last", updatedAt: at(-9, hour: 12), messageCount: 8,
                       lastPreview: "Recovery is up 3 points, strain is flat."),
        ]
    }

    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder().decode(T.self, from: Data(json.utf8))
    }

    private func conversation(sending: Bool = false, long: Bool = false) throws -> ChatView.Seed {
        let workLog = try decode(CoachWorkLog.self, """
        {"version":1,"status":"complete","duration_ms":2600,"notes":[],"tools":[
          {"id":"t1","name":"query_recovery","state":"complete","status":"ok","rows":30,"duration_ms":420},
          {"id":"t2","name":"query_sleep","state":"complete","status":"ok","rows":7,"duration_ms":310},
          {"id":"t3","name":"query_workouts","state":"complete","status":"ok","rows":2,"duration_ms":260}]}
        """)
        let chart = try decode(CoachPresentationBlock.self, """
        {"version":1,"type":"chart","fallback":"Recovery over 14 days","title":"Recovery, last 14 days",
         "labels":["Nov 24","Nov 25","Nov 26","Nov 27","Nov 28","Nov 29","Nov 30","Dec 1","Dec 2","Dec 3","Dec 4","Dec 5","Dec 6","Today"],
         "series":[{"id":"r","label":"Recovery","unit":"%","kind":"line",
           "values":[62,68,59,71,74,66,70,64,58,72,80,66,56,52]}],
         "references":[{"label":"30-day average","value":57,"unit":"%"}],"anomalies":[]}
        """)
        let answer = long ? """
        Your recovery is **52%**, a little low for you. Two things explain it:

        - Yesterday’s strain was 17.2, your hardest day since March 9.
        - You slept 6.1 of the 8.4 hours you needed.

        | Night | Hours |
        | --- | --- |
        | Sat | 7.2 |
        | Sun | 6.1 |

        Keep today easy: a walk or 30 minutes in zone 2, and an early night.
        """ : """
        Mostly the night. You slept 6.1 hours against a need of 8.4, after yesterday’s 17.2 strain, your hardest day since March 9.
        """
        return ChatView.Seed(messages: [
            ChatMessage(id: 1, role: .user, content: question, createdAt: at(0, hour: 8, minute: 10)),
            ChatMessage(id: 2, role: .assistant, content: answer, createdAt: at(0, hour: 8, minute: 11),
                        workLog: workLog, presentationBlocks: [chart]),
        ] + (long ? [ChatMessage(id: 3, role: .user, content: "What should I do instead of running?", createdAt: at(0, hour: 8, minute: 14))] : []),
                             sending: sending, tools: sending ? [
            { var done = LiveToolActivity(id: "l1", name: "query_workouts", stage: "Reading workouts")
              done.isComplete = true
              done.rows = 12
              return done }(),
            LiveToolActivity(id: "l2", name: "query_strain", stage: "Reading strain"),
        ] : [])
    }

    // MARK: Coach

    private func chat(_ seed: ChatView.Seed?, thread: Int? = 1) -> some View {
        // Bare, as the split view's detail column hosts it; a NavigationStack
        // around it here would narrow it in the portrait pose.
        ChatView(threadId: thread, initialTitle: question, seed: seed)
    }

    private func list(_ pose: Pose, highlighted: Int? = 1, threads: [ChatThread]? = nil) -> some View {
        ThreadListView(selection: .constant(nil), highlightedThreadId: highlighted, isPane: pose.regular,
                       previewThreads: threads ?? self.threads, now: now)
            .background(Theme.Palette.canvas)
    }

    private func split(_ pose: Pose, seed: ChatView.Seed?, thread: Int? = 1) -> some View {
        let listWidth = pose.hinge?.upperBound ?? 320
        return HStack(spacing: 0) {
            list(pose).frame(width: listWidth)
            chat(seed, thread: thread).frame(width: pose.content.width - listWidth)
        }
        .environment(\.paneGeometry, pose.pane)
        .environment(\.foldGeometry, pose.fold)
        .environment(\.horizontalSizeClass, pose.regular ? .regular : .compact)
    }

    private func alone<V: View>(_ pose: Pose, _ view: V) -> some View {
        view
            .environment(\.paneGeometry, pose.pane)
            .environment(\.foldGeometry, pose.fold)
            .environment(\.horizontalSizeClass, pose.regular ? .regular : .compact)
    }

    func testRenderCoach() throws {
        _ = try outputDirectory()
        let seed = try conversation()
        for dark in [false, true] {
            let suffix = dark ? "-dark" : ""
            try render(split(land, seed: seed), pose: land, dark: dark, name: "pg-coach-land\(suffix)")
            try render(alone(port, chat(seed)), pose: port, dark: dark, name: "pg-coach-port\(suffix)")
            try render(alone(outer, list(outer)), pose: outer, dark: dark, name: "pg-coach-list-outer\(suffix)")
            try render(alone(outer, chat(seed)), pose: outer, dark: dark, name: "pg-coach-chat-outer\(suffix)")
        }
        try render(alone(port, list(port)), pose: port, dark: false, name: "pg-coach-list-port")
        try render(alone(port, chat(try conversation(long: true))), pose: port, dark: false, name: "pg-coach-port-long")
        try render(split(land, seed: try conversation(sending: true)), pose: land, dark: false, name: "pg-coach-land-working")
        try render(alone(port, chat(try conversation(sending: true))), pose: port, dark: false, name: "pg-coach-port-working")
    }

    func testRenderCoachStates() throws {
        _ = try outputDirectory()
        // A new chat: no thread yet, so the opening shows.
        try render(split(land, seed: ChatView.Seed(messages: []), thread: nil), pose: land, dark: false, name: "pg-coach-land-empty")
        try render(alone(port, chat(ChatView.Seed(messages: []), thread: nil)), pose: port, dark: false, name: "pg-coach-port-empty")
        try render(alone(outer, chat(ChatView.Seed(messages: []), thread: nil)), pose: outer, dark: false, name: "pg-coach-outer-empty")
        try render(alone(outer, list(outer, threads: [])), pose: outer, dark: false, name: "pg-coach-list-empty-outer")
        try render(alone(port, list(port, threads: [])), pose: port, dark: false, name: "pg-coach-list-empty-port")
        let queued = VStack(alignment: .leading, spacing: 16) {
            QueuedMessageBubble(draft: ChatDraft(text: "And what about Friday’s lift?", images: []), isPaused: false, onRemove: {})
        }
        .padding(24)
        try render(alone(outer, queued), pose: outer, dark: false, name: "pg-coach-queued-outer")
    }

    // MARK: Streaming reply and comparison card

    /// A reply mid-stream after its narration folded into the work log, and
    /// an answer whose metric strip repeats its comparison.
    private func streamingSeed() -> ChatView.Seed {
        var workouts = LiveToolActivity(id: "w", name: "query_workouts", stage: "Reading workouts")
        workouts.isComplete = true
        workouts.rows = 35
        return ChatView.Seed(
            messages: [], sending: true, tools: [workouts],
            pendingQuestion: "How did my runs go this week?",
            notes: ["Checking your recent run data now.", "Loading your workout query tools.",
                    "Pulling your recent workouts and run splits."],
            streaming: "Three runs, 24 km in all. Your long run on Sunday was the strongest")
    }

    private func comparisonSeed() throws -> ChatView.Seed {
        let strip = try decode(CoachPresentationBlock.self, """
        {"version":1,"type":"metric_strip","fallback":"Recovery 47%, HRV 40 ms, RHR 61 bpm","metrics":[
          {"label":"Recovery","value":47,"display_value":"47%","unit":"%","direction":"down","tone":"warning"},
          {"label":"HRV","value":40,"display_value":"40","unit":"ms","direction":"up","tone":"positive"},
          {"label":"RHR","value":61,"display_value":"61","unit":"bpm","direction":"down","tone":"positive"}]}
        """)
        let comparison = try decode(CoachPresentationBlock.self, """
        {"version":1,"type":"comparison","fallback":"Today vs your 30-day average","title":"Today vs 30-day average","items":[
          {"label":"Recovery","current":47,"baseline":63,"delta":-16,"unit":"%","direction":"down"},
          {"label":"HRV","current":40,"baseline":38.3,"delta":1.7,"unit":"ms","direction":"up"},
          {"label":"RHR","current":61,"baseline":63.3,"delta":-2.3,"unit":"bpm","direction":"down"}]}
        """)
        return ChatView.Seed(messages: [
            ChatMessage(id: 1, role: .user, content: question, createdAt: at(0, hour: 8, minute: 10)),
            ChatMessage(id: 2, role: .assistant, content: "Recovery is 47%, 16 points under your average.",
                        createdAt: at(0, hour: 8, minute: 11), presentationBlocks: [strip, comparison]),
        ])
    }

    func testRenderCoachStreamFixes() throws {
        _ = try outputDirectory()
        for dark in [false, true] {
            let suffix = dark ? "-dark" : ""
            try render(alone(outer, chat(streamingSeed())), pose: outer, dark: dark, name: "fix-streaming-outer\(suffix)")
            try render(alone(outer, chat(try comparisonSeed())), pose: outer, dark: dark, name: "fix-comparison-outer\(suffix)")
        }
        try render(alone(port, chat(streamingSeed())), pose: port, dark: true, name: "fix-streaming-port-dark")
        for dark in [false, true] {
            try render(alone(outer, chat(statusSeed())), pose: outer, dark: dark,
                       name: "fix-status-outer\(dark ? "-dark" : "")")
        }
    }

    /// Coach at work: the pixel wave and one status line under the question.
    private func statusSeed() -> ChatView.Seed {
        var recovery = LiveToolActivity(id: "r", name: "query_recovery", stage: nil)
        recovery.isComplete = true
        recovery.rows = 7
        return ChatView.Seed(
            messages: [], sending: true, tools: [recovery],
            pendingQuestion: "Should I go hard today or save it for the weekend?",
            notes: ["Pulling this week’s recovery, sleep, and strain data first."],
            status: "Checking Dec 6 and Dec 8 against the next mornings…")
    }

    // MARK: Plans

    private func recovery(score: Double = 52) -> PlanRecovery {
        let scores: [Double] = [62, 70, 66, 74, 80, 66, score]
        let week = scores.enumerated().map { index, value in
            PlanRecovery.Day(date: "2026-12-0\(index + 1)", recoveryScore: value)
        }
        return PlanRecovery(today: .init(date: "2026-12-07", recoveryScore: score, band: "mid"), week: week)
    }

    private var facts: TodayFacts {
        TodayFacts(score: 52, recoveryAverage: 61, sleepHours: 6.1, sleepNeedHours: 8.4, strain: 17.2,
                   strainDay: ChartDate.parse("2026-12-06"), hardest: .since(ChartDate.parse("2026-03-09")!), hasBrief: true)
    }

    private func buildOn() throws -> PlanBuildContext {
        try decode(PlanBuildContext.self, """
        {"weeks":[{"start":"2026-11-30","is_current":true,"totals":{"run_distance_m":8000}},
                  {"start":"2026-11-23","is_current":false,"totals":{"run_distance_m":40233.6}}],
         "run_distance_by_week":[{"start":"2026-10-26","distance_m":0},{"start":"2026-11-02","distance_m":16093.44},
           {"start":"2026-11-09","distance_m":24140.16},{"start":"2026-11-16","distance_m":32186.88},
           {"start":"2026-11-23","distance_m":40233.6},{"start":"2026-11-30","distance_m":8000}],
         "records":{"longest_run":{"date":"2026-11-30","distance_m":16093.44},
                    "biggest_run_week":{"start":"2026-11-23","distance_m":40233.6}}}
        """)
    }

    /// A lifting plan, so the sample's exact words never matter.
    private func liftingPlan() throws -> WorkoutPlan {
        try decode(WorkoutPlan.self, """
        {"id":11,"title":"Lower body, heavy","tag":"strength","description":"A four day strength split.",
         "created_by":"coach","is_active":true,
         "plan":{"days":[
           {"name":"Lower body, heavy","focus":"legs","intensity":"hard","exercises":[
             {"name":"Back squat","scheme":"5x5 @ 80%","note":"Reset between reps"},
             {"name":"Romanian deadlift","scheme":"4x8","note":null},
             {"name":"Walking lunge","scheme":"3x12/leg","note":null},
             {"name":"Calf raise","scheme":"4x20","note":null}]},
           {"name":"Upper body, push","focus":"chest, shoulders","intensity":"moderate","exercises":[
             {"name":"Bench press","scheme":"4x6","note":null},
             {"name":"Overhead press","scheme":"4x8","note":null}]},
           {"name":"Active recovery","focus":"mobility","intensity":"reduced","exercises":[
             {"name":"Zone 2 bike","scheme":"30 min","note":"Keep the heart rate under 140"}]},
           {"name":"Rest","focus":null,"intensity":"rest","exercises":[]}],
          "why":"Recovery is high, so the hard leg day moved up. Target strain 14 to 16."},
         "recovery_context":{"recovery_score":84.0,"hrv_trend_pct":18.0,"note":"HRV is up 18%, a green light for a hard session."},
         "created_at":"2026-11-02T08:00:00.000Z","updated_at":"2026-11-09T08:00:00.000Z"}
        """)
    }

    private func runningPlan() throws -> WorkoutPlan {
        try decode(WorkoutPlan.self, """
        {"id":12,"title":"Half marathon build","tag":"running","description":"Eight weeks to a half marathon.",
         "created_by":"coach","is_active":false,
         "plan":{"days":[
           {"name":"Easy run","focus":"aerobic","intensity":"moderate","exercises":[
             {"name":"Easy run","scheme":"40 min","note":"Conversational pace"}]},
           {"name":"Tempo","focus":"threshold","intensity":"hard","exercises":[
             {"name":"Warm up","scheme":"10 min","note":null},
             {"name":"Tempo","scheme":"20 min","note":"Comfortably hard"},
             {"name":"Cool down","scheme":"10 min","note":null}]},
           {"name":"Rest","focus":null,"intensity":"rest","exercises":[]},
           {"name":"Long run","focus":"endurance","intensity":"hard","exercises":[
             {"name":"Long run","scheme":"10 mi","note":"Keep it easy"}]}],
          "why":"The build adds a little each week, so today’s long run stays easy."},
         "recovery_context":null,
         "created_at":"2026-11-23T08:00:00.000Z","updated_at":"2026-11-30T08:00:00.000Z"}
        """)
    }

    /// A weekly template whose days are named for weekdays, with long notes,
    /// a name with a colon and a scheme too long for the end of its line:
    /// the shape Coach writes for a race build.
    private func weeklyPlan() throws -> WorkoutPlan {
        try decode(WorkoutPlan.self, """
        {"id":13,"title":"Sub-50 10K Build (Saturday Football)","tag":"10K",
         "description":"Weekly template to run a 10K at 8:00/mi by March, built around Saturday football. Paces and distances progress by phase.",
         "created_by":"coach","is_active":true,
         "plan":{"days":[
           {"name":"Monday – Rest","intensity":"rest","exercises":[
             {"name":"Walk or mobility (hips, calves)","scheme":"1 × 20-30 min","note":"Optional; recover from football"}]},
           {"name":"Tuesday – Easy + Strength","intensity":"reduced","exercises":[
             {"name":"Easy run","scheme":"1 × 3 mi","note":"11:00-12:00/mi, heart rate under 145. Build to 4 mi in Jan, 5 mi in Feb"},
             {"name":"Runner strength: split squats, single-leg RDL, calf raises, plank","scheme":"2 × 10-12","note":"Bodyweight or light; 20 min"}]},
           {"name":"Wednesday – Quality","intensity":"hard","exercises":[
             {"name":"Warm-up jog","scheme":"1 × 10 min","note":"Easy"},
             {"name":"Phase 1 (Dec 14–Jan 10): tempo","scheme":"4 × 6 min","note":"8:45-9:00/mi, 2 min jog between"},
             {"name":"Phase 2 (Jan 11–Feb 21): alternate weeks","scheme":"3 × 10 min OR 5 × 1 mi","note":"Tempo 8:30/mi with 2 min jog; mile repeats 7:50/mi with 3 min jog"},
             {"name":"Cool-down jog","scheme":"1 × 10 min","note":null}]},
           {"name":"Thursday – Easy","intensity":"reduced","exercises":[
             {"name":"Easy run","scheme":"1 × 3-4 mi","note":"Conversational"},
             {"name":"Strides","scheme":"4 × 20 sec","note":"Relaxed and fast, full recovery between"}]},
           {"name":"Friday – Long Run","intensity":"moderate","exercises":[
             {"name":"Long run","scheme":"1 × 6 mi → 9 mi","note":"Add 1 mi every other week; cutback week every 4th"},
             {"name":"Fast finish","scheme":"last 1-2 mi @ 8:00-8:15/mi","note":"From February on"}]},
           {"name":"Saturday – Football","intensity":"hard","exercises":[
             {"name":"Football match","scheme":"1 game","note":"Counts as the week's second hard day"}]},
           {"name":"Sunday – Rest","intensity":"rest","exercises":[]}],
          "why":null},
         "recovery_context":null,
         "created_at":"2026-12-06T08:00:00.000Z","updated_at":"2026-12-06T08:00:00.000Z"}
        """)
    }

    private func plans(_ pose: Pose, saved: Bool) throws -> some View {
        let context = TodayCopyContext(locale: Locale(identifier: "en_US"), calendar: calendar)
        let all = saved ? [try runningPlan(), try liftingPlan()] : []
        return PlansScreen(plans: all, recovery: recovery(), facts: facts, buildOn: try buildOn(), miles: true, now: now,
                           pane: pose.pane, interactive: saved, context: context)
            .environment(\.foldGeometry, pose.fold)
            .environment(\.horizontalSizeClass, pose.regular ? .regular : .compact)
    }

    func testRenderPlans() throws {
        _ = try outputDirectory()
        for pose in [land, port, outer] {
            for dark in [false, true] {
                try render(plans(pose, saved: false), pose: pose, dark: dark, name: "plans-empty-\(pose.name)\(dark ? "-dark" : "")")
                try render(plans(pose, saved: true), pose: pose, dark: dark, name: "plans-saved-\(pose.name)\(dark ? "-dark" : "")")
            }
        }
    }

    private func detail(_ plan: WorkoutPlan, pose: Pose, build: PlanBuildContext?) -> some View {
        PlanDetailScreen(plan: plan, recovery: recovery(), buildOn: build, miles: true, pane: pose.pane, now: now)
            .environment(\.foldGeometry, pose.fold)
            .environment(\.horizontalSizeClass, pose.regular ? .regular : .compact)
    }

    func testRenderPlanDetail() throws {
        _ = try outputDirectory()
        let lifting = try liftingPlan()
        let running = try runningPlan()
        let build = try buildOn()
        for pose in [land, port, outer] {
            for dark in [false, true] {
                let suffix = "\(pose.name)\(dark ? "-dark" : "")"
                try render(detail(lifting, pose: pose, build: nil), pose: pose, dark: dark, settle: 0.8, name: "plan-detail-\(suffix)")
                try render(detail(running, pose: pose, build: build), pose: pose, dark: dark, settle: 1.4, name: "plan-detail-run-\(suffix)")
            }
        }
        let session = PlanSessionPage(plan: lifting, index: 0)
            .environment(\.paneGeometry, outer.pane)
        try render(session, pose: outer, dark: false, settle: 0.6, name: "plan-session-outer")
    }

    func testRenderWeeklyPlan() throws {
        _ = try outputDirectory()
        let weekly = try weeklyPlan()
        for pose in [land, port, outer] {
            for dark in [false, true] {
                let suffix = "\(pose.name)\(dark ? "-dark" : "")"
                try render(detail(weekly, pose: pose, build: nil), pose: pose, dark: dark, settle: 0.8, name: "plan-week-\(suffix)")
            }
        }
        for (index, name) in [(1, "tue"), (2, "wed"), (4, "fri")] {
            for dark in [false, true] {
                let page = PlanSessionPage(plan: weekly, index: index)
                    .environment(\.paneGeometry, outer.pane)
                try render(page, pose: outer, dark: dark, settle: 0.6, name: "plan-week-session-\(name)-outer\(dark ? "-dark" : "")")
            }
        }
    }

    // MARK: Settings

    private var summary: SettingsSummary {
        SettingsSummary(
            whoop: .connected,
            devices: [
                SettingsDeviceRow(id: "whoop", label: "Whoop", detail: "Last data Dec 7", value: "Main"),
                SettingsDeviceRow(id: "apple_health", label: "Apple Health",
                                  detail: "Reads Health on this iPhone", value: "Connect", action: .appleHealth),
                SettingsDeviceRow(id: "garmin", label: "Garmin", detail: "Last data Dec 7. Adds runs and VO2 max.", value: "Connected"),
            ],
            mainDevice: "Whoop", canChooseMainDevice: true,
            lastSync: "Today 8:21 AM",
            instructions: "“I play soccer on Thursdays. Keep answers short.”", model: "Gemini 4 Neon, High",
            notifications: .enabled,
            version: "1.4 (212)")
    }

    func testRenderSettings() throws {
        _ = try outputDirectory()
        for pose in [land, port, outer] {
            for dark in [false, true] {
                let view = SettingsContent(summary: summary, syncDetail: "Today 8:21 AM", pane: pose.pane,
                                           unit: .constant(.miles), onOpenWhatsNew: {})
                    .environment(\.foldGeometry, pose.fold)
                    .environment(\.horizontalSizeClass, pose.regular ? .regular : .compact)
                try render(view, pose: pose, dark: dark, settle: 0.6, name: "settings-\(pose.name)\(dark ? "-dark" : "")")
            }
        }
    }
}
