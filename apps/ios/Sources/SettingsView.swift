import SwiftUI
import UserNotifications

/// Pure text for the Settings rows, kept out of the view for tests.
enum SettingsFormat {
    /// The ChatGPT row's sentence for this account's own plan connection.
    static func chatGPTDetail(_ health: CoachProviderHealth) -> String {
        switch health {
        case .ready: return "Uses your ChatGPT plan"
        case .notConfigured: return "Sign in with your ChatGPT account to use your plan"
        case .reauthorizationRequired: return "Reconnect to keep using your plan"
        case .outOfUsage: return "Your ChatGPT plan is out of usage"
        case .keyRejected: return "Reconnect to keep using your plan"
        case .unavailable: return "ChatGPT models are temporarily unavailable"
        }
    }

    /// The ChatGPT row's value. The row opens a page, so it states where
    /// things stand; the verb "Connect" is kept for rows that act in place.
    static func chatGPTValue(_ health: CoachProviderHealth) -> String {
        health == .notConfigured ? "Not connected" : health.title
    }

    /// One quoted line of the saved instructions, or nil when there are none.
    static func instructionsPreview(_ text: String, limit: Int = 90) -> String? {
        let collapsed = text
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard !collapsed.isEmpty else { return nil }
        if collapsed.count <= limit { return "“\(collapsed)”" }
        let cut = collapsed.prefix(limit).trimmingCharacters(in: .whitespaces)
        return "“\(cut)…”"
    }

    /// "Today 8:21 AM", "Yesterday 6:40 PM" or "Nov 9, 8:21 AM".
    static func syncTime(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        let time = date.formatted(.dateTime.hour().minute())
        if calendar.isDate(date, inSameDayAs: now) { return "Today \(time)" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: now)),
           calendar.isDate(date, inSameDayAs: yesterday) {
            return "Yesterday \(time)"
        }
        return "\(date.formatted(.dateTime.month(.abbreviated).day())), \(time)"
    }

    static func modelLabel(model: String, effort: String?) -> String {
        guard let effort, !effort.isEmpty else { return model }
        return "\(model), \(effort)"
    }

    enum NotificationState: Equatable {
        case unknown, enabled, disabled, notAsked

        init(_ status: UNAuthorizationStatus) {
            switch status {
            case .authorized, .provisional, .ephemeral: self = .enabled
            case .denied: self = .disabled
            case .notDetermined: self = .notAsked
            @unknown default: self = .unknown
            }
        }

        var label: String {
            switch self {
            case .enabled: return "On"
            case .disabled: return "Off"
            case .notAsked: return "Turn on"
            case .unknown: return ""
            }
        }

        var detail: String {
            switch self {
            case .enabled: return "Coach can notify you when an answer finishes in the background."
            case .disabled: return "Turned off in iOS Settings. Coach cannot notify you."
            case .notAsked: return "Let Coach notify you when an answer finishes in the background."
            case .unknown: return "Coach can notify you when an answer finishes in the background."
            }
        }
    }

    /// "Connected", "Reconnect needed" or "Not connected" for a connector.
    static func connectionLabel(_ status: WhoopConnectorStatus?) -> String {
        switch status {
        case .connected: return "Connected"
        case .needsReconnect: return "Reconnect needed"
        case .disconnected: return "Not connected"
        case nil: return ""
        }
    }

    /// The Devices rows: one per device the server lists, each with what it
    /// is to this account and the one thing tapping it does. The main device
    /// says "Main"; a device that isn't connected says its verb (`connectVerb`); a Whoop
    /// whose sign-in lapsed says so, since the device list still counts it as
    /// connected.
    ///
    /// `healthAsked`: iOS has already shown its Health access sheet. It shows
    /// it once and never says whether reading was allowed, so from then on an
    /// Apple Health with no data points at the Health app instead of asking.
    /// The verb on a device that isn't connected. Garmin's is "Add key",
    /// which is what its sheet does: "Garmin" beside "Connect" reads as
    /// Garmin Connect, the name of Garmin's own service.
    static func connectVerb(_ deviceID: String) -> String {
        deviceID == ConnectedDevice.garminID ? "Add key" : "Connect"
    }

    static func deviceRows(_ devices: ConnectedDevices, whoop: WhoopConnectorStatus?,
                           healthAsked: Bool = false) -> [SettingsDeviceRow] {
        DevicesPresentation.shown(devices).map { device in
            let lapsed = device.id == ConnectedDevice.whoopID && whoop == .needsReconnect
            let healthPending = device.id == ConnectedDevice.appleHealthID && !device.connected && healthAsked
            let value = lapsed ? connectionLabel(whoop)
                : healthPending ? "Open Health"
                : !device.connected ? connectVerb(device.id)
                : device.isMain ? "Main" : "Connected"
            let action: SettingsDeviceRow.Action
            // Beside a value that already says "Connect", the sentence says
            // only what connecting uses, short enough for one line.
            var detail = DevicesPresentation.detail(device)
            switch device.id {
            case ConnectedDevice.whoopID:
                action = .whoop
            case ConnectedDevice.garminID:
                action = .garminKey
                detail = device.connected
                    ? DevicesPresentation.detail(device, adding: ["Tap to replace the key"])
                    : "Uses your Garmin personal API key"
            case ConnectedDevice.appleHealthID where healthPending:
                action = .healthApp
                detail = "No Health data has arrived yet"
            case ConnectedDevice.appleHealthID where !device.connected:
                detail = "Reads Health on this iPhone"
                action = .appleHealth
            default:
                action = .none
            }
            return SettingsDeviceRow(id: device.id, label: device.label, detail: detail, value: value,
                                     action: action, needsAttention: lapsed)
        }
    }

    /// Under Devices after Health access was asked for and no data came. iOS
    /// never says whether reading was allowed, so the note covers both cases.
    static let appleHealthPendingNote = "No Apple Health data has reached Coach yet. If you didn’t allow access, turn it on in the Health app: tap your profile, then Apps, then Coach."

    /// Whether Settings offers the choice of main device: when none is chosen
    /// yet, or when two connected devices could be it.
    static func canChooseMainDevice(_ devices: ConnectedDevices) -> Bool {
        let choices = DevicesPresentation.mainChoices(devices)
        return choices.count >= 2 || (devices.mainDevice == nil && !choices.isEmpty)
    }

    /// An email with its name hidden behind its first letter:
    /// "alex.rivera@icloud.com" is "a•••@icloud.com". Enough to tell two
    /// accounts apart without showing the address to someone looking on.
    static func maskedEmail(_ email: String) -> String {
        guard let at = email.lastIndex(of: "@"), at != email.startIndex else { return email }
        return "\(email[email.startIndex])•••\(email[at...])"
    }

    /// The version and build of the running app, "1.0 (212)", from the
    /// bundle: the one source for the Version row and the "What's new" sheet.
    static func version(info: [String: Any]? = Bundle.main.infoDictionary) -> String? {
        let short = info?["CFBundleShortVersionString"] as? String
        let build = info?["CFBundleVersion"] as? String
        switch (short, build) {
        case let (short?, build?): return "\(short) (\(build))"
        case let (short?, nil): return short
        case let (nil, build?): return build
        default: return nil
        }
    }

    /// What VoiceOver adds to the Model row: the problem its warning mark
    /// stands for, then what the row opens.
    static func modelHint(problem: String?) -> String {
        let opens = "Opens model and reasoning choices"
        return problem.map { "\($0). \(opens)" } ?? opens
    }

    /// A few words about the chosen model's provider when it can't answer:
    /// what the Model row's warning mark says to VoiceOver. The full
    /// sentence, and the fix, are on the provider's own row and page.
    static func modelProblem(_ health: CoachProviderHealth, provider: CoachModelProvider) -> String? {
        let name = provider.rawValue
        switch health {
        case .ready: return nil
        case .outOfUsage: return "\(name) is out of usage"
        case .keyRejected: return "\(name) rejected the key"
        case .reauthorizationRequired: return "\(name) needs reconnecting"
        case .notConfigured: return "\(name) isn’t set up"
        case .unavailable: return "Can’t reach \(name)"
        }
    }
}

/// One device under Settings → Devices.
struct SettingsDeviceRow: Equatable, Identifiable {
    let id: String
    let label: String
    let detail: String
    /// "Main", "Connected", "Connect", "Open Health" or "Reconnect needed".
    let value: String
    var action = Action.none
    var needsAttention = false

    /// What tapping the row does.
    enum Action: Equatable {
        /// Opens the Whoop sign-in page.
        case whoop
        /// Opens the sheet that takes a Garmin key.
        case garminKey
        /// Asks for Health access.
        case appleHealth
        /// Opens the Health app: access was asked for already, and iOS asks
        /// only once, so it can be changed only there.
        case healthApp
        /// Nothing: a connected Apple Health is managed in iOS Settings.
        case none
    }
}

/// A choice that is saved one request at a time. The newest pick is shown at
/// once; while a save is running a newer pick waits and is sent when it
/// returns, so two quick taps can never leave the control showing one value
/// and the server holding the other.
struct PendingChoice<Value: Equatable>: Equatable {
    /// What the server last confirmed.
    private(set) var confirmed: Value
    /// What the person picked last: the value to show.
    private(set) var shown: Value
    private(set) var inFlight: Value?

    init(_ value: Value) {
        confirmed = value
        shown = value
    }

    enum Outcome: Equatable {
        /// A newer pick is waiting: send it next.
        case send(Value)
        /// The server has what is shown.
        case settled
        /// The save failed and nothing newer is waiting; `shown` is back to
        /// the confirmed value.
        case failed
    }

