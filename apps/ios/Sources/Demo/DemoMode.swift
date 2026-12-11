#if DEBUG || COACH_LAB
import Foundation
import SwiftUI

// Coach Lab's demo: a walk through the new-user flow ("What do you wear?",
// setup prompts, Today, Settings → Devices) with fake data and no sign-in.
// Everything the demo needs lives under `#if DEBUG || COACH_LAB`, so the Coach
// release build compiles none of it (CI.md, "Coach Lab").

extension Notification.Name {
    /// Settings → "Leave demo": the app returns to the sign-in screen.
    static let coachDemoExit = Notification.Name("com.georgenijo.coach.demoExit")
}

/// The fake account's devices, kept in memory for one demo session.
struct DemoDevices: Equatable {
    var main: String?
    var connected: Set<String> = []
    /// "I’ll do this later" was chosen (the real one is a stored flag).
    var skipped = false

    /// A brand-new person: nothing connected, no main device.
    static let new = DemoDevices()

    /// Onboarding's choice: the device is connected and becomes the main one.
    mutating func choose(_ id: String) {
        connected.insert(id)
        main = id
    }

    /// Connecting from Settings: the first device connected becomes the main one.
    mutating func connect(_ id: String) {
        connected.insert(id)
        if main == nil { main = id }
    }

    /// PUT /api/me/devices as the server answers it: 200, 409 when the device
    /// isn't connected, 400 when it can't be a main device.
    mutating func setMain(_ id: String) -> Int {
        guard id == ConnectedDevice.whoopID || id == ConnectedDevice.appleHealthID || id == ConnectedDevice.garminID
        else { return 400 }
        guard connected.contains(id) else { return 409 }
        main = id
        return 200
    }
}

/// The demo's session state. Not active until `start()`; `end()` forgets everything.
enum DemoSession {
    private final class Box: @unchecked Sendable {
        let lock = NSLock()
        var devices: DemoDevices?
    }

    private static let box = Box()

    static var isActive: Bool { box.lock.withLock { box.devices != nil } }

    /// Begins a demo as a brand-new person. Only Coach Lab has one: any other
    /// build refuses, so a stray call can never put Coach on fake data.
    @discardableResult
    static func start(isLab: Bool = BuildVariant.isLab) -> Bool {
        guard isLab else { return false }
        box.lock.withLock { box.devices = .new }
        return true
    }

    static func end() { box.lock.withLock { box.devices = nil } }

    /// The current devices; `.new` outside a demo.
    static var devices: DemoDevices { box.lock.withLock { box.devices ?? .new } }

    /// Changes the devices if a demo is running.
    @discardableResult
    static func update<T>(_ change: (inout DemoDevices) -> T) -> T? {
        box.lock.withLock {
            guard var current = box.devices else { return nil }
            let result = change(&current)
            box.devices = current
            return result
        }
    }

    /// Settings' "Leave demo".
    static func requestExit() {
        NotificationCenter.default.post(name: .coachDemoExit, object: nil)
    }
}

/// The in-process server's answers that depend on the demo's state.
enum DemoFixtures {
    static func body(for path: String, query: [String: String] = [:]) -> String? {
        switch path {
        case "/api/me/devices": return devicesJSON(DemoSession.devices)
        case "/api/ios/dashboard": return dashboardJSON(main: DemoSession.devices.main)
        case "/api/ios/sleep": return sleepJSON(days: query["range"] == "90d" ? 90 : 30)
        case "/api/ios/strain": return strainJSON(days: query["range"] == "90d" ? 90 : 30)
        default: return nil
        }
    }

    /// The dashboard fixture's "today": the demo's series end on it.
    static let today = "2026-12-07"

