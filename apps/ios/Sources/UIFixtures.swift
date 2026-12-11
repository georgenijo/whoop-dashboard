#if DEBUG || COACH_LAB
import Foundation
import SwiftUI

/// Offline, synthetic API for the UI tests. Launch with `-COACH_UI_FIXTURES 1`
/// (together with `-COACH_DEBUG_TOKEN <anything>` to skip sign-in) and every
/// `APIClient` request is answered in-process, so a test drives the real
/// screens without a server, a network or anyone's data. DEBUG only, plus
/// Coach Lab, where the demo (`DemoSession`) answers from the same payloads.
/// The Coach release build compiles none of it.
///
/// `-COACH_UI_FIXTURES scale` answers the same routes with a long-time user's
/// volume of data (see `ScaleFixtures`): about 950 workouts, 35 conversations.
///
/// A fixture run is offline. Every `APIClient`, and the client log, uses the
/// stubbed session (`APIClient.defaultSession`), and `FixtureOfflineGuard`
/// refuses and records anything else sent through `URLSession.shared`.
///
/// `-COACH_UI_PROBES 1` adds what only the UI tests read: the stall and
/// gesture probes (`ui-stall`, `ui-probe-*`) and a ground's inner labels.
/// Without it a fixture run has the accessibility tree the app ships with,
/// and nothing on screen that ticks.
///
/// Nothing here is a real person's data: the names, dates and numbers are
/// made up, and there is no location.
enum UIFixtures {
    private static var setting: String? {
        #if DEBUG
        ProcessInfo.processInfo.environment["COACH_UI_FIXTURES"]
            ?? UserDefaults.standard.string(forKey: "COACH_UI_FIXTURES")
        #else
        nil  // Coach Lab's release build is switched on only by the demo.
        #endif
    }

    static var isOn: Bool { setting == "1" || setting == "scale" }
    static var isScale: Bool { setting == "scale" }

    /// The UI tests' probes are mounted: fixtures on, and `-COACH_UI_PROBES 1`.
    static var probesOn: Bool {
        #if DEBUG
        isOn && (ProcessInfo.processInfo.environment["COACH_UI_PROBES"]
            ?? UserDefaults.standard.string(forKey: "COACH_UI_PROBES")) == "1"
        #else
        false
        #endif
    }

    /// The session `APIClient` should use: stubbed when fixtures are on.
    static var session: URLSession {
        guard isOn || DemoSession.isActive else { return .shared }
        return stubbedSession
    }