    /// The server's value arrived from a load. A pick still being saved wins.
    mutating func load(_ value: Value) {
        confirmed = value
        if inFlight == nil { shown = value }
    }

    /// A new pick. Returns the value to send now, or nil when there is
    /// nothing to send yet (a save is running, or the server already has it).
    /// `always` sends even an unchanged value (to store a default).
    mutating func choose(_ value: Value, always: Bool = false) -> Value? {
        shown = value
        guard inFlight == nil, always || value != confirmed else { return nil }
        inFlight = value
        return value
    }

    /// The running save returned: `saved` is what the server stored, or nil
    /// when it failed.
    mutating func finish(saved: Value?) -> Outcome {
        let sent = inFlight
        inFlight = nil
        if let saved { confirmed = saved }
        if shown == sent {
            shown = confirmed
            return saved == nil ? .failed : .settled
        }
        guard shown != confirmed else { return .settled }
        inFlight = shown
        return .send(shown)
    }
}

/// What the Settings rows say, as plain values so every state can be drawn.
struct SettingsSummary: Equatable {
    /// The Whoop sign-in's state. Nil until it has loaded.
    var whoop: WhoopConnectorStatus?
    /// One row per device. Nil until the devices have loaded, or on an older
    /// server that has no device list.
    var devices: [SettingsDeviceRow]?
    /// The main device's name, or nil when none is chosen yet.
    var mainDevice: String?
    /// There is a main device to choose: none is chosen yet, or two connected
    /// devices could be it. With one device its own row already says "Main".
    var canChooseMainDevice = false
    var lastSync = "No sync yet"
    var instructions: String?
    /// The chosen model's name ("Gemini 4 Neon").
    var model: String?
    /// "High reasoning, Cursor".
    var modelDetail: String?
    /// The chosen model's provider when it can't answer right now.
    var modelProblem: String?
    /// Anthropic and Cursor, in that order, once their state is known.
    var providers: [ProviderSummary] = []
    /// This account's own ChatGPT plan connection, once known.
    var chatGPT: CoachProviderHealth?
    /// The Garmin Connect sign-in (workouts to the watch), once known.
    var garminConnect: GarminConnectStatus?
    var notifications = SettingsFormat.NotificationState.unknown
    var version = "—"
    /// Who is signed in, once the account has loaded.
    var account: SettingsAccount?
}

/// The Account row: how this person signed in and, when the server knows it,
/// the address Apple gave Coach.
struct SettingsAccount: Equatable {
    let title: String
    let detail: String?

    /// - Parameter email: the account's email as the server holds it; nil on
    ///   an older server, or when Apple shared none.
    init(email: String?) {
        title = "Signed in with Apple"
        let trimmed = email?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty {
            detail = nil
        } else if trimmed.lowercased().hasSuffix("@privaterelay.appleid.com") {
            // Hide My Email: the address is Apple's relay, not one the person knows.
            detail = "Your email is hidden from Coach"
        } else {
            detail = SettingsFormat.maskedEmail(trimmed)
        }
    }
}

/// A provider's row under Provider keys: its state and whose key it uses.
struct ProviderSummary: Equatable, Identifiable {
    let provider: CoachModelProvider
    let health: CoachProviderHealth
    /// "Your key sk-ant-…abcd", "Using the shared key", or, with no key at
    /// all, what adding one gives.
    let detail: String

    var id: String { provider.rawValue }

    init(provider: CoachModelProvider, health: CoachProviderHealth, key: ProviderKeyState?) {
        self.provider = provider
        self.health = health
        // The value already says what is wrong in two words; the full
        // sentence, and the fix, are on the provider's own page.
        if let key, key.present {
            detail = key.masked.map { "Your key \($0)" } ?? "Your own key"
        } else if key?.fallbackAvailable == true {
            detail = "Using the shared key"
        } else {
            detail = health.detail(provider)
        }
    }
}

/// Settings, a page pushed onto the stack of the tab it was opened from, with
/// the system's Back, on the text edges of the pose it opens in.
struct SettingsView: View {
    var onSignOut: () -> Void
    /// The tab whose stack this page is on, for `ScreenTracker`.
    var tab = "today"

    @Environment(\.api) private var api
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var sizeClass

    @State private var confirmingSignOut = false
    @State private var isSyncing = false
    @State private var syncStatus: SyncStatus?
    @State private var summary = SettingsSummary(version: SettingsView.versionString)
    @State private var unit = PendingChoice(DistanceUnitPreference.localeDefault())
    @State private var unitMessage: String?
    private let modelStore = CoachModelStore.shared
    @State private var showingModels = false
    @State private var whatsNew: WhatsNew?
    @State private var keys: [CoachModelProvider: ProviderKeyState] = [:]
    @State private var connectedDevices: ConnectedDevices?
    @State private var showsGarminKey = false
    @State private var connectingAppleHealth = false
    @State private var devicesMessage: String?
    /// iOS has already shown its Health access sheet for Coach.
    @State private var healthAsked = false
    /// The Whoop page is open because a "reconnect Whoop" push asked for it.
    @State private var showsWhoop = false
    @Environment(\.appNavigation) private var navigation

    enum SyncStatus: Equatable {
        case ok(records: Int, at: Date)
        case skipped(at: Date)
        case error
    }

