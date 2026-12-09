import SwiftUI
import UserNotifications

/// Pure text for the Settings rows, kept out of the view for tests.
enum SettingsFormat {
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
    var model: String?
    var notifications = SettingsFormat.NotificationState.unknown
    var unit = DistanceUnitPreference.localeDefault()
    /// Nil hides the Data health row (feature off or not loaded).
    var dataHealth: String?
    /// Nil unless the server confirmed an admin.
    var features: String?
    var version = "—"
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
                summary: summary, syncDetail: syncDetail, isSyncing: isSyncing, unitMessage: unitMessage,
                pane: pane,
                unit: Binding(get: { summary.unit }, set: { next in Task { await saveUnit(next) } }),
                onSync: triggerSync,
                onOpenHealth: { open("x-apple-health://") },
                onOpenNotifications: { open(UIApplication.openSettingsURLString) },
                onSignOut: { confirmingSignOut = true })
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .background(Theme.Palette.canvas)
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // The page draws its own title; the bar keeps the system's Back.
            ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1) }
        }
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
        .confirmationDialog("Sign out of Coach?", isPresented: $confirmingSignOut, titleVisibility: .visible) {
            Button("Sign out", role: .destructive) {
                ClientLogger.shared.lifecycle("signout")
                KeychainStore.deleteSessionToken()
                onSignOut()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("You’ll need to sign in with Apple again to use Coach.")
        }
        .tint(Theme.Palette.ink)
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
        async let selection: CoachModelSelection? = try? CoachModelSelectionService(api: api).load()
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
        if let selection = await selection {
            let effort = selection.supportedEfforts.isEmpty ? nil : selection.effectiveEffort.label
            summary.model = SettingsFormat.modelLabel(model: selection.triggerLabel, effort: effort)
        }
        await loadDevices()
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
/// a title, then groups of rows on the pose's text edges. A row is its name in
/// semibold ink, the value and a chevron on the trailing edge in `ink2` and
/// `ink3`, and one sentence under it in `ink2` across the full row, with 16 pt
/// under it. No rules, boxes, icons or section cards.
///
/// - landscape: what is connected, the data and the units on the left page
///   (32…431), how Coach behaves and About on the right (519…855), both ending
///   at about the same height;
/// - portrait: Connections and Coach in the upper page, Data and Units, and
///   About, in the lower, so no text touches the fold band;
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
    var onSignOut: () -> Void = {}

    /// Where the groups start: 110 under the top in the inner poses.
    private var groupsTop: CGFloat { pane.pose == .folded ? 26 : 110 - pane.titleTop - 41 }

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
        switch pane.pose {
        case .landscape:
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: 0) { connectionsGroup; dataGroup; unitsGroup }
                    .frame(width: pane.leftWidth, alignment: .topLeading)
                    .padding(.leading, pane.leftPage.lowerBound)
                VStack(alignment: .leading, spacing: 0) { coachGroup; aboutGroup; signOutGroup }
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
                    trailing: { aboutGroup; signOutGroup })
                    .padding(.top, max(0, Self.lowerPageTop(pane) - groupsOrigin))
            }
            .padding(.leading, pane.leftPage.lowerBound)
            .padding(.trailing, pane.size.width - pane.leftPage.upperBound)
        case .folded:
            VStack(alignment: .leading, spacing: 0) {
                connectionsGroup; dataGroup; coachGroup; unitsGroup; aboutGroup; signOutGroup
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
            VStack(alignment: .leading, spacing: 0) { leading() }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            VStack(alignment: .leading, spacing: 0) { trailing() }
                .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }

    private var connectionsGroup: some View { group("Connections") { connections } }
    private var dataGroup: some View { group("Data") { data } }
    private var unitsGroup: some View { group("Units") { unitRow } }
    private var coachGroup: some View { group("Coach") { coach } }

    private var aboutGroup: some View {
        group("About") {
            if let features = summary.features {
                NavigationLink { FeatureFlagsLoader() } label: {
                    SettingsRow(title: "Feature flags", detail: features, chevron: true)
                }
                .buttonStyle(MarginRowButtonStyle())
            }
            SettingsRow(title: "Version", value: summary.version)
            if let lab = BuildVariant.label(build: Bundle.main.infoDictionary?["CFBundleVersion"] as? String) {
                SettingsRow(title: "App", value: lab)
            }
        }
    }

    private var signOutGroup: some View {
        group(nil) {
            Button(role: .destructive, action: onSignOut) {
                SettingsRow(title: "Sign out")
            }
            .buttonStyle(MarginRowButtonStyle())
            .accessibilityIdentifier("settings-sign-out")
        }
    }

    /// A group's name in `ink2`, then its rows; 14 pt more between groups than
    /// the 16 under the last row.
    private func group<Rows: View>(_ title: String?, @ViewBuilder _ rows: () -> Rows) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let title {
                Text(title)
                    .typeRole(.sectionLabel)
                    .foregroundStyle(Theme.Palette.ink2)
                    .padding(.bottom, 8)
                    .accessibilityAddTraits(.isHeader)
            }
            rows()
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .padding(.bottom, 14)
    }

    @ViewBuilder
    private var connections: some View {
        if let devices = summary.devices {
            NavigationLink { DevicesView() } label: {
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
            SettingsRow(title: "Garmin", detail: "Route, pace and laps for your runs",
                        value: SettingsFormat.connectionLabel(garmin))
        }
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
                        detail: summary.instructions ?? "Tell Coach about your goals and constraints", chevron: true)
        }
        .buttonStyle(MarginRowButtonStyle())
        SettingsRow(title: "Model", detail: "Change it from the message box in any chat", value: summary.model)
        NavigationLink { ProviderKeysView() } label: {
            SettingsRow(title: "Provider keys", chevron: true)
        }
        .buttonStyle(MarginRowButtonStyle())
        Button(action: onOpenNotifications) {
            SettingsRow(title: "Notifications", detail: summary.notifications.detail,
                        value: summary.notifications.label, chevron: true)
        }
        .buttonStyle(MarginRowButtonStyle())
        .accessibilityHint("Opens iOS Settings")
    }

    /// The row is the menu: tapping it offers the two units.
    private var unitRow: some View {
        Menu {
            Picker("Distance", selection: $unit) {
                ForEach(CoachDistanceUnit.allCases) { unit in Text(unit.label).tag(unit) }
            }
        } label: {
            SettingsRow(title: "Distance", detail: unitMessage ?? "Used everywhere, including by Coach",
                        value: unit.label)
        }
        .buttonStyle(MarginRowButtonStyle())
        .accessibilityLabel("Distance")
        .accessibilityValue(unit.label)
        .accessibilityIdentifier("settings-distance")
    }
}

/// One row: the name in semibold ink, a value and chevron on the trailing
/// edge, one `ink2` sentence under it, 16 pt below. The chevron is drawn only
/// where the row goes somewhere.
struct SettingsRow: View {
    let title: String
    var detail: String?
    var value: String?
    var chevron = false

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                Text(title)
                    .typeRole(.rowLabel)
                    .foregroundStyle(Theme.Palette.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let value, !value.isEmpty {
                    Text(value)
                        .typeRole(.value)
                        .foregroundStyle(Theme.Palette.ink2)
                        .lineLimit(1)
                        .layoutPriority(1)
                }
                if chevron {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.Palette.ink3)
                        .accessibilityHidden(true)
                }
            }
            if let detail {
                Text(detail)
                    .typeRole(.rowNote)
                    .foregroundStyle(Theme.Palette.ink2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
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