    /// One session answered in-process by `FixtureProtocol`.
    static let stubbedSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FixtureProtocol.self]
        return URLSession(configuration: configuration)
    }()

    /// Call once at launch. With fixtures on, anything that still goes through
    /// `URLSession.shared` is refused and recorded instead of leaving the
    /// device (`FixtureOfflineGuard`).
    static func sealNetwork() {
        #if DEBUG
        guard isOn else { return }
        URLProtocol.registerClass(FixtureOfflineGuard.self)
        #endif
    }

    /// The JSON body for a request path, or nil for "no such route" (404).
    static func body(for path: String, query: [String: String] = [:], scale: Bool = isScale) -> String? {
        if DemoSession.isActive, let demo = DemoFixtures.body(for: path) { return demo }
        if path == "/api/threads/\(FixtureChatReply.threadId)", let answered = chatReply.thread { return answered }
        #if DEBUG
        if scale, let body = scaleBody(for: path, query: query) { return body }
        if let richer = DeviceCheckFixtures.body(for: path) { return richer }
        if let history = historyBody(for: path, query: query) { return history }
        #endif
        if let fuel = FuelFixtures.body(for: path, query: query) { return fuel }
        switch path {
        case "/api/ios/dashboard": return dashboard
        case "/api/ios/activity": return activity
        case "/api/threads": return threads
        case "/api/plans": return #"{"plans":[],"recovery":null}"#
        case "/api/me/devices": return devices
        case "/api/connectors/whoop": return whoopConnector
        case "/api/connectors/garmin-connect": return #"{"provider":"garmin_connect","status":"disconnected","mfa_pending":false}"#
        case "/api/scheduled-workouts": return #"{"from":"2026-12-07","to":"2027-01-04","rows":[]}"#
        case "/api/settings": return settings
        case "/api/me/anthropic-models": return #"{"status":"invalid_key","models":[],"recent_failure":null}"#
        case "/api/me/cursor-models": return cursorModels
        case "/api/me/chatgpt-models": return #"{"status":"not_configured","models":[]}"#
        case "/api/me/chatgpt": return #"{"status":"not_connected","source":null}"#
        case "/api/me/anthropic-key": return #"{"present":true,"masked":"sk-ant-…a1b2","fallback_available":false}"#
        case "/api/me/cursor-key": return #"{"present":true,"masked":"key_…9f3c","fallback_available":false}"#
        default:
            if path == "/api/threads/3" { return failedTurnsThread }
            if path.hasPrefix("/api/threads/") { return threadDetail }
            return nil
        }
    }

    /// `-COACH_UI_DEVICES whoop|both|none` picks the fixture account's
    /// devices: `whoop` (Whoop main, Apple Health not connected; the default),
    /// `both` (both connected, Whoop main) or `none` (nothing connected, no
    /// main device, so "What do you wear?" and the Today setup prompt show).
    private static var devicesMode: String {
        let mode = ProcessInfo.processInfo.environment["COACH_UI_DEVICES"]
            ?? UserDefaults.standard.string(forKey: "COACH_UI_DEVICES")
        return mode.flatMap { ["whoop", "both", "none"].contains($0) ? $0 : nil } ?? "whoop"
    }

    static func deviceJSON(_ id: String, _ label: String, connected: Bool, canBeMain: Bool, main: Bool, last: String?) -> String {
        let lastValue = last.map { "\"\($0)\"" } ?? "null"
        return #"{"id":"\#(id)","label":"\#(label)","connected":\#(connected),"can_be_main":\#(canBeMain),"is_main":\#(main),"last_data_date":\#(lastValue)}"#
    }

    private static var devices: String {
        func device(_ id: String, _ label: String, connected: Bool, canBeMain: Bool, main: Bool, last: String?) -> String {
            deviceJSON(id, label, connected: connected, canBeMain: canBeMain, main: main, last: last)
        }
        let mode = devicesMode
        let whoopConnected = mode != "none"
        let appleConnected = mode == "both"
        let list = [
            device("whoop", "Whoop", connected: whoopConnected, canBeMain: true, main: whoopConnected, last: whoopConnected ? "2026-12-07" : nil),
            device("garmin", "Garmin", connected: false, canBeMain: true, main: false, last: nil),
            device("apple_health", "Apple Health", connected: appleConnected, canBeMain: true, main: false, last: appleConnected ? "2026-12-06" : nil),
            device("oura", "Oura", connected: false, canBeMain: true, main: false, last: nil),
        ].joined(separator: ",")
        return #"{"main_device":\#(whoopConnected ? "\"whoop\"" : "null"),"devices":[\#(list)]}"#
    }

    #if DEBUG
    /// A metric's history (the page a figure on Today opens) and a workout
    /// (the page an Activity row opens). Every fixture account has them, the
    /// small fixtures included, so nothing on screen opens onto a failure.
    private static func historyBody(for path: String, query: [String: String]) -> String? {
        switch path {
        case "/api/ios/steps": return ScaleFixtures.steps(range: query["range"])
        case "/api/ios/recovery": return ScaleFixtures.recovery(range: query["range"])
        case "/api/ios/sleep": return ScaleFixtures.sleep(range: query["range"])
        case "/api/ios/strain": return ScaleFixtures.strain(range: query["range"])
        default:
            guard path.hasPrefix("/api/ios/workouts/") else { return nil }
            let id = String(path.dropFirst("/api/ios/workouts/".count))
            return smallWorkouts.first { $0.id == id }.map(ScaleFixtures.workoutDetail)
        }
    }

    /// The sessions the small Activity payload lists, so each row opens its
    /// workout. Keep the two in step (a test reads the payload's ids).
    private static let smallWorkouts: [ScaleFixtures.Workout] = [
        .init(id: "run-a", date: "2026-12-06", start: "2026-12-06T07:10:00", sport: "running",
              durationSec: 4260, distanceM: 8369, strain: 16.4, avgHr: 152, hasRoute: true),
        .init(id: "soc-a", date: "2026-12-06", start: "2026-12-06T17:30:00", sport: "soccer",
              durationSec: 3780, distanceM: nil, strain: 12.1, avgHr: 141, hasRoute: false),
        .init(id: "run-b", date: "2026-12-03", start: "2026-12-03T06:50:00", sport: "running",
              durationSec: 3600, distanceM: 7080, strain: 14.0, avgHr: 149, hasRoute: false),
        .init(id: "walk-a", date: "2026-12-01", start: "2026-12-01T12:15:00", sport: "walking",
              durationSec: 2280, distanceM: nil, strain: 4.6, avgHr: 98, hasRoute: false),
        .init(id: "run-c", date: "2026-11-28", start: "2026-11-28T07:05:00", sport: "running",
              durationSec: 2400, distanceM: 5000, strain: 11.0, avgHr: 146, hasRoute: false),
        .init(id: "walk-b", date: "2026-11-26", start: "2026-11-26T18:20:00", sport: "walking",
              durationSec: 1800, distanceM: nil, strain: 3.0, avgHr: 95, hasRoute: false),
    ]

    /// The routes whose payloads grow with an account's history.
    private static func scaleBody(for path: String, query: [String: String]) -> String? {
        switch path {
        case "/api/ios/dashboard": return ScaleFixtures.dashboard
        case "/api/ios/activity":
            return ScaleFixtures.activity(weeks: Int(query["weeks"] ?? "") ?? 6, before: query["before"])
        case "/api/threads": return ScaleFixtures.threads
        case "/api/plans": return ScaleFixtures.plans
        default:
            if path.hasPrefix("/api/threads/"), let id = Int(path.dropFirst("/api/threads/".count)) {
                return ScaleFixtures.threadDetail(id: id)
            }
            if path.hasPrefix("/api/ios/workouts/") {
                return ScaleFixtures.workoutDetail(id: String(path.dropFirst("/api/ios/workouts/".count)))
            }
            return nil
        }
    }
    #endif

    // MARK: Payloads

    #if DEBUG
    /// A local build bundles no notes, so the fixtures supply some: Settings
    /// then shows "What's new" as a released build does.
    static let buildNotes = BuildNotes(build: "212", commit: "f1x7ure", changes: [
        .init(sha: "f1x7ure", title: "Settings is one tap from every tab", date: "2026-12-07T09:12:00-05:00"),
        .init(sha: "f1x7ur3", title: "Choose miles or kilometers in place", date: "2026-12-06T18:40:00-05:00"),
        .init(sha: "f1x7ur2", title: "Garmin can be your main device", date: "2026-12-05T11:05:00-05:00"),
    ])
    #endif

    static let whoopConnector = """
    {"provider": "whoop", "status": "connected", "expires_at": null, "scope": null, "source": "oauth",
     "last_sync_at": "2026-12-07T13:21:00Z"}
    """

    static let dashboard = """
    {
      "data_date": "2026-12-07",
      "is_fallback": false,
      "recovery_hero": {"score": 71, "hrv_ms": 64.2, "rhr_bpm": 52, "updated_at": "2026-12-07T07:30:00Z"},
      "ai_insight": {"text": "A steady week. Keep the easy days easy.", "created_at": "2026-12-07T07:35:00Z", "is_stale": false},
      "insight_refreshing": false,
      "kpi": [],
      "prs": {},
      "recovery_trend": [
        {"date": "2026-12-01", "raw": 58, "ma7": 60, "ma30": 62},
        {"date": "2026-12-02", "raw": 66, "ma7": 61, "ma30": 62},
        {"date": "2026-12-03", "raw": 72, "ma7": 63, "ma30": 62},
        {"date": "2026-12-04", "raw": 49, "ma7": 61, "ma30": 62},
        {"date": "2026-12-05", "raw": 63, "ma7": 62, "ma30": 62},
        {"date": "2026-12-06", "raw": 69, "ma7": 63, "ma30": 62},
        {"date": "2026-12-07", "raw": 71, "ma7": 64, "ma30": 62}
      ],
      "today": {"date": "2026-12-07", "workouts": []}
    }
    """

    private static let activity = """
    {
      "today": "2026-12-07",
      "weeks": [
        {"start": "2026-12-07", "end": "2026-12-13", "is_current": true, "sessions": [],
         "totals": {"sessions": 0, "duration_sec": 0, "run_distance_m": 0}},
        {"start": "2026-11-30", "end": "2026-12-06", "is_current": false,
         "sessions": [
           {"id": "run-a", "date": "2026-12-06", "sport": "running", "duration_sec": 4260, "distance_m": 8369, "strain": 16.4},
           {"id": "soc-a", "date": "2026-12-06", "sport": "soccer", "duration_sec": 3780, "strain": 12.1},
           {"id": "run-b", "date": "2026-12-03", "sport": "running", "duration_sec": 3600, "distance_m": 7080, "strain": 14.0},
           {"id": "walk-a", "date": "2026-12-01", "sport": "walking", "duration_sec": 2280, "strain": 4.6}
         ],
         "totals": {"sessions": 4, "duration_sec": 13920, "run_distance_m": 15449},
         "recovery_avg": 64.2, "sleep_avg_hours": 6.9},
        {"start": "2026-11-23", "end": "2026-11-29", "is_current": false,
         "sessions": [
           {"id": "run-c", "date": "2026-11-28", "sport": "running", "duration_sec": 2400, "distance_m": 5000, "strain": 11.0},
           {"id": "walk-b", "date": "2026-11-26", "sport": "walking", "duration_sec": 1800, "strain": 3.0}
         ],
         "totals": {"sessions": 2, "duration_sec": 4200, "run_distance_m": 5000},
         "recovery_avg": 58.0, "sleep_avg_hours": 6.4}
      ],
      "run_distance_by_week": [
        {"start": "2026-09-21", "distance_m": 0}, {"start": "2026-09-28", "distance_m": 3200},
        {"start": "2026-10-05", "distance_m": 5100}, {"start": "2026-10-12", "distance_m": 6400},
        {"start": "2026-10-19", "distance_m": 9800}, {"start": "2026-10-26", "distance_m": 11200},
        {"start": "2026-11-02", "distance_m": 8000}, {"start": "2026-11-09", "distance_m": 7000},
        {"start": "2026-11-16", "distance_m": 9000}, {"start": "2026-11-23", "distance_m": 5000},
        {"start": "2026-11-30", "distance_m": 15449}, {"start": "2026-12-07", "distance_m": 0}
      ],
      "records": {
        "longest_run": {"workout_id": "run-a", "date": "2026-12-06", "distance_m": 8369, "previous_best_m": 8000},
        "biggest_run_week": {"start": "2026-11-30", "distance_m": 15449, "previous_best_m": 11200}
      },
      "year": {"year": 2026, "sessions": 90, "duration_sec": 250000, "run_distance_m": 180000,
               "sports": [{"sport": "walking", "sessions": 40}, {"sport": "running", "sessions": 30}],
               "previous_year_sessions": 70},
      "next_before": null
    }
    """

    /// The model choice and provider states the owner had when this was
    /// written: Cursor's Gemini 4 Neon on high reasoning, the Cursor plan out of
    /// usage, and the Anthropic key rejected.
    /// The model choice a fixture session saved; starts as the owner's.
    private static let savedChoice = FixtureModelChoice()

    private static var settings: String {
        let (model, effort) = savedChoice.value
        let prompt = (try? JSONEncoder().encode(savedChoice.instructions)).flatMap { String(data: $0, encoding: .utf8) } ?? "\"\""
        return """
        {"account_email":"alex.rivera@icloud.com","system_prompt":\(prompt),"distance_unit":"\(savedChoice.distanceUnit)","distance_unit_set":true,
         "model_pref":"\(model)","coach_effort":"\(effort)","cursor_model_params":\(savedChoice.cursorParams),"cursor_available":true}
        """
    }

    static var savedModel: String { savedChoice.value.0 }

    static var slowSettingsSave: TimeInterval? {
        let raw = ProcessInfo.processInfo.environment["COACH_UI_SLOW_SETTINGS_SAVE"]
            ?? UserDefaults.standard.string(forKey: "COACH_UI_SLOW_SETTINGS_SAVE")
        return raw.flatMap(TimeInterval.init)
    }

    /// `-COACH_UI_SIGN_IN_FAILURE apple|connection|server|rejected|storage`:
    /// the sign-in page opens on that failure. Apple's sheet cannot finish in
    /// a simulator, so this is the only way a test or a capture reaches it.
    static var signInFailure: AuthFailure? {
        #if DEBUG
        guard isOn else { return nil }
        let raw = ProcessInfo.processInfo.environment["COACH_UI_SIGN_IN_FAILURE"]
            ?? UserDefaults.standard.string(forKey: "COACH_UI_SIGN_IN_FAILURE")
        return raw.flatMap(AuthFailure.init(rawValue:))
        #else
        return nil
        #endif
    }

    /// `-COACH_UI_LOAD_FAILURE offline|server|missing` fails every read whose
    /// path starts with `-COACH_UI_LOAD_FAILURE_PATH` (default `/api/ios/`):
    /// no connection, a 500, or a 404. It is how a test or a capture reaches a
    /// page's failure state (`LoadFailureView`) without a network to cut.
    static func loadFailure(for path: String, method: String?) -> LoadFailure? {
        #if DEBUG
        guard isOn, (method ?? "GET") == "GET" else { return nil }
        func value(_ key: String) -> String? {
            ProcessInfo.processInfo.environment[key] ?? UserDefaults.standard.string(forKey: key)
        }
        let prefix = value("COACH_UI_LOAD_FAILURE_PATH") ?? "/api/ios/"
        guard path.hasPrefix(prefix) else { return nil }
        switch value("COACH_UI_LOAD_FAILURE") {
        case "offline": return .offline
        case "server": return .server
        case "missing": return .notFound
        default: return nil
        }
        #else
        return nil
        #endif
    }

    /// `-COACH_UI_CHAT_REFUSE <seconds>`: every chat request is refused as
    /// the server refuses one naming a model it hasn't saved (409
    /// `model_changed`), that many seconds after it is sent.
    static var refuseChat: TimeInterval? {
        let raw = ProcessInfo.processInfo.environment["COACH_UI_CHAT_REFUSE"]
            ?? UserDefaults.standard.string(forKey: "COACH_UI_CHAT_REFUSE")
        return raw.flatMap(TimeInterval.init)
    }

    /// `-COACH_UI_CHAT_REPLY <seconds>`: a chat request is answered, the
    /// reply streaming over that many seconds, instead of the 404 a fixture
    /// session otherwise gives a send. The conversation is then thread
    /// `FixtureChatReply.threadId`.
    static var chatReplySeconds: TimeInterval? {
        let raw = ProcessInfo.processInfo.environment["COACH_UI_CHAT_REPLY"]
            ?? UserDefaults.standard.string(forKey: "COACH_UI_CHAT_REPLY")
        return raw.flatMap(TimeInterval.init)
    }

    static let chatReply = FixtureChatReply()

    /// POST /api/settings: remember new instructions, model, reasoning or distance unit for this run, so
    /// a choice made in one screen is what the server answers everywhere.
    static func save(settings body: Data?) {
        guard let body, let sent = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else { return }
        savedChoice.update(model: sent["model_pref"] as? String, effort: sent["coach_effort"] as? String)
        if let unit = sent["distance_unit"] as? String { savedChoice.distanceUnit = unit }
        if let prompt = sent["system_prompt"] as? String { savedChoice.instructions = prompt }
        if let update = sent["cursor_model_params"] as? [String: Any],
           let model = update["model_id"] as? String, let params = update["params"] {
            savedChoice.setCursorParams(params, model: model)
        }
    }

    private static let cursorModels = """
    {"status":"ready","recent_failure":{"reason":"quota","at":"2026-12-09T15:40:00.000Z"},
     "models":[
      {"id":"gemini-4-neon","display_name":"Gemini 4 Neon","description":"Fast and thorough",
       "parameters":[{"id":"reasoning","display_name":"Reasoning","values":[
         {"value":"low","display_name":"Low"},{"value":"medium","display_name":"Medium"},{"value":"high","display_name":"High"}]}],
       "variants":[{"params":[{"id":"reasoning","value":"high"}],"display_name":"Gemini 4 Neon","description":null,"is_default":true}]},
      {"id":"composer-2.5","display_name":"Composer 2.5","description":"Cursor's own model"},
      {"id":"gpt-5.5","display_name":"GPT-5.5","description":null,
       "parameters":[{"id":"thinking","display_name":"Thinking","values":[{"value":"true"},{"value":"false"}]}],
       "variants":[{"params":[{"id":"thinking","value":"true"}],"display_name":"GPT-5.5","description":null,"is_default":true}]}
     ]}
    """

    private static let threads = """
    [
      {"id": 1, "title": "Easy week plan", "updated_at": "2026-12-07T08:00:00Z", "message_count": 4, "last_preview": "Keep the long run easy."},
      {"id": 2, "title": "Sleep and recovery", "updated_at": "2026-12-05T20:10:00Z", "message_count": 2, "last_preview": "Aim for a steady bedtime."},
      {"id": 3, "title": "Long run pacing", "updated_at": "2026-12-04T18:00:00Z", "message_count": 10, "last_preview": "This reply didn't finish."}
    ]
    """

    /// Five turns whose last two answers failed, the shape of a conversation
    /// that opened blank on the folded display. Claude answered the first
    /// three; ChatGPT then ran out of plan usage, and a later try timed out,
    /// so the transcript marks the move to ChatGPT.
    private static let failedTurnsThread: String = {
        let answer = "Keep the first half **easy** and let the second half come to you. "
        let limit = "This reply didn't finish. You've reached a ChatGPT plan usage limit. Check Usage in ChatGPT Settings. Send your message again to retry."
        let failed = "This reply didn't finish. ChatGPT took too long to answer. Send your message again to retry."
        let claude = "anthropic:claude-sonnet-5-5", chatGPT = "chatgpt:gpt-6.2-sol"
        let turns: [(String, String, String, String)] = [
            ("How should I pace a long run?", String(repeating: answer, count: 8), "complete", claude),
            ("What heart rate is easy for me?", String(repeating: answer, count: 4), "complete", claude),
            ("And on a hot day?", String(repeating: answer, count: 11), "complete", claude),
            ("Should I eat during it?", limit, "error", chatGPT),
            ("Try again: should I eat during a 90 minute run?", failed, "error", chatGPT),
        ]
        var messages: [String] = []
        for (index, turn) in turns.enumerated() {
            let minute = String(format: "%02d", index * 5)
            messages.append(#"{"id": \#(300 + index * 2), "role": "user", "content": "\#(turn.0)", "created_at": "2026-12-04T17:\#(minute):00Z"}"#)
            messages.append(#"{"id": \#(301 + index * 2), "role": "assistant", "status": "\#(turn.2)", "model": "\#(turn.3)", "content": "\#(turn.1)", "created_at": "2026-12-04T17:\#(minute):30Z"}"#)
        }
        return #"{"thread": {"id": 3, "title": "Long run pacing"}, "messages": [\#(messages.joined(separator: ","))]}"#
    }()

    private static let threadDetail = """
    {
      "thread": {"id": 1, "title": "Easy week plan"},
      "messages": [
        {"id": 1, "role": "user", "content": "Plan an easy week.", "created_at": "2026-12-07T07:50:00Z"},
        {"id": 2, "role": "assistant", "created_at": "2026-12-07T07:51:00Z",
         "content": "Keep three runs **easy**:\\n\\n- Tuesday, 40 min\\n- Thursday, 40 min\\n- Sunday, a longer one\\n\\nSleep is the lever this week."}
      ]
    }
    """
}

#if DEBUG
/// Measures how long the main thread goes without answering, so a UI test can
/// assert that a tab switch never holds it (a held main thread is what leaves
/// the tab bar's selection bubble stuck mid-animation). A helper thread posts
/// a block to the main queue every 20 ms and records how late it ran.
final class MainThreadStallProbe: @unchecked Sendable {
    static let shared = MainThreadStallProbe()
    private let lock = NSLock()
    private var stalls: [(at: CFAbsoluteTime, ms: Int)] = []
    private var started = false

    func start() {
        lock.lock(); defer { lock.unlock() }
        guard !started else { return }
        started = true
        let thread = Thread { [weak self] in
            while let self {
                let sent = CFAbsoluteTimeGetCurrent()
                let done = DispatchSemaphore(value: 0)
                DispatchQueue.main.async { done.signal() }
                done.wait()
                let late = Int((CFAbsoluteTimeGetCurrent() - sent) * 1000)
                if late >= 50 { self.record(late) }
                Thread.sleep(forTimeInterval: 0.02)
            }
        }
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    private func record(_ ms: Int) {
        lock.lock(); defer { lock.unlock() }
        stalls.append((CFAbsoluteTimeGetCurrent(), ms))
    }

    /// "worst=<ms> n=<stalls over 100 ms>" over the last `seconds`.
    func summary(last seconds: Double = 4) -> String {
        lock.lock(); defer { lock.unlock() }
        let since = CFAbsoluteTimeGetCurrent() - seconds
        let recent = stalls.filter { $0.at >= since }
        return "worst=\(recent.map(\.ms).max() ?? 0) n=\(recent.filter { $0.ms >= 100 }.count)"
    }
}

/// A one-point label the UI tests read (`ui-stall`) through the accessibility
/// tree; mounted only when the tests ask (`UIFixtures.probesOn`).
struct MainThreadStallLabel: View {
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { _ in
            Text(MainThreadStallProbe.shared.summary())
                .font(.system(size: 1))
                .foregroundStyle(.clear)
                .accessibilityIdentifier("ui-stall")
                .allowsHitTesting(false)
        }
        .onAppear { MainThreadStallProbe.shared.start() }
    }
}

#endif

/// The fixture server's saved model and reasoning; requests arrive on
/// URLSession's threads.
final class FixtureModelChoice: @unchecked Sendable {
    private let lock = NSLock()
    // The device checks' model sheet opens on a working Claude catalog.
    private var model = FixtureModelChoice.deviceChecksOn ? "anthropic:claude-fable-5-2" : "cursor:gemini-4-neon"
    private var effort = FixtureModelChoice.deviceChecksOn ? "medium" : "high"

    /// The device checks exist only in DEBUG builds; the Coach Lab Release build has none.
    private static var deviceChecksOn: Bool {
        #if DEBUG
        DeviceCheckFixtures.isOn
        #else
        false
        #endif
    }

    var value: (String, String) { lock.withLock { (model, effort) } }

    private var unit = "mi"
    /// The distance unit a fixture session saved; starts as miles.
    var distanceUnit: String {
        get { lock.withLock { unit } }
        set { lock.withLock { unit = newValue } }
    }

    private var prompt = ""
    /// The instructions a fixture session saved; starts empty.
    var instructions: String {
        get { lock.withLock { prompt } }
        set { lock.withLock { prompt = newValue } }
    }

    private var cursor: [String: Any] = [:]
    /// The reasoning a fixture session chose for its Cursor models, as the
    /// settings payload's `cursor_model_params` JSON; starts empty.
    var cursorParams: String {
        lock.withLock {
            (try? JSONSerialization.data(withJSONObject: cursor)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        }
    }

    func setCursorParams(_ params: Any, model: String) {
        lock.withLock { cursor[model] = params }
    }

    func update(model: String?, effort: String?) {
        lock.withLock {
            if let model { self.model = model }
            if let effort { self.effort = effort }
        }
    }
}

/// The one conversation a fixture session answers (`-COACH_UI_CHAT_REPLY`):
/// the question as it was sent, and a made-up answer to it.
final class FixtureChatReply: @unchecked Sendable {
    static let threadId = 900
    static let answer = "Recovery is **high** today, 7 above your 30-day average, so this is a day you can train.\n\n"
        + "- Keep the session you planned\n- Sleep is the reading still missing\n\n"
        + "Check back once last night is recorded."

    private let lock = NSLock()
    private var question: String?

    /// POST /api/chat: remember what was asked.
    func ask(_ body: Data?) {
        guard let body, let sent = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let messages = sent["messages"] as? [[String: Any]],
              let content = messages.last?["content"] as? String else { return }
        lock.withLock { question = content }
    }

    /// The answered conversation as history returns it; nil before a question.
    var thread: String? {
        guard let question = lock.withLock({ question }) else { return nil }
        let detail: [String: Any] = [
            "thread": ["id": Self.threadId, "title": "Today's review"] as [String: Any],
            "messages": [
                ["id": 9001, "role": "user", "content": question, "created_at": "2026-12-10T08:00:00Z"],
                ["id": 9002, "role": "assistant", "content": Self.answer, "created_at": "2026-12-10T08:00:20Z",
                 "work_log": Self.workLog],
            ],
        ]
        return (try? JSONSerialization.data(withJSONObject: detail)).map { String(decoding: $0, as: UTF8.self) }
    }

    /// What the reply read and said while it worked, as the server stores it.
    /// Besides the three week-long reads it has the shapes that once broke the
    /// opened rows: a read counted in a unit that is its own topic ("23 daily
    /// snapshots"), a read with no count, and an action.
    static var workLog: [String: Any] {
        [
            "version": 1, "status": "complete", "duration_ms": 25_000,
            "notes": ["Pulling this week’s recovery, sleep and strain first.", "Reading 7 nights of sleep timing…",
                      "Checking Dec 6 and Dec 8 against the next mornings…"],
            "tools": tools.map { tool -> [String: Any] in
                var activity: [String: Any] = ["id": tool.id, "name": tool.name, "state": "complete", "status": "ok",
                                               "duration_ms": 400, "notes_before": tool.notesBefore]
                activity["rows"] = tool.rows
                if let digest = tool.digest { activity["digest"] = digest }
                return activity
            },
        ]
    }

    /// The calls the fixture reply makes, in order, with how many notes
    /// Coach had said before each.
    static let tools: [(id: String, name: String, notesBefore: Int, rows: Int?, digest: [String: Any]?)] = [
        ("fx-recovery", "query_recovery", 1, 7, digests["query_recovery"]),
        ("fx-sleep", "query_sleep", 2, 7, digests["query_sleep"]),
        ("fx-strain", "query_strain", 3, 7, digests["query_strain"]),
        ("fx-snapshot", "query_daily_snapshot", 3, 23,
         ["range": ["start": "2026-12-04", "end": "2026-12-11"],
          "summary": "Recovery averaged 60%, sleep 7h 10m, strain 8.3, 3 workouts."]),
        ("fx-plans", "query_workout_plans", 3, nil,
         ["summary": "2 saved plans, active: Sub-2:11 Half Marathon Build (Soccer Sundays)."]),
        ("fx-save-plan", "save_workout_plan", 3, nil, nil),
    ]

    /// The week the fixture reply read: Dec 4 to Dec 10 2026.
    static let range: [String: Any] = ["start": "2026-12-04", "end": "2026-12-10"]

    /// What each fixture call found, as the server digests it: the figures
    /// are the series' own (the average and the highest day are computed
    /// from the values below, not written by hand).
    static let digests: [String: [String: Any]] = [
        "query_recovery": digest(label: "Recovery", unit: "%", values: [61, 72, 58, 80, 44, 69, 77]),
        "query_sleep": digest(label: "Sleep", unit: "h", values: [7.4, 6.2, 8.1, 5.9, 7.0, 7.7, 6.8]),
        "query_strain": digest(label: "Strain", unit: nil, values: [9.7, 14.2, 11.8, 20.5, 6.1, 10.3, 12.9]),
    ]

    static func digest(label: String, unit: String?, values: [Double]) -> [String: Any] {
        let days = (4...10).map { "2026-12-" + String(format: "%02d", $0) }
        let average = values.reduce(0, +) / Double(values.count)
        let top = values.enumerated().max { $0.element < $1.element } ?? (0, 0)
        func number(_ value: Double) -> String { String(format: "%.1f", value).replacingOccurrences(of: ".0", with: "") }
        let points = zip(days, values).map { ["date": $0, "value": $1] as [String: Any] }
        let name = ["Dec 4", "Dec 5", "Dec 6", "Dec 7", "Dec 8", "Dec 9", "Dec 10"][top.offset]
        var series: [String: Any] = ["label": label, "points": points]
        if let unit { series["unit"] = unit }
        return ["range": range,
                "summary": "Averaged \(number(average)). Highest \(number(top.element)) on \(name).",
                "series": series]
    }

    /// The reply as server-sent events: what Coach is doing, the answer in pieces, then `done`.
    static var events: [String] {
        func event(_ name: String, _ payload: [String: Any]) -> String {
            let data = (try? JSONSerialization.data(withJSONObject: payload)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
            return "event: \(name)\ndata: \(data)\n\n"
        }
        let words = answer.split(separator: " ", omittingEmptySubsequences: false)
        let pieces = stride(from: 0, to: words.count, by: 4).map { start in
            words[start ..< min(start + 4, words.count)].joined(separator: " ") + (start + 4 < words.count ? " " : "")
        }
        // Coach says what it is doing while it reads (each `status` the whole
        // line so far), then answers.
        let work: [String] = [
            event("status", ["text": "Pulling this week’s recovery,"]),
            event("status", ["text": "Pulling this week’s recovery, sleep and strain first."]),
            event("tool_use_start", ["id": "fx-recovery", "name": "query_recovery", "input": [String: Any](), "range": range]),
            event("tool_use_end", ["id": "fx-recovery", "name": "query_recovery", "duration_ms": 420, "rows": 7, "status": "ok",
                                   "digest": digests["query_recovery"] ?? [:]]),
            event("status", ["text": "Reading 7 nights of sleep timing…"]),
            event("tool_use_start", ["id": "fx-sleep", "name": "query_sleep", "input": [String: Any](), "range": range]),
            event("tool_use_end", ["id": "fx-sleep", "name": "query_sleep", "duration_ms": 380, "rows": 7, "status": "ok",
                                   "digest": digests["query_sleep"] ?? [:]]),
            event("status", ["text": "Checking Dec 6 and Dec 8 against the next mornings…"]),
            event("tool_use_start", ["id": "fx-strain", "name": "query_strain", "input": [String: Any](), "range": range]),
            event("tool_use_end", ["id": "fx-strain", "name": "query_strain", "duration_ms": 350, "rows": 7, "status": "ok",
                                   "digest": digests["query_strain"] ?? [:]]),
        ] + tools.dropFirst(3).flatMap { tool -> [String] in
            var start: [String: Any] = ["id": tool.id, "name": tool.name, "input": [String: Any]()]
            if let range = tool.digest?["range"] { start["range"] = range }
            var end: [String: Any] = ["id": tool.id, "name": tool.name, "duration_ms": 300, "status": "ok"]
            end["rows"] = tool.rows
            end["digest"] = tool.digest
            return [event("tool_use_start", start), event("tool_use_end", end)]
        }
        return work + pieces.map { event("text_delta", ["text": $0]) }
            + [event("done", ["reply": answer, "work_log": workLog])]
    }
}

/// The titles a fixture session gave its threads, so a rename shows in the
/// list and is still there when the list reloads.
final class FixtureThreadTitles: @unchecked Sendable {
    private let lock = NSLock()
    private var titles: [Int: String] = [:]

    var all: [Int: String] { lock.withLock { titles } }

    func set(_ title: String, for thread: Int) {
        lock.withLock { titles[thread] = title }
    }

    func removeAll() {
        lock.withLock { titles.removeAll() }
    }
}

extension UIFixtures {
    static let threadTitles = FixtureThreadTitles()

    private static func threadId(in path: String) -> Int? {
        path.hasPrefix("/api/threads/") ? Int(path.dropFirst("/api/threads/".count)) : nil
    }

    private static func encoded(_ object: Any) -> String? {
        (try? JSONSerialization.data(withJSONObject: object)).map { String(decoding: $0, as: UTF8.self) }
    }

    /// PATCH /api/threads/<id>: remembers the title and answers as the
    /// server does. Nil for any other path or a body without a title.
    static func rename(path: String, body: Data?) -> String? {
        guard let id = threadId(in: path), let body,
              let sent = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let title = sent["title"] as? String else { return nil }
        threadTitles.set(title, for: id)
        return encoded(["thread": ["id": id, "title": title]])
    }

    /// The thread list, or one thread, with this session's renames applied.
    static func renamed(_ body: String?, path: String) -> String? {
        let titles = threadTitles.all
        guard !titles.isEmpty, let body, path == "/api/threads" || threadId(in: path) != nil,
              let parsed = try? JSONSerialization.jsonObject(with: Data(body.utf8)) else { return body }
        if var list = parsed as? [[String: Any]] {
            for index in list.indices {
                if let id = list[index]["id"] as? Int, let title = titles[id] { list[index]["title"] = title }
            }
            return encoded(list) ?? body
        }
        if var detail = parsed as? [String: Any], var thread = detail["thread"] as? [String: Any],
           let id = thread["id"] as? Int, let title = titles[id] {
            thread["title"] = title
            detail["thread"] = thread
            return encoded(detail) ?? body
        }
        return body
    }
}

final class FixtureProtocol: URLProtocol {
    static let clientLogPath = "/api/log/client"

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    /// A request's body: URLSession hands a protocol a stream, not `httpBody`.
    private static func bodyData(of request: URLRequest) -> Data? {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: buffer.count)
            if read <= 0 { break }
            data.append(buffer, count: read)
        }
        return data
    }

    /// The device checks' simulated latency; only a DEBUG run has one.
    private static var deviceCheckLatency: TimeInterval? {
        #if DEBUG
        DeviceCheckFixtures.isOn ? DeviceCheckFixtures.latency : nil
        #else
        nil
        #endif
    }

    override func startLoading() {
        let path = request.url?.path ?? ""
        let query = Dictionary(
            (URLComponents(url: request.url ?? URL(string: "https://fixture.invalid")!, resolvingAgainstBaseURL: false)?
                .queryItems ?? []).map { ($0.name, $0.value ?? "") },
            uniquingKeysWith: { first, _ in first })
        if path == FixtureProtocol.clientLogPath {
            // The client log has nowhere to go offline: accepted and dropped.
            let response = HTTPURLResponse(url: request.url ?? URL(string: "https://fixture.invalid")!,
                                           statusCode: 204, httpVersion: "HTTP/1.1", headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        if let failure = UIFixtures.loadFailure(for: path, method: request.httpMethod) {
            if failure == .offline {
                client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            } else {
                let response = HTTPURLResponse(url: request.url ?? URL(string: "https://fixture.invalid")!,
                                               statusCode: failure == .notFound ? 404 : 500, httpVersion: "HTTP/1.1",
                                               headerFields: ["Content-Type": "application/json"])!
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: Data("{}".utf8))
                client?.urlProtocolDidFinishLoading(self)
            }
            return
        }
        if request.httpMethod == "POST", path == "/api/settings" { UIFixtures.save(settings: Self.bodyData(of: request)) }
        if request.httpMethod == "POST" {
            // What a check can read back from the simulator's log: each write,
            // and the saved model a chat request would run on.
            let sent = Self.bodyData(of: request).map { String(decoding: $0.prefix(160), as: UTF8.self) } ?? ""
            NSLog("CoachFixture POST %@ saved_model=%@ body=%@", path, UIFixtures.savedModel, sent)
        }
        var body = UIFixtures.renamed(UIFixtures.body(for: path, query: query), path: path)
        var status = body == nil ? 404 : 200
        if request.httpMethod == "PATCH", let saved = UIFixtures.rename(path: path, body: Self.bodyData(of: request)) {
            body = saved
            status = 200
        }
        if request.httpMethod == "PUT", path == "/api/fuel/profile" {
            body = FuelFixtures.saveProfile(Self.bodyData(of: request))
            status = body == nil ? 400 : 200
        }
        if DemoSession.isActive, request.httpMethod == "PUT", path == "/api/me/devices" {
            // Switching the main device in the demo.
            (status, body) = DemoFixtures.putDevices(body: Self.bodyData(of: request))
        }
        let url = request.url ?? URL(string: "https://fixture.invalid")!
        let answer = { [weak self] in
            guard let self else { return }
            let response = HTTPURLResponse(
                url: url, statusCode: status, httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"])!
            self.client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            self.client?.urlProtocol(self, didLoad: Data((body ?? #"{"error":"not found"}"#).utf8))
            self.client?.urlProtocolDidFinishLoading(self)
        }
        if request.httpMethod == "POST", path == "/api/chat", let seconds = UIFixtures.chatReplySeconds {
            UIFixtures.chatReply.ask(Self.bodyData(of: request))
            let response = HTTPURLResponse(
                url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "text/event-stream", "x-thread-id": String(FixtureChatReply.threadId)])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            let events = FixtureChatReply.events
            for (index, event) in events.enumerated() {
                let last = index == events.count - 1
                DispatchQueue.global().asyncAfter(deadline: .now() + seconds * Double(index + 1) / Double(events.count)) { [weak self] in
                    guard let self else { return }
                    self.client?.urlProtocol(self, didLoad: Data(event.utf8))
                    if last { self.client?.urlProtocolDidFinishLoading(self) }
                }
            }
        } else if request.httpMethod == "POST", path == "/api/chat", let delay = UIFixtures.refuseChat {
            let refuse = { [weak self] in
                guard let self else { return }
                let response = HTTPURLResponse(
                    url: url, statusCode: 409, httpVersion: "HTTP/1.1",
                    headerFields: ["Content-Type": "application/json"])!
                self.client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                self.client?.urlProtocol(self, didLoad: Data(#"{"error":"Your model changed while sending; check it and send again.","code":"model_changed"}"#.utf8))
                self.client?.urlProtocolDidFinishLoading(self)
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + delay, execute: refuse)
        } else if request.httpMethod == "POST", path == "/api/settings", let delay = UIFixtures.slowSettingsSave {
            // `-COACH_UI_SLOW_SETTINGS_SAVE <seconds>`: a model change that
            // takes a while to save, to see a message wait for it.
            DispatchQueue.global().asyncAfter(deadline: .now() + delay, execute: answer)
        } else if request.httpMethod == "POST", path == "/api/fuel/estimate" {
            // The estimate streams a line at a time, as the server does.
            let response = HTTPURLResponse(
                url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "text/event-stream"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            let events = FuelFixtures.estimateEvents
            for (index, event) in events.enumerated() {
                DispatchQueue.global().asyncAfter(deadline: .now() + 1.2 * Double(index + 1)) { [weak self] in
                    guard let self else { return }
                    self.client?.urlProtocol(self, didLoad: Data(event.utf8))
                    if index == events.count - 1 { self.client?.urlProtocolDidFinishLoading(self) }
                }
            }
        } else if let latency = Self.deviceCheckLatency {
            DispatchQueue.global().asyncAfter(deadline: .now() + latency, execute: answer)
        } else {
            answer()
        }
    }

    override func stopLoading() {}
}

#if DEBUG
/// Keeps a fixture run offline and proves it. Registered for
/// `URLSession.shared` while fixtures are on (`UIFixtures.sealNetwork`): a
/// request that was not routed to the stubbed session is refused as if there
/// were no connection, and noted in `blocked` and in the log
/// ("CoachFixture blocked …"), so a leak is seen instead of reaching a server.
final class FixtureOfflineGuard: URLProtocol {
    private static let lock = NSLock()
    private static var requests: [String] = []

    /// What was refused so far, as "METHOD host/path", oldest first.
    static var blocked: [String] { lock.withLock { requests } }

    static func reset() { lock.withLock { requests = [] } }

    override class func canInit(with request: URLRequest) -> Bool {
        guard let scheme = request.url?.scheme?.lowercased() else { return false }
        return scheme == "http" || scheme == "https"
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let entry = "\(request.httpMethod ?? "GET") \(request.url?.host ?? "")\(request.url?.path ?? "")"
        Self.lock.withLock { Self.requests.append(entry) }
        NSLog("CoachFixture blocked %@", entry)
        client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
    }

    override func stopLoading() {}
}
#endif
#endif