    /// `count` day keys ending on `today`, oldest first.
    static func dayKeys(_ count: Int) -> [String] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.calendar = calendar
        format.timeZone = calendar.timeZone
        format.dateFormat = "yyyy-MM-dd"
        guard let end = format.date(from: today) else { return [] }
        return (0..<count).reversed().compactMap { back in
            calendar.date(byAdding: .day, value: -back, to: end).map(format.string(from:))
        }
    }

    /// A made-up series: `value(i)` for each day, as `{"date", <key>, "ma7"}` points.
    private static func points(_ count: Int, key: String, _ value: (Int) -> Double) -> String {
        dayKeys(count).enumerated().map { index, day in
            #"{"date":"\#(day)","\#(key)":\#(String(format: "%.1f", value(index))),"ma7":null}"#
        }.joined(separator: ",")
    }

    /// `GET /api/ios/sleep`: hours in bed a night, for the Sleep page and
    /// the ridge behind recovery on Today. Fake, like everything in the demo.
    static func sleepJSON(days: Int) -> String {
        let hours = points(days, key: "raw_hours") { 7.3 + 0.8 * sin(Double($0) / 3.1) + 0.4 * cos(Double($0) * 1.7) }
        let performance = points(days, key: "raw") { 82 + 9 * sin(Double($0) / 3.1) + 4 * cos(Double($0) * 1.7) }
        return #"{"range_label":"\#(days) days","kpi":[],"latest_sleep":null,"duration_trend":[\#(hours)],"performance_trend":[\#(performance)]}"#
    }

    /// `GET /api/ios/strain`: day strain, for the Strain page and the ridge
    /// behind sleep on Today.
    static func strainJSON(days: Int) -> String {
        let strain = points(days, key: "raw") { min(19, max(3, 10.5 + 4.5 * sin(Double($0) / 2.3 + 1) + 2.5 * cos(Double($0) * 1.3))) }
        let heartRate = points(days, key: "raw") { 64 + 5 * sin(Double($0) / 2.3 + 1) }
        let today = #"{"date":"\#(Self.today)","total_kilojoule":null,"total_kcal":null,"avg_hr":null,"max_hr":null,"workout_count":0,"workouts":[]}"#
        return #"{"range_label":"\#(days) days","kpi":[],"today":\#(today),"strain_trend":[\#(strain)],"avg_hr_trend":[\#(heartRate)]}"#
    }

    static func devicesJSON(_ state: DemoDevices) -> String {
        func device(_ id: String, _ label: String, canBeMain: Bool) -> String {
            let connected = state.connected.contains(id)
            return UIFixtures.deviceJSON(
                id, label, connected: connected, canBeMain: canBeMain, main: state.main == id,
                last: connected ? "2026-12-07" : nil)
        }
        let list = [
            device(ConnectedDevice.whoopID, "Whoop", canBeMain: true),
            device(ConnectedDevice.garminID, "Garmin", canBeMain: true),
            device(ConnectedDevice.appleHealthID, "Apple Health", canBeMain: true),
            device("oura", "Oura", canBeMain: true),
        ].joined(separator: ",")
        let main = state.main.map { "\"\($0)\"" } ?? "null"
        return #"{"main_device":\#(main),"devices":[\#(list)]}"#
    }

    /// Whoop (or nothing yet) shows the stock fixture, a recovery score of 71.
    /// Garmin shows the same score with the note the server sends for one
    /// Coach calculated. Apple Health is a watch in its first days: HRV and
    /// resting heart rate, and no recovery score or trend until Coach has a
    /// baseline to calculate one from.
    static func dashboardJSON(main: String?) -> String {
        guard main == ConnectedDevice.appleHealthID || main == ConnectedDevice.garminID,
              let data = UIFixtures.dashboard.data(using: .utf8),
              var root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              var hero = root["recovery_hero"] as? [String: Any]
        else { return UIFixtures.dashboard }
        if main == ConnectedDevice.garminID {
            hero["score_note"] = "Calculated by Coach from Garmin."
        } else {
            hero["score"] = NSNull()
            root["recovery_trend"] = [Any]()
        }
        root["recovery_hero"] = hero
        guard let out = try? JSONSerialization.data(withJSONObject: root),
              let text = String(data: out, encoding: .utf8)
        else { return UIFixtures.dashboard }
        return text
    }

    /// PUT /api/me/devices: the status and body the server would send.
    static func putDevices(body: Data?) -> (Int, String?) {
        guard let body,
              let sent = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let id = sent["main_device"] as? String
        else { return (400, #"{"error":"main_device required"}"#) }
        let status = DemoSession.update { $0.setMain(id) } ?? 404
        guard status == 200 else { return (status, #"{"error":"cannot set main device"}"#) }
        return (200, devicesJSON(DemoSession.devices))
    }
}

/// The onboarding's actions in the demo. Nothing real happens (no Whoop
/// sign-in, no Health prompt, no request): each choice only changes the demo's
/// in-memory devices, so Today and Settings then show the choice.
struct DemoDeviceOnboardingActions: DeviceOnboardingActions {
    private let preview = PreviewDeviceOnboardingActions()

    func connectWhoop() async -> DeviceOnboardingOutcome {
        DemoSession.update { $0.choose(ConnectedDevice.whoopID) }
        return await preview.connectWhoop()
    }

    /// Unlike the preview, which stops at "no data yet", the demo behaves as a
    /// watch whose data has arrived: connected, and the main device.
    func connectAppleHealth() async -> DeviceOnboardingOutcome {
        DemoSession.update { $0.choose(ConnectedDevice.appleHealthID) }
        return .finished
    }

    /// The key-entry screen accepts any text and sends nothing: Garmin becomes
    /// connected and the main device, as if the key had been accepted.
    func connectGarmin(key: String) async -> DeviceOnboardingOutcome {
        DemoSession.update { $0.choose(ConnectedDevice.garminID) }
        return .finished
    }

    func later() {
        DemoSession.update { $0.skipped = true }
    }
}

/// A small, persistent label so a demo is never mistaken for the real account.
struct DemoBadge: View {
    var body: some View {
        Text("Demo — fake data")
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(Capsule().fill(Color.orange.opacity(0.9)))
            .allowsHitTesting(false)
            .accessibilityIdentifier("demo-badge")
    }
}
#endif