    var body: some View {
        SettingsPane { pane, bottomInset in
            SettingsContent(
                summary: displayedSummary, syncDetail: syncDetail, isSyncing: isSyncing,
                syncFailed: syncStatus == .error, unitMessage: unitMessage,
                devicesMessage: devicesMessage, connectingAppleHealth: connectingAppleHealth,
                pane: pane, bottomInset: bottomInset,
                unit: Binding(get: { unit.shown }, set: { next in Task { await saveUnit(next) } }),
                onConnectGarmin: { showsGarminKey = true },
                onConnectAppleHealth: { Task { await connectAppleHealth() } },
                onOpenHealthApp: openHealthApp,
                onSync: triggerSync,
                onOpenNotifications: openNotifications,
                onOpenModel: { showingModels = true },
                onOpenWhatsNew: BuildNotes.bundled.map { notes in { whatsNew = .all(notes) } },
                onSignOut: { confirmingSignOut = true })
        }
        .pageTitle("Settings")
        .sheet(isPresented: $showingModels) { CoachModelSheet(store: modelStore) }
        .sheet(item: $whatsNew) { WhatsNewSheet(whatsNew: $0) }
        .sheet(isPresented: $showsGarminKey) {
            GarminKeySheet(submit: connectGarmin) { showsGarminKey = false }
        }
        .navigationDestination(isPresented: $showsWhoop) { WhoopConnectionPage() }
        .trackScreen("settings", tab: tab)
        .task { await loadSummaries() }
        // Its own task: the permission is read at once, not behind the
        // account's requests.
        .task { await refreshNotifications() }
        .task { await refreshHealthAsked() }
        .onChange(of: navigation.settingsRequest, initial: true) { _, request in
            guard request == .whoop else { return }
            navigation.settingsRequest = nil
            showsWhoop = true
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await refreshNotifications() } }
        }
        .onReceive(NotificationCenter.default.publisher(for: .coachSettingsDidChange)) { _ in
            Task { await loadSummaries() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .coachDevicesDidChange)) { _ in
            Task { await loadSummaries() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .coachDataDidSync)) { _ in
            Task { await loadConnections() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .garminConnectDidChange)) { _ in
            Task { await loadConnections() }
        }
        // An alert, not a confirmation dialog: on iOS 26 a dialog attached to
        // the whole page opens as a popover anchored mid-page, over the very
        // row that asked for it and with no Cancel.
        .alert("Sign out of Coach?", isPresented: $confirmingSignOut) {
            Button("Cancel", role: .cancel) {}
            Button("Sign out", role: .destructive) {
                ClientLogger.shared.lifecycle("signout")
                KeychainStore.deleteSessionToken()
                onSignOut()
            }
        } message: {
            Text("You’ll need to sign in with Apple again to use Coach.")
        }
    }

    /// The loaded rows plus the live model choice, so a change in the model
    /// sheet shows here as soon as it is saved.
    private var displayedSummary: SettingsSummary {
        var result = summary
        guard modelStore.hasLoadedSettings else {
            result.modelDetail = modelStore.isLoading ? "Loading…" : "Couldn’t load your model. Tap to try again."
            return result
        }
        let selection = modelStore.selection
        result.model = selection.selectedOption.label
        result.modelDetail = CoachModelWording.detail(selection)
        let health = selection.health(selection.selectedOption.provider)
        result.modelProblem = SettingsFormat.modelProblem(health, provider: selection.selectedOption.provider)
        result.providers = [CoachModelProvider.anthropic, .cursor].map {
            ProviderSummary(provider: $0, health: selection.health($0), key: keys[$0])
        }
        result.chatGPT = selection.health(.chatGPT)
        return result
    }

    /// iOS lists an app under Notifications only once it has asked, so the
    /// first tap asks here; after that the row opens iOS Settings.
    private func openNotifications() {
        guard summary.notifications == .notAsked else {
            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            return
        }
        Task {
            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
            PushService.shared.requestAuthorizationIfNeeded()
            await refreshNotifications()
        }
    }

    // MARK: Sync

    private var syncDetail: String {
        switch syncStatus {
        case let .ok(records, at): return "\(SettingsFormat.syncTime(at)), \(records) records updated"
        case let .skipped(at): return "\(SettingsFormat.syncTime(at)), already up to date"
        // A failed sync keeps the last one that worked; the row's value says it failed.
        case .error, nil: return summary.lastSync
        }
    }

    private func triggerSync() {
        guard !isSyncing else { return }
        syncStatus = nil
        isSyncing = true
        Task {
            do {
                let resp = try await api.postSync()
                let status: SyncStatus
                let logStatus: String
                if resp.skipped == true {
                    status = .skipped(at: resp.lastSyncAt ?? Date())
                    logStatus = "skipped"
                } else if resp.ok {
                    status = .ok(records: (resp.recovery ?? 0) + (resp.sleep ?? 0) + (resp.workouts ?? 0), at: Date())
                    logStatus = "ok"
                } else {
                    status = .error
                    logStatus = "error"
                }
                await MainActor.run {
                    syncStatus = status
                    isSyncing = false
                    if resp.ok && resp.skipped != true {
                        NotificationCenter.default.post(name: .coachDataDidSync, object: nil)
                    }
                }
                ClientLogger.shared.lifecycle("sync_manual_ios", details: ["status": logStatus])
            } catch {
                await MainActor.run {
                    syncStatus = .error
                    isSyncing = false
                }
                ClientLogger.shared.lifecycle("sync_manual_ios", details: ["status": "error"])
            }
        }
    }

    // MARK: Summaries

    /// The Whoop sign-in and the device list. A failed refresh leaves the
    /// rows as they were.
    @MainActor
    private func loadConnections() async {
        async let connector: WhoopConnector? = try? WhoopConnectorService(api: api).fetch()
        async let list: ConnectedDevices? = try? DevicesService(api: api).load()
        async let garmin: GarminConnectState? = try? GarminConnectService(api: api).state()
        if let garmin = await garmin { summary.garminConnect = garmin.status }
        if let whoop = await connector {
            summary.whoop = whoop.status
            summary.lastSync = whoop.lastSyncAt.flatMap(PlansPresentation.instant)
                .map { "Last sync \(SettingsFormat.syncTime($0))" } ?? "No sync yet"
        }
        if let list = await list { show(list) }
    }

    @MainActor
    private func show(_ list: ConnectedDevices) {
        connectedDevices = list
        summary.devices = SettingsFormat.deviceRows(list, whoop: summary.whoop, healthAsked: healthAsked)
        summary.mainDevice = DevicesPresentation.mainLabel(list)
        summary.canChooseMainDevice = SettingsFormat.canChooseMainDevice(list)
        if list.device(ConnectedDevice.appleHealthID)?.connected == true { devicesMessage = nil }
    }

    /// Asks HealthKit whether its access sheet was already shown, and redraws
    /// the Apple Health row if that changes what it does.
    @MainActor
    private func refreshHealthAsked() async {
        let asked = await HealthKitService.shared.accessWasRequested()
        guard asked != healthAsked else { return }
        healthAsked = asked
        if let connectedDevices { show(connectedDevices) }
    }

    /// The Health app, where access to Health data is changed after iOS has
    /// asked once. iOS Settings is the fallback when it can't be opened.
    private func openHealthApp() {
        guard let health = URL(string: "x-apple-health://") else { return }
        openURL(health) { accepted in
            if !accepted, let settings = URL(string: UIApplication.openSettingsURLString) { openURL(settings) }
        }
    }

    // MARK: Devices

    /// A pasted Garmin key: connect, and make Garmin the main device only
    /// when the person has none yet. Someone with a main device already
    /// switches on the Main device page.
    @MainActor
    private func connectGarmin(key: String) async -> DeviceOnboardingOutcome {
        let service = DevicesService(api: api)
        do {
            try await service.connectGarmin(key: key)
        } catch {
            if APIError.isCancellation(error) { return .unchanged }
            return .stay(message: DevicesPresentation.garminMessage(for: error), appleHealthPending: false)
        }
        devicesMessage = nil
        NotificationCenter.default.post(name: .coachDataDidSync, object: nil)
        do {
            if connectedDevices?.mainDevice == nil { _ = try await service.setMain(ConnectedDevice.garminID) }
            await loadConnections()
        } catch {
            await loadConnections()
            return .stay(message: DevicesPresentation.garminNotMainMessage, appleHealthPending: true)
        }
        return .finished
    }

    @MainActor
    private func connectAppleHealth() async {
        guard !connectingAppleHealth else { return }
        connectingAppleHealth = true
        devicesMessage = nil
        defer { connectingAppleHealth = false }
        do {
            let latest = try await DevicesService(api: api).connectAppleHealth()
            await refreshHealthAsked()
            if let latest { show(latest) }
            if latest?.device(ConnectedDevice.appleHealthID)?.connected == true {
                NotificationCenter.default.post(name: .coachDevicesDidChange, object: nil)
            } else {
                devicesMessage = SettingsFormat.appleHealthPendingNote
            }
        } catch {
            if APIError.isCancellation(error) { return }
            devicesMessage = "Couldn’t check Apple Health. Try again."
        }
    }

    @MainActor
    private func loadSummaries() async {
        async let connectionsTask: Void = loadConnections()
        async let settings: InstructionSettings? = try? api.get("/api/settings")
        async let modelTask: Void = modelStore.load(api: api)
        async let anthropicKey: ProviderKeyState? = try? api.get("/api/me/anthropic-key")
        async let cursorKey: ProviderKeyState? = try? api.get("/api/me/cursor-key")

        if let settings = await settings {
            summary.account = SettingsAccount(email: settings.accountEmail)
            summary.instructions = SettingsFormat.instructionsPreview(settings.systemPrompt)
            let effective = DistanceUnitPreference.effective(serverValue: settings.distanceUnit, isSet: settings.distanceUnitSet)
            unit.load(effective)
            DistanceUnitPreference.remember(unit.shown)
            // Coach writes distances in the server's unit, so a unit chosen only by
            // the locale is saved once; otherwise the app would say miles and Coach km.
            if settings.distanceUnitSet == false, effective != CoachDistanceUnit(serverValue: settings.distanceUnit) {
                await saveUnit(effective, quiet: true)
            }
        }
        await connectionsTask
        await modelTask
        if let key = await anthropicKey { keys[.anthropic] = key }
        if let key = await cursorKey { keys[.cursor] = key }
    }

    /// Saves the picked unit. Saves run one at a time (see `PendingChoice`),
    /// so only the first pick of a burst starts the loop; later picks ride it.
    @MainActor
    private func saveUnit(_ next: CoachDistanceUnit, quiet: Bool = false) async {
        guard var sending = unit.choose(next, always: quiet) else { return }
        unitMessage = nil
        while true {
            let saved: InstructionSettings? = try? await api.post(
                "/api/settings", body: DistanceUnitUpdate(distanceUnit: sending.rawValue))
            switch unit.finish(saved: saved.map { CoachDistanceUnit(serverValue: $0.distanceUnit) }) {
            case .send(let newer):
                sending = newer
            case .settled:
                DistanceUnitPreference.remember(unit.shown)
                return
            case .failed:
                if !quiet { unitMessage = "Couldn’t save your distance unit. Please try again." }
                return
            }
        }
    }

    @MainActor
    private func refreshNotifications() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        summary.notifications = SettingsFormat.NotificationState(settings.authorizationStatus)
    }

    static var versionString: String { SettingsFormat.version() ?? "—" }
}

/// Measures the pane a Settings page is drawn in. The page scrolls under a
/// bottom tab bar, so the pane is measured with the bottom safe area ignored
/// and the content is told how tall that chrome is. A regular width too
/// narrow for two pages (Coach's conversation column beside its list) is
/// drawn as one column.
struct SettingsPane<Content: View>: View {
    @ViewBuilder var content: (PaneGeometry, CGFloat) -> Content
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.drawsPageTitle) private var drawsPageTitle
    /// The page was pushed inside a sheet (a provider's key from the model
    /// sheet): it stands on the sheet's surface, not on the canvas.
    @State private var onSheet = false

    var body: some View {
        GeometryReader { safeArea in
            GeometryReader { viewport in
                let regular = SettingsRowLayout.isTwoPage(width: viewport.size.width, regular: sizeClass == .regular)
                let pane = PaneGeometry.resolve(fold: FoldGeometry.measure(viewport), isRegular: regular)
                content(SettingsRowLayout.underSystemTitle(pane, drawsTitle: drawsPageTitle),
                        safeArea.safeAreaInsets.bottom)
            }
            .ignoresSafeArea(.container, edges: .bottom)
        }
        .background(onSheet ? SheetSurface.color : Theme.Palette.canvas)
        .background { SheetProbe { onSheet = $0 } }
        .tint(Theme.Palette.ink)
    }
}

/// The Settings page, drawn from plain values so every pose can be rendered:
/// a title, then the groups. Each group is a section label over its rows on
/// one rounded surface, like iOS Settings, so the groups read apart. A row is
/// its name in semibold ink with an `ink2` sentence under it, and its value
/// on the trailing edge.
///
/// The groups, in reading order: Devices (what supplies the data), Coach and
/// its provider keys, Preferences, Data, About, then Sign out. "What's new"
/// is a link on the title's line, where it is seen without scrolling.
///
/// - landscape: the devices, the preferences and the data on the left page
///   (32…431), how Coach behaves, its provider keys and About on the right
///   (519…855);
/// - portrait: Devices and Coach in the upper page; Preferences and Data, and
///   the provider keys, About and Sign out in the lower, so no row touches
///   the fold band;
/// - folded: one column.
struct SettingsContent: View {
    let summary: SettingsSummary
    var syncDetail: String
    var isSyncing = false
    /// The last sync asked for here failed.
    var syncFailed = false
    var unitMessage: String?
    /// What the last device action came to, under the Devices group.
    var devicesMessage: String?
    var connectingAppleHealth = false
    let pane: PaneGeometry
    /// The system chrome under the page (a bottom tab bar, the home
    /// indicator). The page scrolls under it, so the last group ends this far
    /// above the bottom and Sign out is never left beneath the bar.
    var bottomInset: CGFloat = 0
    @Binding var unit: CoachDistanceUnit
    var onConnectGarmin: () -> Void = {}
    var onConnectAppleHealth: () -> Void = {}
    var onOpenHealthApp: () -> Void = {}
    var onSync: () -> Void = {}
    var onOpenNotifications: () -> Void = {}
    var onOpenModel: () -> Void = {}
    /// Opens this build's "What's new"; nil hides the link (no notes bundled).
    var onOpenWhatsNew: (() -> Void)?
    var onSignOut: () -> Void = {}

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// False where the system bar draws "Settings" as its large title.
    @Environment(\.drawsPageTitle) private var drawsPageTitle

