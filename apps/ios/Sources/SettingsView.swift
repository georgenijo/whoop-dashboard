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
            case .notAsked: return "Not asked yet"
            case .unknown: return "Unknown"
            }
        }

        var detail: String {
            switch self {
            case .enabled: return "Coach can notify you when an answer finishes in the background."
            case .disabled: return "Turned off in iOS Settings. Coach cannot notify you."
            case .notAsked: return "Coach will ask the next time it needs to notify you."
            case .unknown: return "Checking notification permission."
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

    /// One sentence on how complete the synced data is.
    static func dataHealthSentence(missing: Int, window: Int, newest: String?) -> String {
        let newestText = newest.map { " Newest data is from \(DataHealthLogic.shortDate($0))." } ?? ""
        if missing == 0 { return "Nothing is missing from the last \(window) days." + newestText }
        return "\(missing) day\(missing == 1 ? " is" : "s are") missing from the last \(window) days." + newestText
    }

    static func dataHealthSentence(_ p: DataHealthPayload) -> String {
        dataHealthSentence(missing: DataHealthLogic.totalMissing(p), window: p.window, newest: p.latestDataDate)
    }
}

/// What the Settings rows say, as plain values so every state can be drawn.
struct SettingsSummary: Equatable {
    var whoop: WhoopConnectorStatus?
    /// Nil unless Garmin is known to be linked.
    var garmin: WhoopConnectorStatus?
    /// "Main: Whoop". Nil hides the Devices row (Multiple devices off or not loaded).
    var devices: String?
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
    var notifications = SettingsFormat.NotificationState.unknown
    var unit = DistanceUnitPreference.localeDefault()
    /// Nil hides the Data health row (feature off or not loaded).
    var dataHealth: String?
    /// Nil unless the server confirmed an admin.
    var features: String?
    var version = "—"
}

/// A provider's row under Provider keys: its state and one sentence.
struct ProviderSummary: Equatable, Identifiable {
    let provider: CoachModelProvider
    let health: CoachProviderHealth
    /// "Your key sk-ant-…abcd", "Using the shared key", or why it is broken.
    let detail: String

    var id: String { provider.rawValue }

    init(provider: CoachModelProvider, health: CoachProviderHealth, key: ProviderKeyState?) {
        self.provider = provider
        self.health = health
        guard health.isWorking else {
            detail = health.detail(provider)
            return
        }
        if let key, key.present {
            detail = key.masked.map { "Your key \($0)" } ?? "Your own key"
        } else if key?.fallbackAvailable == true {
            detail = "Using the shared key"
        } else {
            detail = health.detail(provider)
        }
    }
}

/// Settings, a page pushed from Today with the system's Back, on the text
/// edges of the pose it opens in.
struct SettingsView: View {
    var onSignOut: () -> Void

    @Environment(\.api) private var api
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var sizeClass

    @State private var confirmingSignOut = false
    @State private var isSyncing = false
    @State private var syncStatus: SyncStatus?
    @State private var summary = SettingsSummary(version: SettingsView.versionString)
    @State private var unitMessage: String?
    private let modelStore = CoachModelStore.shared
    @State private var showingModels = false
    @State private var whatsNew: WhatsNew?
    @State private var keys: [CoachModelProvider: ProviderKeyState] = [:]

    enum SyncStatus: Equatable {
        case ok(records: Int, at: Date)
        case skipped(at: Date)
        case error
    }

    var body: some View {
        GeometryReader { viewport in
            let fold = FoldGeometry.measure(viewport)
            let pane = PaneGeometry.resolve(fold: fold, isRegular: sizeClass == .regular)
            SettingsContent(
                summary: displayedSummary, syncDetail: syncDetail, isSyncing: isSyncing, unitMessage: unitMessage,
                pane: pane,
                unit: Binding(get: { summary.unit }, set: { next in Task { await saveUnit(next) } }),
                onSync: triggerSync,
                onOpenHealth: { open("x-apple-health://") },
                onOpenNotifications: { open(UIApplication.openSettingsURLString) },
                onOpenModel: { showingModels = true },
                onOpenWhatsNew: BuildNotes.bundled.map { notes in { whatsNew = .all(notes) } },
                onSignOut: { confirmingSignOut = true })
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .background(Theme.Palette.canvas)
        .modifier(PageDrawnTitle(title: "Settings"))
        .sheet(isPresented: $showingModels) { CoachModelSheet(store: modelStore) }
        .sheet(item: $whatsNew) { WhatsNewSheet(whatsNew: $0) }
        .trackScreen("settings", tab: "today")
        .task { await loadSummaries() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await refreshNotifications() } }
        }
        .onReceive(NotificationCenter.default.publisher(for: .coachSettingsDidChange)) { _ in
            Task { await loadSummaries() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .coachDevicesDidChange)) { _ in
            Task { await loadSummaries() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .coachFeatureFlagsDidChange)) { _ in
            Task { await loadFeatureFlags() }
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
        .tint(Theme.Palette.ink)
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
        result.modelProblem = health.isWorking ? nil : health.detail(selection.selectedOption.provider)
        result.providers = [CoachModelProvider.anthropic, .cursor].map {
            ProviderSummary(provider: $0, health: selection.health($0), key: keys[$0])
        }
        result.chatGPT = selection.health(.chatGPT)
        return result
    }

    private func open(_ string: String) {
        if let url = URL(string: string) { openURL(url) }
    }

    // MARK: Sync

    private var syncDetail: String {
        switch syncStatus {
        case let .ok(records, at): return "\(SettingsFormat.syncTime(at)), \(records) records updated"
        case let .skipped(at): return "\(SettingsFormat.syncTime(at)), already up to date"
        case .error: return "Couldn’t sync. Check your connection and Whoop status, then try again."
        case nil: return summary.lastSync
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

    /// Nil (the row hidden) when the server has Multiple devices off; a failed
    /// refresh leaves the row as it was.
    @MainActor
    private func loadDevices() async {
        do {
            summary.devices = try await DevicesService(api: api).load().map(DevicesPresentation.summary)
        } catch {}
    }

    @MainActor
    private func loadSummaries() async {
        async let notificationsTask: Void = refreshNotifications()
        async let connector: WhoopConnector? = try? WhoopConnectorService(api: api).fetch()
        async let garmin: GarminStatus? = try? api.get("/api/connectors/garmin", quietStatuses: [404])
        async let settings: InstructionSettings? = try? api.get("/api/settings")
        async let modelTask: Void = modelStore.load(api: api)
        async let anthropicKey: ProviderKeyState? = try? api.get("/api/me/anthropic-key")
        async let cursorKey: ProviderKeyState? = try? api.get("/api/me/cursor-key")
        async let health: DataHealthPayload? = try? DataHealthService(api: api).load(window: DataHealthLogic.defaultWindow)
        async let flagsTask: Void = loadFeatureFlags()

        if let whoop = await connector {
            summary.whoop = whoop.status
            summary.lastSync = whoop.lastSyncAt.flatMap(PlansPresentation.instant).map { SettingsFormat.syncTime($0) } ?? "No sync yet"
        }
        if let garmin = await garmin, garmin.status != .disconnected { summary.garmin = garmin.status } else { summary.garmin = nil }
        if let settings = await settings {
            summary.instructions = SettingsFormat.instructionsPreview(settings.systemPrompt)
            let unit = DistanceUnitPreference.effective(serverValue: settings.distanceUnit, isSet: settings.distanceUnitSet)
            summary.unit = unit
            DistanceUnitPreference.remember(unit)
            // Coach writes distances in the server's unit, so a unit chosen only by
            // the locale is saved once; otherwise the app would say miles and Coach km.
            if settings.distanceUnitSet == false, unit != CoachDistanceUnit(serverValue: settings.distanceUnit) {
                await saveUnit(unit, quiet: true)
            }
        }
        await loadDevices()
        await modelTask
        if let key = await anthropicKey { keys[.anthropic] = key }
        if let key = await cursorKey { keys[.cursor] = key }
        summary.dataHealth = await health.map(SettingsFormat.dataHealthSentence)
        await notificationsTask
        await flagsTask
    }

    @MainActor
    private func saveUnit(_ next: CoachDistanceUnit, quiet: Bool = false) async {
        let previous = summary.unit
        guard next != previous || quiet else { return }
        summary.unit = next
        unitMessage = nil
        do {
            let saved: InstructionSettings = try await api.post("/api/settings", body: DistanceUnitUpdate(distanceUnit: next.rawValue))
            summary.unit = CoachDistanceUnit(serverValue: saved.distanceUnit)
            DistanceUnitPreference.remember(summary.unit)
        } catch {
            if !quiet {
                summary.unit = previous
                unitMessage = "Couldn’t save your distance unit. Please try again."
            }
        }
    }

    /// Hides the Features row for non-admins (the server 404s them) and
    /// keeps the last known list on a transient failure.
    @MainActor
    private func loadFeatureFlags() async {
        do {
            let flags = try await FeatureFlagsService(api: api).load()
            summary.features = flags.map(FeatureFlagsPresentation.summary)
        } catch {
            if APIError.isCancellation(error) { return }
        }
    }

    @MainActor
    private func refreshNotifications() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        summary.notifications = SettingsFormat.NotificationState(settings.authorizationStatus)
    }

    static var versionString: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String
        let build = info?["CFBundleVersion"] as? String
        switch (short, build) {
        case let (s?, b?): return "\(s) (\(b))"
        case let (s?, nil): return s
        default: return "—"
        }
    }
}

/// `GET /api/connectors/garmin`; 404 while Garmin is off.
private struct GarminStatus: Decodable {
    let status: WhoopConnectorStatus
}

/// The Settings page, drawn from plain values so every pose can be rendered:
/// a title, then the groups. Each group is a section label over its rows on
/// one rounded surface, like iOS Settings, so the groups read apart. A row is
/// its name in semibold ink with an `ink2` sentence under it, and its value
/// on the trailing edge, in one column whether or not the row has a chevron.
///
/// - landscape: what is connected, the data and the units on the left page
///   (32…431), how Coach behaves, its provider keys and About on the right
///   (519…855);
/// - portrait: Connections and Coach in the upper page; Data and Units, and
///   the provider keys, About and Sign out in the lower, so no row touches
///   the fold band;
/// - folded: one column.
struct SettingsContent: View {
    let summary: SettingsSummary
    var syncDetail: String
    var isSyncing = false
    var unitMessage: String?
    let pane: PaneGeometry
    @Binding var unit: CoachDistanceUnit
    var onSync: () -> Void = {}
    var onOpenHealth: () -> Void = {}
    var onOpenNotifications: () -> Void = {}
    var onOpenModel: () -> Void = {}
    /// Opens this build's "What's new"; nil hides the row (no notes bundled).
    var onOpenWhatsNew: (() -> Void)?
    var onSignOut: () -> Void = {}

    /// Where the groups start: 110 under the top in the inner poses.
    private var groupsTop: CGFloat { pane.pose == .folded ? 24 : 110 - pane.titleTop - 41 }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("Settings")
                    .typeRole(.pageTitle)
                    .foregroundStyle(Theme.Palette.ink)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.leading, pane.leftPage.lowerBound)
                groups.padding(.top, groupsTop)
            }
            .padding(.top, pane.titleTop)
            .padding(.bottom, PaneGeometry.capsuleBottomInset)
            .frame(width: pane.size.width, alignment: .topLeading)
        }
        .scrollBounceBehavior(.basedOnSize)
        .environment(\.paneGeometry, pane)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.Palette.canvas)
    }

    /// Portrait's lower page starts 20 pt under the fold band.
    static func lowerPageTop(_ pane: PaneGeometry) -> CGFloat {
        (pane.band?.upperBound ?? 491) + 20
    }

    /// Where `groups` begins: under the title.
    private var groupsOrigin: CGFloat { pane.titleTop + 41 + groupsTop }

    @ViewBuilder
    private var groups: some View {
        let gap = InsetGroupMetrics.groupGap
        switch pane.pose {
        case .landscape:
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: gap) { connectionsGroup; dataGroup; unitsGroup }
                    .frame(width: pane.leftWidth, alignment: .topLeading)
                    .padding(.leading, pane.leftPage.lowerBound)
                VStack(alignment: .leading, spacing: gap) { coachGroup; providersGroup; aboutGroup; signOutGroup }
                    .frame(width: pane.rightWidth, alignment: .topLeading)
                    .padding(.leading, (pane.rightPage?.lowerBound ?? 0) - pane.leftPage.upperBound)
            }
        case .portrait:
            // Two pages, one each side of the fold band: nothing is drawn on it.
            ZStack(alignment: .topLeading) {
                columns(
                    leading: { connectionsGroup },
                    trailing: { coachGroup })
                columns(
                    leading: { dataGroup; unitsGroup },
                    trailing: { providersGroup; aboutGroup; signOutGroup })
                    .padding(.top, max(0, Self.lowerPageTop(pane) - groupsOrigin))
            }
            .padding(.leading, pane.leftPage.lowerBound)
            .padding(.trailing, pane.size.width - pane.leftPage.upperBound)
        case .folded:
            VStack(alignment: .leading, spacing: gap) {
                connectionsGroup; dataGroup; coachGroup; providersGroup; unitsGroup; aboutGroup; signOutGroup
            }
            .padding(.leading, pane.leftPage.lowerBound)
            .padding(.trailing, pane.size.width - pane.leftPage.upperBound)
        }
    }

    /// Portrait's two text columns.
    private func columns<Leading: View, Trailing: View>(
        @ViewBuilder leading: () -> Leading, @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        HStack(alignment: .top, spacing: PaneGeometry.columnGap) {
            VStack(alignment: .leading, spacing: InsetGroupMetrics.groupGap) { leading() }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            VStack(alignment: .leading, spacing: InsetGroupMetrics.groupGap) { trailing() }
                .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }

    private var connectionsGroup: some View { InsetGroup(title: "Connections") { connections } }
    private var dataGroup: some View { InsetGroup(title: "Data") { data } }
    private var unitsGroup: some View { InsetGroup(title: "Units") { unitRow } }
    private var coachGroup: some View { InsetGroup(title: "Coach") { coach } }

    private var aboutGroup: some View {
        InsetGroup(title: "About") {
            if let features = summary.features {
                NavigationLink { FeatureFlagsLoader() } label: {
                    SettingsRow(title: "Feature flags", detail: features, chevron: true)
                }
                .buttonStyle(MarginRowButtonStyle())
                InsetGroupDivider()
            }
            SettingsRow(title: "Version", value: summary.version)
            if let onOpenWhatsNew {
                InsetGroupDivider()
                Button(action: onOpenWhatsNew) {
                    SettingsRow(title: "What’s new", chevron: true)
                }
                .buttonStyle(MarginRowButtonStyle())
                .accessibilityIdentifier("settings-whats-new")
            }
            if let lab = BuildVariant.label(build: Bundle.main.infoDictionary?["CFBundleVersion"] as? String) {
                SettingsRow(title: "App", value: lab)
            }
        }
    }

    private var signOutGroup: some View {
        InsetGroup(title: nil) {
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
        Group {
            Button(role: .destructive, action: onSignOut) {
                SettingsRow(title: "Sign out", titleColor: Theme.Palette.danger)
            }
            .buttonStyle(MarginRowButtonStyle())
            .accessibilityIdentifier("settings-sign-out")
        }
    }

    @ViewBuilder
    private var connections: some View {
        if let devices = summary.devices {
            NavigationLink { DevicesView(isAdmin: summary.features != nil) } label: {
                SettingsRow(title: "Devices", detail: "Choose which device supplies your sleep and recovery",
                            value: devices, chevron: true)
            }
            .buttonStyle(MarginRowButtonStyle())
            .accessibilityIdentifier("settings-devices")
        }
        NavigationLink { WhoopConnectionPage() } label: {
            SettingsRow(title: "Whoop", detail: "Recovery, sleep, strain and workouts",
                        value: SettingsFormat.connectionLabel(summary.whoop), chevron: true)
        }
        .buttonStyle(MarginRowButtonStyle())
        if let garmin = summary.garmin {
            InsetGroupDivider()
            SettingsRow(title: "Garmin", detail: "Route, pace and laps for your runs",
                        value: SettingsFormat.connectionLabel(garmin))
        }
        InsetGroupDivider()
        Button(action: onOpenHealth) {
            SettingsRow(title: "Apple Health", detail: "Steps and workouts, read only",
                        value: "Manage", chevron: true)
        }
        .buttonStyle(MarginRowButtonStyle())
        .accessibilityHint("Opens the Health app")
    }

    @ViewBuilder
    private var data: some View {
        Button(action: onSync) {
            SettingsRow(title: "Sync now", detail: syncDetail, value: isSyncing ? "Syncing…" : nil)
        }
        .buttonStyle(MarginRowButtonStyle())
        .disabled(isSyncing)
        if let health = summary.dataHealth {
            InsetGroupDivider()
            NavigationLink { DataHealthView() } label: {
                SettingsRow(title: "Data health", detail: health, chevron: true)
            }
            .buttonStyle(MarginRowButtonStyle())
        }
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
            SettingsRow(title: "Model", detail: summary.modelDetail,
                        value: summary.model, chevron: true, problem: summary.modelProblem)
        }
        .buttonStyle(MarginRowButtonStyle())
        .accessibilityIdentifier("settings-model")
        .accessibilityHint("Opens model and reasoning choices")
        InsetGroupDivider()
        Button(action: onOpenNotifications) {
            SettingsRow(title: "Notifications", detail: summary.notifications.detail,
                        value: summary.notifications.label, chevron: true)
        }
        .buttonStyle(MarginRowButtonStyle())
        .accessibilityHint("Opens iOS Settings")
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
                                valueSymbol: row.health.symbol,
                                detailColor: row.health.isWorking ? Theme.Palette.ink2 : Theme.Palette.ink)
                }
                .buttonStyle(MarginRowButtonStyle())
                .accessibilityIdentifier("settings-provider-\(row.provider.rawValue.lowercased())")
            }
            if let health = summary.chatGPT {
                InsetGroupDivider()
                NavigationLink { ChatGPTConnectionSettings() } label: {
                    SettingsRow(title: "ChatGPT", detail: SettingsFormat.chatGPTDetail(health),
                                value: health == .notConfigured ? "Connect" : health.title,
                                chevron: true, valueColor: ProviderHealthLabel.color(health),
                                valueSymbol: health == .notConfigured ? nil : health.symbol,
                                detailColor: health.isWorking || health == .notConfigured ? Theme.Palette.ink2 : Theme.Palette.ink)
                }
                .buttonStyle(MarginRowButtonStyle())
                .accessibilityIdentifier("settings-provider-chatgpt")
            }
        }
    }

    /// The row is the menu: tapping it offers the two units.
    private var unitRow: some View {
        Menu {
            Picker("Distance", selection: $unit) {
                ForEach(CoachDistanceUnit.allCases) { unit in Text(unit.label).tag(unit) }
            }
        } label: {
            SettingsRow(title: "Distance", detail: unitMessage ?? "Used everywhere, including by Coach",
                        value: unit.label, chevron: true, accessory: .menu)
        }
        .buttonStyle(MarginRowButtonStyle())
        .accessibilityLabel("Distance")
        .accessibilityValue(unit.label)
        .accessibilityIdentifier("settings-distance")
    }
}

