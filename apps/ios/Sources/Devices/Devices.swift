import Foundation

extension Notification.Name {
    /// Posted after the main device changes (or Apple Health connects), so
    /// Today and Settings reload what depends on it.
    static let coachDevicesDidChange = Notification.Name("com.georgenijo.coach.devicesDidChange")
}

/// One device of `GET /api/me/devices`.
struct ConnectedDevice: Decodable, Equatable, Identifiable {
    let id: String
    let label: String
    let connected: Bool
    /// Whether it may be the main device (the one that supplies daily metrics).
    let canBeMain: Bool
    let isMain: Bool
    /// "YYYY-MM-DD" of the newest data this device has given, if any.
    let lastDataDate: String?

    enum CodingKeys: String, CodingKey {
        case id, label, connected
        case canBeMain = "can_be_main"
        case isMain = "is_main"
        case lastDataDate = "last_data_date"
    }

    static let whoopID = "whoop"
    static let appleHealthID = "apple_health"
    static let garminID = "garmin"
}

struct ConnectedDevices: Decodable, Equatable {
    /// The effective main device id; nil when the user has none yet.
    let mainDevice: String?
    let devices: [ConnectedDevice]

    enum CodingKeys: String, CodingKey {
        case mainDevice = "main_device"
        case devices
    }

    func device(_ id: String) -> ConnectedDevice? { devices.first { $0.id == id } }
}

/// Pure presentation logic, kept out of the views for tests.
enum DevicesPresentation {
    /// The devices Settings lists, in order. Oura is not built yet.
    static let shownIDs = [ConnectedDevice.whoopID, ConnectedDevice.appleHealthID, ConnectedDevice.garminID]

    static func shown(_ devices: ConnectedDevices) -> [ConnectedDevice] {
        shownIDs.compactMap { devices.device($0) }
    }

    /// Connected devices that can be switched to as the main device.
    static func mainChoices(_ devices: ConnectedDevices) -> [ConnectedDevice] {
        shown(devices).filter { $0.connected && $0.canBeMain }
    }

    static func mainLabel(_ devices: ConnectedDevices) -> String? {
        devices.mainDevice.flatMap { devices.device($0)?.label }
    }

    /// "Main: Whoop", or "Choose your main device".
    static func summary(_ devices: ConnectedDevices) -> String {
        mainLabel(devices).map { "Main: \($0)" } ?? "Choose your main device"
    }

    static func status(_ device: ConnectedDevice) -> String {
        device.connected ? "Connected" : "Not connected"
    }

    /// The row's sentence under its name.
    static func detail(_ device: ConnectedDevice, calendar: Calendar = .current, locale: Locale = .current) -> String {
        guard device.connected else {
            switch device.id {
            case ConnectedDevice.appleHealthID: return "Allow access to Health on this iPhone to connect."
            case ConnectedDevice.garminID: return "Add your Garmin personal API key on the web to connect."
            default: return "Not connected yet."
            }
        }
        let extra = device.id == ConnectedDevice.garminID ? " Adds runs and VO2 max." : ""
        guard let last = device.lastDataDate, let text = shortDate(last, calendar: calendar, locale: locale) else {
            return "No data yet." + extra
        }
        return "Last data \(text)." + extra
    }

    static func shortDate(_ day: String, calendar: Calendar = .current, locale: Locale = .current) -> String? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var calendar = calendar
        calendar.locale = locale
        guard let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) else { return nil }
        let f = DateFormatter()
        f.locale = locale
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.setLocalizedDateFormatFromTemplate("MMMd")
        return f.string(from: date)
    }

    static func message(for error: Error) -> String {
        if case APIError.serverError(let code) = error {
            if code == 409 { return "Connect that device before making it your main device." }
            if code == 400 { return "That device can’t be your main device." }
        }
        return "Couldn’t change your main device. Check your connection and try again."
    }

    /// Whether the app should offer the "What do you wear?" choice on launch:
    /// only with the feature on, no main device, and nothing skipped.
    static func needsOnboarding(_ devices: ConnectedDevices?, skipped: Bool) -> Bool {
        guard let devices else { return false }
        return devices.mainDevice == nil && !skipped
    }

    /// Where the Today screen shows a setup prompt instead of recovery.
    static func needsSetupPrompt(_ devices: ConnectedDevices?) -> Bool {
        guard let devices else { return false }
        return devices.mainDevice == nil
    }
}

/// Remembers that the person chose "I'll do this later", so the choice isn't
/// forced on them at every launch. Today keeps a quiet prompt.
enum DeviceOnboardingState {
    private static let key = "com.georgenijo.coach.deviceOnboardingSkipped"
    static var skipped: Bool {
        get {
            #if DEBUG || COACH_LAB
            if DemoSession.isActive { return DemoSession.devices.skipped }  // never stored
            #endif
            return UserDefaults.standard.bool(forKey: key)
        }
        set {
            #if DEBUG || COACH_LAB
            if DemoSession.isActive { DemoSession.update { $0.skipped = newValue }; return }
            #endif
            UserDefaults.standard.set(newValue, forKey: key)
        }
    }
}

struct DevicesService {
    let api: APIClient

    /// The devices, or nil when the server has Multiple devices off
    /// (`MULTI_DEVICE` unset: the route answers 404). That 404 is the iOS
    /// gate: `GET /api/feature-flags` is admin-only, so ordinary accounts
    /// can't read the flag itself. Any other failure throws, so a flaky
    /// refresh doesn't hide a section that was already showing.
    func load() async throws -> ConnectedDevices? {
        do {
            return try await api.get("/api/me/devices", quietStatuses: [404])
        } catch {
            if Self.isFeatureOff(error) { return nil }
            throw error
        }
    }

    func setMain(_ id: String) async throws -> ConnectedDevices {
        struct Body: Encodable { let mainDevice: String
            enum CodingKeys: String, CodingKey { case mainDevice = "main_device" }
        }
        let updated: ConnectedDevices = try await api.put("/api/me/devices", body: Body(mainDevice: id))
        await MainActor.run { NotificationCenter.default.post(name: .coachDevicesDidChange, object: nil) }
        return updated
    }

    static func isFeatureOff(_ error: Error) -> Bool {
        if case APIError.serverError(404) = error { return true }
        return false
    }

    /// The real Health prompt and first sync. In Coach Lab's demo nothing is
    /// asked: Apple Health simply becomes connected.
    static func requestHealthAccess() async {
        #if DEBUG || COACH_LAB
        if DemoSession.isActive {
            DemoSession.update { $0.connect(ConnectedDevice.appleHealthID) }
            return
        }
        #endif
        await HealthKitService.shared.bootstrap()
    }

    /// Asks for Health access through the existing HealthKit service (which
    /// also starts the first sync), then waits for the server to see Apple
    /// Health data, because it counts Apple Health as connected only once a
    /// HealthKit row has arrived. Returns the devices as they stand.
    func connectAppleHealth(
        requestAccess: () async -> Void = DevicesService.requestHealthAccess,
        attempts: Int = 6,
        pause: Duration = .seconds(2)
    ) async throws -> ConnectedDevices? {
        await requestAccess()
        var latest = try await load()
        var tries = 1
        while let current = latest, current.device(ConnectedDevice.appleHealthID)?.connected != true, tries < attempts {
            try await Task.sleep(for: pause)
            latest = try await load()
            tries += 1
        }
        return latest
    }
}