    /// Where the groups start: 110 under the top in the inner poses.
    private var groupsTop: CGFloat { pane.pose == .folded ? 24 : 110 - pane.titleTop - 41 }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if drawsPageTitle {
                    SettingsPageHeader(title: "Settings") {
                        if let onOpenWhatsNew {
                            InkLink(title: "What’s new", action: onOpenWhatsNew)
                                .accessibilityIdentifier("settings-whats-new")
                        }
                    }
                    // The title's line spans both pages in landscape, so the link
                    // ends on the right page's trailing edge, over its chevrons.
                    .frame(width: pane.trailingEdge - pane.leadingEdge, alignment: .leading)
                    .padding(.leading, pane.leadingEdge)
                }
                groups.padding(.top, drawsPageTitle ? groupsTop : 0)
            }
            .padding(.top, SettingsRowLayout.contentTop(pane, drawsTitle: drawsPageTitle))
            .padding(.bottom, SettingsRowLayout.bottomPadding(inset: bottomInset))
            .frame(width: pane.size.width, alignment: .topLeading)
        }
        .scrollBounceBehavior(.basedOnSize)
        .environment(\.paneGeometry, pane)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.Palette.canvas)
        .toolbar {
            // Under a system title the link has no title line to sit on, so
            // it is the bar's trailing item: the same corner of the page.
            if !drawsPageTitle, let onOpenWhatsNew {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("What’s new", action: onOpenWhatsNew)
                        .accessibilityIdentifier("settings-whats-new")
                }
            }
        }
    }

    /// Portrait's lower page starts 20 pt under the fold band.
    static func lowerPageTop(_ pane: PaneGeometry) -> CGFloat {
        (pane.band?.upperBound ?? 491) + 20
    }

    /// Where `groups` begins: under the drawn title, or at the top of the
    /// page when the system bar has the title.
    private var groupsOrigin: CGFloat {
        let top = SettingsRowLayout.contentTop(pane, drawsTitle: drawsPageTitle)
        return drawsPageTitle ? top + 41 + groupsTop : top
    }

    @ViewBuilder
    private var groups: some View {
        let gap = InsetGroupMetrics.groupGap
        switch pane.pose {
        case .landscape:
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: gap) { devicesGroup; dataGroup; preferencesGroup }
                    .frame(width: pane.leftWidth, alignment: .topLeading)
                    .padding(.leading, pane.leftPage.lowerBound)
                VStack(alignment: .leading, spacing: gap) { coachGroup; providersGroup; aboutGroup; accountGroup }
                    .frame(width: pane.rightWidth, alignment: .topLeading)
                    .padding(.leading, (pane.rightPage?.lowerBound ?? 0) - pane.leftPage.upperBound)
            }
        case .portrait:
            // Two columns that each flow down the upper page and carry on
            // under the fold band: a group that would reach the band starts
            // on the lower page instead, so nothing is drawn on the fold and
            // a group that grows pushes the next one down.
            let upperBottom = pane.upperPageBottom ?? pane.portraitUpperMaxY
            let band = (upperBottom - groupsOrigin) ... (Self.lowerPageTop(pane) - groupsOrigin)
            HStack(alignment: .top, spacing: PaneGeometry.columnGap) {
                FoldFlowColumn(band: band) {
                    devicesGroup(alone: true); devicesNote; mainDeviceGroup; dataGroup; preferencesGroup
                }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                FoldFlowColumn(band: band) { coachGroup; providersGroup; aboutGroup; accountGroup }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .padding(.leading, pane.leftPage.lowerBound)
            .padding(.trailing, pane.size.width - pane.leftPage.upperBound)
        case .folded:
            VStack(alignment: .leading, spacing: gap) {
                devicesGroup; dataGroup; preferencesGroup; coachGroup; providersGroup; aboutGroup; accountGroup
            }
            .padding(.leading, pane.leftPage.lowerBound)
            .padding(.trailing, pane.size.width - pane.leftPage.upperBound)
        }
    }

    private var devicesGroup: some View { devicesGroup(alone: false) }

    /// The devices, then which one is the main device, then what the last
    /// device action came to. In portrait the devices stand `alone`, so they
    /// fit the upper page: the main device is a surface of its own
    /// (`mainDeviceGroup`) and the note (`devicesNote`) flows after them.
    private func devicesGroup(alone: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            InsetGroup(title: "Devices") {
                devices
                InsetGroupDivider()
                garminConnectRow
                if !alone, summary.canChooseMainDevice {
                    InsetGroupDivider()
                    mainDeviceRow
                }
            }
            if !alone { devicesNote }
        }
    }

    /// Garmin Connect, beside the Garmin key's row: that one reads data, this
    /// one sends workouts to the watch.
    private var garminConnectRow: some View {
        NavigationLink { GarminConnectPage() } label: {
            SettingsRow(title: GarminConnectPresentation.rowTitle, detail: GarminConnectPresentation.rowDetail,
                        value: GarminConnectPresentation.value(summary.garminConnect), chevron: true,
                        valueColor: summary.garminConnect == .needsReconnect ? Theme.Palette.danger : Theme.Palette.ink2)
        }
        .buttonStyle(MarginRowButtonStyle())
        .accessibilityIdentifier("settings-garmin-connect")
    }

    @ViewBuilder
    private var devicesNote: some View {
        if let devicesMessage {
            SettingsNote(devicesMessage)
                .accessibilityIdentifier("devices-message")
        }
    }

    @ViewBuilder
    private var mainDeviceGroup: some View {
        if summary.canChooseMainDevice {
            InsetGroup(title: nil) { mainDeviceRow }
        }
    }

    private var mainDeviceRow: some View {
        NavigationLink { DevicesView() } label: {
            SettingsRow(title: "Main device", detail: "Supplies sleep, recovery and strain",
                        value: summary.mainDevice ?? "Choose", chevron: true)
        }
        .buttonStyle(MarginRowButtonStyle())
        .accessibilityIdentifier("settings-main-device")
    }
    private var coachGroup: some View { InsetGroup(title: "Coach") { coach } }
    private var preferencesGroup: some View { InsetGroup(title: "Preferences") { preferences } }
    private var dataGroup: some View { InsetGroup(title: "Data") { data } }

    private var aboutGroup: some View {
        InsetGroup(title: "About") {
            SettingsRow(title: "Version", value: summary.version)
                .accessibilityIdentifier("settings-version")
            if let lab = BuildVariant.label(build: Bundle.main.infoDictionary?["CFBundleVersion"] as? String) {
                InsetGroupDivider()
                SettingsRow(title: "App", value: lab)
            }
        }
    }

    /// Who is signed in, and the way out. The row names the account every
    /// tab's person button stands for.
    private var accountGroup: some View {
        InsetGroup(title: "Account") {
            if let account = summary.account {
                SettingsRow(title: account.title, detail: account.detail)
                    .accessibilityIdentifier("settings-account")
                InsetGroupDivider()
            }
            #if DEBUG || COACH_LAB
            if DemoSession.isActive {
                Button(role: .destructive, action: DemoSession.requestExit) {
                    SettingsRow(title: "Leave demo", titleColor: Theme.Palette.danger)
                }
                .buttonStyle(MarginRowButtonStyle())
                .accessibilityIdentifier("settings-leave-demo")
            } else {
                signOutButton
            }
            #else
            signOutButton
            #endif
        }
    }

    private var signOutButton: some View {
        Button(role: .destructive, action: onSignOut) {
            SettingsRow(title: "Sign out", titleColor: Theme.Palette.danger)
        }
        .buttonStyle(MarginRowButtonStyle())
        .accessibilityIdentifier("settings-sign-out")
    }

    /// One row per device, and the row is the device's one action: Whoop
    /// opens its sign-in, Garmin its key, and an Apple Health that isn't
    /// connected asks for Health access (or, once asked, opens the Health
    /// app, where access is changed). Before the list has loaded (or on a
    /// server without one) the Whoop sign-in stands alone.
    @ViewBuilder
    private var devices: some View {
        if let rows = summary.devices, !rows.isEmpty {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                if index > 0 { InsetGroupDivider() }
                deviceRow(row).accessibilityIdentifier("settings-device-\(row.id)")
            }
        } else {
            NavigationLink { WhoopConnectionPage() } label: {
                SettingsRow(title: "Whoop", detail: "Recovery, sleep, strain and workouts",
                            value: SettingsFormat.connectionLabel(summary.whoop), chevron: true)
            }
            .buttonStyle(MarginRowButtonStyle())
            .accessibilityIdentifier("settings-device-whoop")
        }
    }

    @ViewBuilder
    private func deviceRow(_ row: SettingsDeviceRow) -> some View {
        let valueColor = row.needsAttention ? Theme.Palette.danger
            : row.action != .none && row.value != "Main" && row.value != "Connected" ? Theme.Palette.ink : Theme.Palette.ink2
        switch row.action {
        case .whoop:
            NavigationLink { WhoopConnectionPage() } label: {
                SettingsRow(title: row.label, detail: row.detail, value: row.value, chevron: true, valueColor: valueColor)
            }
            .buttonStyle(MarginRowButtonStyle())
        case .garminKey:
            // A sheet, not a page: the row is a button, so it has no chevron.
            Button(action: onConnectGarmin) {
                SettingsRow(title: row.label, detail: row.detail, value: row.value, valueColor: valueColor,
                            accessory: .action)
            }
            .buttonStyle(MarginRowButtonStyle())
        case .appleHealth:
            Button(action: onConnectAppleHealth) {
                SettingsRow(title: row.label, detail: row.detail,
                            value: connectingAppleHealth ? "Connecting…" : row.value,
                            valueColor: connectingAppleHealth ? Theme.Palette.ink2 : valueColor,
                            accessory: connectingAppleHealth ? .busy : .action)
            }
            .buttonStyle(MarginRowButtonStyle())
            .disabled(connectingAppleHealth)
        case .healthApp:
            Button(action: onOpenHealthApp) {
                SettingsRow(title: row.label, detail: row.detail, value: row.value, valueColor: valueColor,
                            accessory: .external)
            }
            .buttonStyle(MarginRowButtonStyle())
            .accessibilityHint("Opens the Health app")
        case .none:
            SettingsRow(title: row.label, detail: row.detail, value: row.value)
        }
    }

    @ViewBuilder
    private var data: some View {
        Button(action: onSync) {
            SettingsRow(title: "Sync now", detail: syncDetail,
                        value: isSyncing ? "Syncing…" : syncFailed ? "Couldn’t sync" : nil,
                        valueColor: syncFailed && !isSyncing ? Theme.Palette.danger : Theme.Palette.ink2,
                        valueSymbol: syncFailed && !isSyncing ? "exclamationmark.triangle.fill" : nil,
                        accessory: isSyncing ? .busy : .refresh)
        }
        .buttonStyle(MarginRowButtonStyle())
        .disabled(isSyncing)
        .accessibilityIdentifier("settings-sync")
    }

    @ViewBuilder
    private var coach: some View {
        NavigationLink { CoachAccountSettings() } label: {
            SettingsRow(title: "Instructions",
                        detail: summary.instructions ?? "Tell Coach about your goals and constraints",
                        chevron: true, detailLines: 2)
        }
        .buttonStyle(MarginRowButtonStyle())
        InsetGroupDivider()
        Button(action: onOpenModel) {
            // The provider's own row, two below, says what is wrong; here the
            // chosen model only carries the mark, so the problem is said once.
            SettingsRow(title: "Model", detail: summary.modelDetail,
                        value: summary.model, chevron: true,
                        valueSymbol: summary.modelProblem == nil ? nil : "exclamationmark.triangle.fill",
                        valueSymbolColor: Theme.Palette.danger)
        }
        .buttonStyle(MarginRowButtonStyle())
        .accessibilityIdentifier("settings-model")
        .accessibilityHint(SettingsFormat.modelHint(problem: summary.modelProblem))
    }

    private var unitDetail: String { unitMessage ?? "Used by Coach and in Plans" }
    private var unitDetailColor: Color { unitMessage == nil ? Theme.Palette.ink2 : Theme.Palette.danger }

    @ViewBuilder
    private var preferences: some View {
        if dynamicTypeSize.isAccessibilitySize {
            // At accessibility sizes two segments can't hold their words, so
            // each unit is its own row with a check, as iOS Settings does.
            SettingsRow(title: "Distance", detail: unitDetail, detailColor: unitDetailColor)
                .accessibilityAddTraits(.isHeader)
            ForEach(CoachDistanceUnit.allCases) { option in
                InsetGroupDivider()
                Button { unit = option } label: {
                    SettingsRow(title: option.label, accessory: option == unit ? .check : SettingsRowLayout.Accessory.none)
                }
                .buttonStyle(MarginRowButtonStyle())
                .accessibilityAddTraits(option == unit ? .isSelected : [])
                .accessibilityIdentifier("settings-distance-\(option.rawValue)")
            }
        } else {
            SettingsControlRow(title: "Distance", detail: unitDetail, detailColor: unitDetailColor) {
                SettingsSegmented(options: CoachDistanceUnit.allCases, selection: $unit, title: \.label,
                                  identifier: { "settings-distance-\($0.rawValue)" })
                    .accessibilityLabel("Distance")
            }
            .accessibilityIdentifier("settings-distance")
        }
        InsetGroupDivider()
        Button(action: onOpenNotifications) {
            SettingsRow(title: "Notifications", detail: summary.notifications.detail,
                        value: summary.notifications.label, accessory: notificationsAccessory)
        }
        .buttonStyle(MarginRowButtonStyle())
        .accessibilityIdentifier("settings-notifications")
        .accessibilityHint(summary.notifications == .notAsked ? "Asks for permission to notify you" : "Opens iOS Settings")
    }

    /// No mark when the row asks here, in place; otherwise the arrow, since
    /// it leaves for iOS Settings. Until the permission has been read the row
    /// is the latter: it never waits on a spinner.
    private var notificationsAccessory: SettingsRowLayout.Accessory {
        summary.notifications == .notAsked ? .action : .external
    }

    /// Provider keys, with each provider's state on its row: a rejected key
    /// or a plan out of usage is visible here, and the row opens the key.
    private var providersGroup: some View {
        InsetGroup(title: "Provider keys") {
            if summary.providers.isEmpty {
                NavigationLink { ProviderKeysView() } label: {
                    SettingsRow(title: "Anthropic and Cursor", detail: "Checking your keys…", chevron: true)
                }
                .buttonStyle(MarginRowButtonStyle())
            }
            ForEach(Array(summary.providers.enumerated()), id: \.element.id) { index, row in
                if index > 0 { InsetGroupDivider() }
                NavigationLink { ProviderKeySettings(provider: row.provider) } label: {
                    SettingsRow(title: row.provider.rawValue, detail: row.detail, value: row.health.title,
                                chevron: true, valueColor: ProviderHealthLabel.color(row.health),
                                valueSymbol: row.health.symbol)
                }
                .buttonStyle(MarginRowButtonStyle())
                .accessibilityIdentifier("settings-provider-\(row.provider.rawValue.lowercased())")
            }
            if let health = summary.chatGPT {
                InsetGroupDivider()
                NavigationLink { ChatGPTConnectionSettings() } label: {
                    SettingsRow(title: "ChatGPT", detail: SettingsFormat.chatGPTDetail(health),
                                value: SettingsFormat.chatGPTValue(health),
                                chevron: true, valueColor: ProviderHealthLabel.color(health),
                                valueSymbol: health == .notConfigured ? nil : health.symbol)
                }
                .buttonStyle(MarginRowButtonStyle())
                .accessibilityIdentifier("settings-provider-chatgpt")
            }
        }
    }
}