/// Where a row's trailing value and accessory go. Every row reserves the
/// accessory's width, chevron or not, so values line up in one column.
enum SettingsRowLayout {
    enum Accessory: Equatable {
        /// Opens a page.
        case chevron
        /// Opens a menu in place.
        case menu
        /// Nothing to open: the slot is left empty.
        case none

        var symbol: String? {
            switch self {
            case .chevron: return "chevron.right"
            case .menu: return "chevron.up.chevron.down"
            case .none: return nil
            }
        }
    }

    /// The accessory slot's width, the same for every row.
    static let accessoryWidth: CGFloat = 14
    /// Between the value and the slot.
    static let accessorySpacing: CGFloat = 8

    /// Distance from the row's trailing text edge to where its value ends.
    static func valueTrailingInset(_ accessory: Accessory) -> CGFloat {
        accessoryWidth + accessorySpacing
    }
}

/// One row on a group's surface: the name in semibold ink with the value and
/// an accessory slot on its line, then one sentence under it.
struct SettingsRow: View {
    let title: String
    var detail: String?
    var value: String?
    var chevron = false
    var titleColor: Color = Theme.Palette.ink
    var valueColor: Color = Theme.Palette.ink2
    var valueSymbol: String?
    var detailColor: Color = Theme.Palette.ink2
    var detailLines: Int?
    /// A red line under the detail: something is wrong and this row fixes it.
    var problem: String?
    /// Overrides what `chevron` implies.
    var accessory: SettingsRowLayout.Accessory?