/// A Settings page's title, with room for one quiet link on its line. When
/// the two don't fit side by side (large type) the link drops under the title.
struct SettingsPageHeader<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                heading
                Spacer(minLength: 0)
                trailing()
            }
            VStack(alignment: .leading, spacing: 4) {
                heading
                trailing()
            }
        }
    }

    private var heading: some View {
        Text(title)
            .typeRole(.pageTitle)
            .foregroundStyle(Theme.Palette.ink)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A page opened from Settings: the same title, text edges, surfaces and
/// bottom clearance as Settings itself. Its groups are one column, except in
/// landscape on the inner display, where `aside` (the page's second part) is
/// the right page, so the page uses both sides of the fold as Settings does.
struct SettingsPage<Content: View, Aside: View>: View {
    let title: String
    @ViewBuilder var content: () -> Content
    @ViewBuilder var aside: () -> Aside

    var body: some View {
        SettingsPane { pane, bottomInset in
            SettingsPageBody(title: title, pane: pane, bottomInset: bottomInset, content: content, aside: aside)
        }
        .pageTitle(title)
    }
}

/// The scrolling part of a `SettingsPage`, inside `pageTitle`, so it knows
/// whether the title is its to draw.
private struct SettingsPageBody<Content: View, Aside: View>: View {
    let title: String
    let pane: PaneGeometry
    let bottomInset: CGFloat
    @ViewBuilder var content: () -> Content
    @ViewBuilder var aside: () -> Aside

    @Environment(\.drawsPageTitle) private var drawsPageTitle

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if drawsPageTitle {
                    SettingsPageHeader(title: title) { EmptyView() }
                        .frame(width: pane.leftWidth, alignment: .leading)
                        .padding(.leading, pane.leadingEdge)
                }
                groups.padding(.top, drawsPageTitle ? 24 : 0)
            }
            .padding(.top, SettingsRowLayout.contentTop(pane, drawsTitle: drawsPageTitle))
            .padding(.bottom, SettingsRowLayout.bottomPadding(inset: bottomInset))
            .frame(width: pane.size.width, alignment: .topLeading)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
        .environment(\.paneGeometry, pane)
    }

    @ViewBuilder
    private var groups: some View {
        let gap = InsetGroupMetrics.groupGap
        if Aside.self != EmptyView.self, pane.pose == .landscape, let right = pane.rightPage {
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: gap) { content() }
                    .frame(width: pane.leftWidth, alignment: .topLeading)
                    .padding(.leading, pane.leadingEdge)
                VStack(alignment: .leading, spacing: gap) { aside() }
                    .frame(width: right.upperBound - right.lowerBound, alignment: .topLeading)
                    .padding(.leading, right.lowerBound - pane.leftPage.upperBound)
            }
            .environment(\.settingsAsideIsOwnPage, true)
        } else {
            VStack(alignment: .leading, spacing: gap) { content(); aside() }
                .frame(width: pane.leftWidth, alignment: .topLeading)
                .padding(.leading, pane.leadingEdge)
        }
    }
}

private struct SettingsAsideIsOwnPageKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// True where a `SettingsPage` draws its `aside` as the right page of
    /// the open inner display; false where the page is one column.
    var settingsAsideIsOwnPage: Bool {
        get { self[SettingsAsideIsOwnPageKey.self] }
        set { self[SettingsAsideIsOwnPageKey.self] = newValue }
    }
}

/// Content with two possible places on a `SettingsPage`: as the right page
/// (`onOwnPage: true`, in `aside`) or in the single column's own order
/// (`onOwnPage: false`, wherever it is put in `content`). Each copy draws
/// only in its own layout, so the content appears once.
struct SettingsAside<Content: View>: View {
    let onOwnPage: Bool
    @ViewBuilder var content: () -> Content
    @Environment(\.settingsAsideIsOwnPage) private var asideIsOwnPage

    static func draws(onOwnPage: Bool, asideIsOwnPage: Bool) -> Bool { onOwnPage == asideIsOwnPage }

    var body: some View {
        if Self.draws(onOwnPage: onOwnPage, asideIsOwnPage: asideIsOwnPage) { content() }
    }
}

extension SettingsPage where Aside == EmptyView {
    init(title: String, @ViewBuilder content: @escaping () -> Content) {
        self.init(title: title, content: content, aside: { EmptyView() })
    }
}

/// The sheet that takes a Garmin personal API key.
struct GarminKeySheet: View {
    let submit: (String) async -> DeviceOnboardingOutcome
    let onClose: () -> Void

    var body: some View {
        NavigationStack {
            GarminKeyEntryView(submit: submit, onFinish: onClose, style: .sheet(onCancel: onClose))
        }
        .presentationDragIndicator(.visible)
        .sheetSurface()
        .tint(Theme.Palette.ink)
        .accessibilityIdentifier("garmin-key-sheet")
    }
}

/// A sentence under a group, on the group's text edge.
struct SettingsNote: View {
    let text: String
    var color: Color = Theme.Palette.ink2

    init(_ text: String, color: Color = Theme.Palette.ink2) {
        self.text = text
        self.color = color
    }

    var body: some View {
        Text(text)
            .typeRole(.rowNote)
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, InsetGroupMetrics.rowInset)
    }
}

/// A group with a sentence under it, kept 8 pt apart so they read as one.
struct SettingsNotedGroup<Content: View>: View {
    var title: String?
    let note: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            InsetGroup(title: title, content: content)
            SettingsNote(note)
        }
    }
}

/// A page's one primary action: the app's capsule, starting on the groups'
/// leading edge. While it can't be used it is a quiet ground capsule with a
/// faint label, which still reads as a button.
struct SettingsPrimaryAction: View {
    let title: String
    var enabled = true
    let action: () -> Void

    var body: some View {
        if enabled {
            InkCapsule(title: title, action: action)
        } else {
            Text(title)
                .typeRole(.capsule)
                .foregroundStyle(Theme.Palette.ink2)
                .padding(.horizontal, 24)
                .frame(height: 50)
                .background(Theme.Palette.ground, in: Capsule())
                .accessibilityAddTraits(.isButton)
                .accessibilityHint("Not available yet")
        }
    }
}

/// A page's confirming action in the system bar, where the keyboard never
/// covers it. It is a symbol with a spoken name: on iPhone Duo a symbol sits
/// on the side rail under Back, while a text label would open a bar of its
/// own. The same holds for a page pushed inside a sheet (a provider's key
/// from the model sheet): its Back is on the rail, so its Save is too. Only
/// a sheet's root uses worded actions (`SheetActions`).
struct SettingsSaveToolbar: ViewModifier {
    var title = "Save"
    let enabled: Bool
    let busy: Bool
    let action: () -> Void

    func body(content: Content) -> some View {
        content.toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(action: action) {
                    Label(busy ? "Saving" : title, systemImage: "checkmark")
                }
                .disabled(!enabled || busy)
                .accessibilityIdentifier("settings-save")
            }
        }
    }
}

/// One portrait column of groups. They flow down the upper page; a group that
/// would reach the fold band starts on the lower page instead, and the rest
/// follow it. The first group never moves: a column always starts at the top.
struct FoldFlowColumn: Layout {
    /// The fold band in the column's own coordinates, with its clearances:
    /// no group ends below `lowerBound` unless it starts at `upperBound` or later.
    var band: ClosedRange<CGFloat>
    var spacing: CGFloat = InsetGroupMetrics.groupGap

    /// Where each group starts.
    static func tops(heights: [CGFloat], spacing: CGFloat, band: ClosedRange<CGFloat>) -> [CGFloat] {
        var tops: [CGFloat] = []
        var y: CGFloat = 0
        for (index, height) in heights.enumerated() {
            if index > 0, y < band.upperBound, y + height > band.lowerBound { y = band.upperBound }
            tops.append(y)
            y += height + spacing
        }
        return tops
    }

    private func heights(_ subviews: Subviews, width: CGFloat?) -> [CGFloat] {
        subviews.map { $0.sizeThatFits(ProposedViewSize(width: width, height: nil)).height }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let heights = heights(subviews, width: proposal.width)
        let tops = Self.tops(heights: heights, spacing: spacing, band: band)
        let width = proposal.width ?? subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
        return CGSize(width: width, height: zip(tops, heights).map { $0 + $1 }.max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let heights = heights(subviews, width: bounds.width)
        let tops = Self.tops(heights: heights, spacing: spacing, band: band)
        for (subview, (top, height)) in zip(subviews, zip(tops, heights)) {
            subview.place(at: CGPoint(x: bounds.minX, y: bounds.minY + top),
                          proposal: ProposedViewSize(width: bounds.width, height: height))
        }
    }
}

/// A destructive action alone on its own surface, in the danger color.
struct SettingsDestructiveGroup: View {
    let title: String
    var enabled = true
    let action: () -> Void

    var body: some View {
        InsetGroup(title: nil) {
            Button(role: .destructive, action: action) {
                SettingsRow(title: title, titleColor: Theme.Palette.danger)
            }
            .buttonStyle(MarginRowButtonStyle())
            .disabled(!enabled)
        }
    }
}

/// Where a row's trailing value and accessory go. A row that opens something
/// ends in its accessory; a row that opens nothing has no accessory, so its
/// value ends on the row's trailing text edge.
enum SettingsRowLayout {
    enum Accessory: Equatable {
        /// Opens a page in the app.
        case chevron
        /// Leaves the app (iOS Settings).
        case external
        /// Does something here when tapped (Sync now).
        case refresh
        /// That action is running.
        case busy
        /// The chosen one of a few rows.
        case check
        /// The row is a button whose value is its verb ("Connect"): it acts
        /// here or opens a sheet, so it has no mark. The mark's place is
        /// kept, so the verb lines up with the values above and below it and
        /// `busy` can take the place without moving anything.
        case action
        /// Nothing to open.
        case none

        var symbol: String? {
            switch self {
            case .chevron: return "chevron.right"
            case .external: return "arrow.up.right"
            case .refresh: return "arrow.clockwise"
            case .check: return "checkmark"
            case .busy, .action, .none: return nil
            }
        }

        /// The glyph whose box the accessory takes, drawn or not, so every
        /// accessory has the same size and baseline.
        var slotSymbol: String? { self == .none ? nil : symbol ?? "chevron.right" }
    }

    /// The accessory's width, the same for every row that has one.
    static let accessoryWidth: CGFloat = 14
    /// Between the value and the accessory.
    static let accessorySpacing: CGFloat = 8

    /// The narrowest width that is laid out as two pages.
    static let twoPageMinimumWidth: CGFloat = 600

    /// Whether a pane this wide is drawn as two pages (the inner display) or
    /// as one column.
    static func isTwoPage(width: CGFloat, regular: Bool) -> Bool {
        regular && width >= twoPageMinimumWidth
    }

    /// Space above a page's first line: the drawn title's top, or a little
    /// air under the system bar's own title.
    static func contentTop(_ pane: PaneGeometry, drawsTitle: Bool) -> CGFloat {
        drawsTitle ? pane.titleTop : 8
    }

    /// The system bar's large title and buttons start 16 pt from the edge.
    static let systemTitleInset: CGFloat = 16

    /// One column under a system-drawn title takes the title's own edges, so
    /// the groups start where the title does.
    static func underSystemTitle(_ pane: PaneGeometry, drawsTitle: Bool) -> PaneGeometry {
        guard !drawsTitle, pane.pose == .folded else { return pane }
        var pane = pane
        pane.leftPage = systemTitleInset ... max(systemTitleInset, pane.size.width - systemTitleInset)
        return pane
    }

    /// Space under the last group: the page's own 32 pt plus whatever system
    /// chrome covers the bottom of the scroll view.
    static func bottomPadding(inset: CGFloat) -> CGFloat {
        PaneGeometry.capsuleBottomInset + max(0, inset)
    }

    /// A name with nowhere to wrap.
    static func isOneWord(_ title: String) -> Bool {
        !title.contains(where: \.isWhitespace)
    }

    /// Distance from the row's trailing text edge to where its value ends.
    static func valueTrailingInset(_ accessory: Accessory) -> CGFloat {
        accessory == .none ? 0 : accessoryWidth + accessorySpacing
    }