    private var resolvedAccessory: SettingsRowLayout.Accessory { accessory ?? (chevron ? .chevron : .none) }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: SettingsRowLayout.accessorySpacing) {
                Text(title)
                    .typeRole(.rowLabel)
                    .foregroundStyle(titleColor)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let value, !value.isEmpty {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        if let valueSymbol {
                            Image(systemName: valueSymbol)
                                .font(.system(size: 13, weight: .semibold))
                                .accessibilityHidden(true)
                        }
                        Text(value)
                            .typeRole(.value)
                            .lineLimit(1)
                    }
                    .foregroundStyle(valueColor)
                    .layoutPriority(1)
                }
                Group {
                    if let symbol = resolvedAccessory.symbol {
                        Image(systemName: symbol)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Theme.Palette.ink3)
                    } else {
                        Color.clear.frame(height: 1)
                    }
                }
                .frame(width: SettingsRowLayout.accessoryWidth, alignment: .trailing)
                .accessibilityHidden(true)
            }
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
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// A pushed page that draws its own title: the bar keeps the system's Back
/// (on iPhone Duo, on the side rail) but draws no title of its own, so the
/// bar holds nothing and takes no room above the page's title.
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

/// Feature flags need the server list; loads it and hands it to the editor.
private struct FeatureFlagsLoader: View {
    @Environment(\.api) private var api
    @State private var flags: [FeatureFlag]?

    var body: some View {
        Group {
            if let flags { FeatureFlagsView(flags: flags) } else { ProgressView() }
        }
        .task { flags = (try? await FeatureFlagsService(api: api).load()) ?? nil }
    }
}

/// The Whoop connection: its state in a sentence and the one action it allows.
struct WhoopConnectionPage: View {
    var body: some View {
        ScrollView {
            WhoopConnectorCard()
                .padding(.horizontal, 20)
                .padding(.top, 12)
        }
        .background(Theme.Palette.canvas)
        .navigationTitle("Whoop")
        .navigationBarTitleDisplayMode(.inline)
    }
}