    /// Whether a name and its value share one line of `width`. They do only
    /// when both fit whole: the name is never squeezed to make room.
    static func fitsInline(title: CGFloat, value: CGFloat?, accessory: CGFloat?, spacing: CGFloat, width: CGFloat) -> Bool {
        guard let value else { return true }
        let trailing = accessory.map { $0 + spacing } ?? 0
        return title + spacing + value + trailing <= width + 0.5
    }
}

/// A row's first line: its name, then its value and accessory on the trailing
/// edge. When the name and the value don't both fit, the value drops under
/// the name, as iOS Settings does at large text sizes. The same answer is
/// used to measure and to place, so a row is never drawn taller than it said.
struct SettingsLineLayout: Layout {
    enum Part { case title, value, accessory }
    enum Alignment { case baseline, center }

    struct PartKey: LayoutValueKey {
        static let defaultValue = Part.title
    }

    var alignment = Alignment.baseline
    /// Between the name, the value and the accessory on one line.
    var spacing: CGFloat = SettingsRowLayout.accessorySpacing
    /// Between the name and a value dropped under it.
    var stackSpacing: CGFloat = 2

    private struct Plan {
        var size = CGSize.zero
        var frames: [(index: Int, origin: CGPoint, size: CGSize)] = []
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        plan(width: proposal.width, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for frame in plan(width: bounds.width, subviews: subviews).frames {
            subviews[frame.index].place(
                at: CGPoint(x: bounds.minX + frame.origin.x, y: bounds.minY + frame.origin.y),
                proposal: ProposedViewSize(frame.size))
        }
    }

    private func plan(width proposed: CGFloat?, subviews: Subviews) -> Plan {
        func index(_ part: Part) -> Int? { subviews.firstIndex { $0[PartKey.self] == part } }
        guard let titleIndex = index(.title) else { return Plan() }
        let valueIndex = index(.value)
        let accessoryIndex = index(.accessory)
        let ideal = subviews.map { $0.sizeThatFits(.unspecified) }
        let accessorySlot = accessoryIndex.map { ideal[$0].width + spacing } ?? 0
        let inlineWidth = ideal[titleIndex].width + (valueIndex.map { ideal[$0].width + spacing } ?? 0) + accessorySlot
        let width = proposed.flatMap { $0.isFinite ? $0 : nil } ?? inlineWidth
        let textWidth = max(0, width - accessorySlot)
        let inline = SettingsRowLayout.fitsInline(
            title: ideal[titleIndex].width, value: valueIndex.map { ideal[$0].width },
            accessory: accessoryIndex.map { ideal[$0].width }, spacing: spacing, width: width)

        func measured(_ index: Int, width: CGFloat) -> CGSize {
            let size = subviews[index].sizeThatFits(ProposedViewSize(width: width, height: nil))
            return CGSize(width: min(size.width, width), height: size.height)
        }
        func baseline(_ index: Int, _ size: CGSize) -> CGFloat {
            subviews[index].dimensions(in: ProposedViewSize(size))[VerticalAlignment.firstTextBaseline]
        }

        var plan = Plan()
        let titleSize = measured(titleIndex, width: inline && valueIndex != nil ? ideal[titleIndex].width : textWidth)
        let valueSize = valueIndex.map { inline ? ideal[$0] : measured($0, width: textWidth) }
        let accessorySize = accessoryIndex.map { ideal[$0] }
        // The first line: the name, the accessory, and the value when inline.
        var line: [(index: Int, size: CGSize, x: CGFloat)] = [(titleIndex, titleSize, 0)]
        if let accessoryIndex, let accessorySize {
            line.append((accessoryIndex, accessorySize, width - accessorySize.width))
        }
        if inline, let valueIndex, let valueSize {
            line.append((valueIndex, valueSize, textWidth - valueSize.width))
        }
        var lineHeight: CGFloat = 0
        switch alignment {
        case .baseline:
            let baselines = line.map { baseline($0.index, $0.size) }
            let ascent = baselines.max() ?? 0
            for (item, itemBaseline) in zip(line, baselines) {
                let y = ascent - itemBaseline
                plan.frames.append((item.index, CGPoint(x: item.x, y: y), item.size))
                lineHeight = max(lineHeight, y + item.size.height)
            }
        case .center:
            lineHeight = line.map(\.size.height).max() ?? 0
            for item in line {
                plan.frames.append((item.index, CGPoint(x: item.x, y: (lineHeight - item.size.height) / 2), item.size))
            }
        }
        var height = lineHeight
        if !inline, let valueIndex, let valueSize {
            plan.frames.append((valueIndex, CGPoint(x: 0, y: height + stackSpacing), valueSize))
            height += stackSpacing + valueSize.height
        }
        plan.size = CGSize(width: width, height: height)
        return plan
    }
}

extension View {
    fileprivate func settingsLinePart(_ part: SettingsLineLayout.Part) -> some View {
        layoutValue(key: SettingsLineLayout.PartKey.self, value: part)
    }
}

/// One row on a group's surface: the name in semibold ink with the value and
/// its accessory on the same line, then one sentence under it.
struct SettingsRow: View {
    let title: String
    var detail: String?
    var value: String?
    var chevron = false
    var titleColor: Color = Theme.Palette.ink
    var valueColor: Color = Theme.Palette.ink2
    var valueSymbol: String?
    /// The symbol's own color, when it differs from the value's.
    var valueSymbolColor: Color?
    var detailColor: Color = Theme.Palette.ink2
    var detailLines: Int?
    /// A red line under the detail: something is wrong and this row fixes it.
    var problem: String?
    /// Overrides what `chevron` implies.
    var accessory: SettingsRowLayout.Accessory?

    /// Read so the glyph fonts, which are sized when they are made, are made
    /// again when the text size changes.
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .footnote) private var accessoryWidth = SettingsRowLayout.accessoryWidth

    private var resolvedAccessory: SettingsRowLayout.Accessory { accessory ?? (chevron ? .chevron : .none) }
    /// Glyphs follow the text size, so they keep their weight beside it.
    private var glyphFont: Font { Theme.FontStyle.sans(11, weight: .semibold) }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            SettingsLineLayout {
                Text(title)
                    .typeRole(.rowLabel)
                    .foregroundStyle(titleColor)
                    // One word can't wrap, so at the largest sizes it is drawn
                    // a little smaller instead of being broken mid-word.
                    .lineLimit(SettingsRowLayout.isOneWord(title) ? 1 : nil)
                    .minimumScaleFactor(SettingsRowLayout.isOneWord(title) ? 0.6 : 1)
                    .settingsLinePart(.title)
                if let value, !value.isEmpty {
                    Group {
                        if let valueSymbol, dynamicTypeSize.isAccessibilitySize {
                            // One run of text, so a value that wraps keeps
                            // its glyph beside its first word.
                            Text("\(Text(Image(systemName: valueSymbol)).foregroundStyle(valueSymbolColor ?? valueColor)) \(value)")
                                .typeRole(.value)
                                .accessibilityLabel(value)
                        } else {
                            HStack(alignment: .firstTextBaseline, spacing: 5) {
                                if let valueSymbol {
                                    Image(systemName: valueSymbol)
                                        .font(glyphFont)
                                        .foregroundStyle(valueSymbolColor ?? valueColor)
                                        .accessibilityHidden(true)
                                }
                                Text(value).typeRole(.value)
                                    // A verb the row performs reads as a button.
                                    .fontWeight(resolvedAccessory == .action ? .medium : nil)
                            }
                        }
                    }
                    .foregroundStyle(valueColor)
                    .settingsLinePart(.value)
                }
                accessoryMark
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let detail {
                Text(detail)
                    .typeRole(.rowNote)
                    .foregroundStyle(detailColor)
                    .lineLimit(detailLines)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: detailLines == nil)
            }
            if let problem {
                Text(problem)
                    .typeRole(.rowNote)
                    .foregroundStyle(Theme.Palette.danger)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, InsetGroupMetrics.rowInset)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
        // A row is as tall as its text at the width it is given, whatever
        // height it is offered. A minimum-height frame alone gives way down
        // to 48 pt, so a column laid out a line short (a row above grew
        // while the page was mid-transition) took the line out of its last
        // two-line row and left that row's text hanging over its edge.
        .fixedSize(horizontal: false, vertical: true)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var accessoryMark: some View {
        if let symbol = resolvedAccessory.slotSymbol {
            // Every accessory is drawn in a glyph's box. The spinner is laid
            // over an undrawn glyph, so a row is the same height, and its
            // value on the same baseline, busy or not.
            Image(systemName: symbol)
                .font(glyphFont)
                .foregroundStyle(resolvedAccessory == .check ? Theme.Palette.ink : Theme.Palette.ink3)
                .opacity(resolvedAccessory.symbol == nil ? 0 : 1)
                .frame(minWidth: accessoryWidth, alignment: .trailing)
                .overlay(alignment: .trailing) {
                    if resolvedAccessory == .busy { ProgressView().controlSize(.small) }
                }
                .accessibilityHidden(true)
                .settingsLinePart(.accessory)
        }
    }
}

/// A row whose value is chosen in place: the name with a control on its line,
/// then one sentence under both, on the same 12 pt insets as every other row.
/// When the line is too narrow for the two (a portrait column) the control
/// drops under the name.
struct SettingsControlRow<Control: View>: View {
    let title: String
    var detail: String?
    var detailColor: Color = Theme.Palette.ink2
    @ViewBuilder var control: () -> Control

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SettingsLineLayout(alignment: .center, spacing: 12, stackSpacing: 8) {
                Text(title)
                    .typeRole(.rowLabel)
                    .foregroundStyle(Theme.Palette.ink)
                    .accessibilityHidden(true)
                    .settingsLinePart(.title)
                // The control is 44 pt tall to the finger; the part of that
                // above and below its drawn track lies in the row's padding.
                control()
                    .padding(.vertical, -SettingsSegmentedMetrics.hitOutset)
                    .settingsLinePart(.value)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let detail {
                Text(detail)
                    .typeRole(.rowNote)
                    .foregroundStyle(detailColor)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, InsetGroupMetrics.rowInset)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

enum SettingsSegmentedMetrics {
    /// Each segment's height to the finger and to assistive technologies.
    static let hitHeight: CGFloat = 44
    /// The drawn track is at least this tall, and grows with its labels. The
    /// segment reaches past it, above and below, by `hitOutset`.
    static let trackHeight: CGFloat = 32
    /// Between the track's edge and the thumb.
    static let thumbInset: CGFloat = 3
    /// Each label's inset from its segment's edges.
    static let labelInset: CGFloat = 12

    /// How far a segment's tap area reaches past the track, above and below.
    static var hitOutset: CGFloat { max(0, (hitHeight - trackHeight) / 2) }

    /// The width every segment takes: the widest label's, or an equal share of
    /// a narrower offer.
    static func segmentWidth(widest: CGFloat, count: Int, offered: CGFloat?) -> CGFloat {
        guard count > 0 else { return 0 }
        guard let offered, offered.isFinite else { return widest }
        return min(widest, max(0, offered / CGFloat(count)))
    }
}

/// The app's segmented control: equal segments on a quiet track, the chosen
/// one in semibold ink on a thumb that slides between them. Used where a row
/// offers a few fixed choices (the distance unit).
struct SettingsSegmented<Option: Hashable>: View {
    let options: [Option]
    @Binding var selection: Option
    let title: (Option) -> String
    var identifier: (Option) -> String? = { _ in nil }

    @Namespace private var thumb
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private typealias Metrics = SettingsSegmentedMetrics

    var body: some View {
        EqualWidthRow {
            ForEach(options, id: \.self) { option in
                let selected = option == selection
                Button { selection = option } label: {
                    // The semibold label reserves the width, so choosing a
                    // segment never changes the control's size.
                    Text(title(option))
                        .font(Theme.FontStyle.sans(13, weight: .semibold))
                        .hidden()
                        .overlay {
                            Text(title(option))
                                .font(Theme.FontStyle.sans(13, weight: selected ? .semibold : .regular))
                                .foregroundStyle(selected ? Theme.Palette.ink : Theme.Palette.ink2)
                        }
                        .lineLimit(1)
                        .padding(.horizontal, Metrics.labelInset)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, minHeight: Metrics.trackHeight)
                        .background {
                            if selected {
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(thumbFill)
                                    .shadow(color: .black.opacity(colorScheme == .dark ? 0 : 0.08), radius: 2, y: 1)
                                    .padding(.vertical, Metrics.thumbInset)
                                    .matchedGeometryEffect(id: "thumb", in: thumb)
                            }
                        }
                        // The segment itself is 44 pt tall: the track is drawn
                        // inside it, and the rest is room for the finger.
                        .padding(.vertical, Metrics.hitOutset)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier(identifier(option) ?? "")
            }
        }
        .padding(.horizontal, Metrics.thumbInset)
        .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Theme.Palette.ink.opacity(colorScheme == .dark ? 0.08 : 0.06))
                .padding(.vertical, Metrics.hitOutset)
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.24), value: selection)
        .sensoryFeedback(.selection, trigger: selection)
        .accessibilityElement(children: .contain)
    }

    /// Light, the thumb is the canvas lifted off the track; dark, a lighter ink wash.
    private var thumbFill: Color {
        colorScheme == .dark ? Theme.Palette.ink.opacity(0.18) : Theme.Palette.canvas
    }
}

/// One row of children, each as wide as the widest.
private struct EqualWidthRow: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let ideal = subviews.map { $0.sizeThatFits(.unspecified) }
        let width = SettingsSegmentedMetrics.segmentWidth(
            widest: ideal.map(\.width).max() ?? 0, count: subviews.count, offered: proposal.width)
        return CGSize(width: width * CGFloat(subviews.count), height: ideal.map(\.height).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard !subviews.isEmpty else { return }
        let width = bounds.width / CGFloat(subviews.count)
        for (index, subview) in subviews.enumerated() {
            subview.place(at: CGPoint(x: bounds.minX + CGFloat(index) * width, y: bounds.minY),
                          proposal: ProposedViewSize(width: width, height: bounds.height))
        }
    }
}

extension View {
    /// Pushes Settings onto this view's navigation stack while `isPresented`.
    /// Every tab applies it once, at its stack's root.
    func settingsDestination(isPresented: Binding<Bool>, tab: String, onSignOut: @escaping () -> Void) -> some View {
        navigationDestination(isPresented: isPresented) {
            SettingsView(onSignOut: onSignOut, tab: tab)
        }
        // So Settings knows, on its first frame, whether the bars are along
        // the top (the system draws its title) or on the side rail.
        .measuresPageBars()
    }
}

/// A tab's bar actions, with the account button always in the same slot:
/// the first item on iPhone Duo's side rail (directly under the status
/// items), and the trailing item of an iPhone's top bar. The tab's own
/// actions take the slots after it, so the same tap opens Settings on every
/// tab. Goes in one `ToolbarItemGroup(placement: .topBarTrailing)`.
struct TabBarActions<Actions: View>: View {
    let openSettings: () -> Void
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        if PageBars.shared.onSideRail {
            SettingsToolbarButton(action: openSettings)
            actions()
        } else {
            actions()
            SettingsToolbarButton(action: openSettings)
        }
    }
}

/// The account button a tab's bar carries: one tap to Settings.
struct SettingsToolbarButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label("Settings", systemImage: "person.crop.circle")
                .labelStyle(.iconOnly)
                .frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityIdentifier("open-settings")
    }
}

/// A page that always draws its own title (a sheet, a conversation): the bar
/// keeps the system's Back (on iPhone Duo, on the side rail) but draws no
/// title of its own, so the bar holds nothing and takes no room above the
/// page's title. A pushed page with a plain title uses `pageTitle(_:)`
/// instead (`Shared/PageTitle.swift`), which hands the title to the system
/// bar wherever there is one.
struct PageDrawnTitle: ViewModifier {
    let title: String

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar(removing: .title)
        } else {
            content
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1) } }
        }
    }
}

/// The Whoop connection: its state, what the connection gives Coach, and the
/// one action it allows. In one column that action comes last, as a
/// destructive action does in iOS Settings; across the fold what Coach reads
/// is the right page and the action ends the left.
struct WhoopConnectionPage: View {
    var body: some View {
        SettingsPage(title: "Whoop") {
            WhoopConnectorCard { SettingsAside(onOwnPage: false) { WhoopProvidesGroup() } }
        } aside: {
            SettingsAside(onOwnPage: true) { WhoopProvidesGroup() }
        }
    }
}

/// What a connected Whoop gives Coach: how recent its data is, what is read,
/// and whether it is the main device (and what that means).
struct WhoopProvidesGroup: View {
    @Environment(\.api) private var api
    @State private var devices: ConnectedDevices?

    var body: some View {
        let facts = WhoopFacts(devices: devices)
        SettingsNotedGroup(title: "What Coach reads", note: facts.mainNote) {
            SettingsRow(title: "Latest data", value: facts.latest)
                .accessibilityIdentifier("whoop-latest-data")
            InsetGroupDivider()
            SettingsRow(title: "From Whoop", detail: WhoopFacts.reads)
            if let role = facts.role {
                InsetGroupDivider()
                SettingsRow(title: "Role", value: role)
                    .accessibilityIdentifier("whoop-role")
            }
        }
        .task { await load() }
        .onReceive(NotificationCenter.default.publisher(for: .coachDataDidSync)) { _ in Task { await load() } }
        .onReceive(NotificationCenter.default.publisher(for: .coachDevicesDidChange)) { _ in Task { await load() } }
    }

    @MainActor
    private func load() async {
        if let latest = try? await DevicesService(api: api).load() { devices = latest }
    }
}

/// The words on the Whoop page about what the connection provides.
struct WhoopFacts: Equatable {
    /// "Dec 7", "None yet", or a dash until the devices have loaded.
    let latest: String
    /// "Main device" or "Adds workouts"; nil until known or when not connected.
    let role: String?
    /// What "Main" means, in this account's terms.
    let mainNote: String

    static let reads = "Recovery, sleep, HRV, resting heart rate, strain and workouts"

    init(devices: ConnectedDevices?, calendar: Calendar = .current, locale: Locale = .current) {
        let whoop = devices?.device(ConnectedDevice.whoopID)
        if devices == nil {
            latest = "—"
        } else {
            latest = whoop?.lastDataDate.flatMap { DevicesPresentation.shortDate($0, calendar: calendar, locale: locale) }
                ?? "None yet"
        }
        let what = "Your main device supplies sleep, recovery, HRV, resting heart rate and strain. Other devices add workouts."
        guard let devices, let whoop, whoop.connected else {
            role = nil
            mainNote = what
            return
        }
        role = whoop.isMain ? "Main device" : "Adds workouts"
        if whoop.isMain {
            mainNote = what
        } else if let main = DevicesPresentation.mainLabel(devices) {
            mainNote = "\(main) is your main device, so Whoop only adds workouts. Change it under Main device in Settings."
        } else {
            mainNote = what + " Choose yours under Main device in Settings."
        }
    }
}
