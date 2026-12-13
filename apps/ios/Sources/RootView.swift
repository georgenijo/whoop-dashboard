import SwiftUI

/// Holds per-tab Settings presentation outside `RootView`'s `@State` so switching
/// tabs or opening Settings on one tab never invalidates the other three tabs.
@MainActor
@Observable
private final class RootTabSettingsModel {
    private var showsHome = false
    private var showsCoach = false
    private var showsActivity = false
    private var showsPlans = false
    @ObservationIgnored var onSignOutAction: () -> Void = {}

    func isShowing(on tab: RootView.Tab) -> Bool {
        switch tab {
        case .home: showsHome
        case .coach: showsCoach
        case .activity: showsActivity
        case .plans: showsPlans
        }
    }

    func setShowing(_ shown: Bool, on tab: RootView.Tab) {
        if shown {
            if tab != .home && showsHome { showsHome = false }
            if tab != .coach && showsCoach { showsCoach = false }
            if tab != .activity && showsActivity { showsActivity = false }
            if tab != .plans && showsPlans { showsPlans = false }
        }
        switch tab {
        case .home: if showsHome != shown { showsHome = shown }
        case .coach: if showsCoach != shown { showsCoach = shown }
        case .activity: if showsActivity != shown { showsActivity = shown }
        case .plans: if showsPlans != shown { showsPlans = shown }
        }
    }

    func closeAll() {
        if showsHome { showsHome = false }
        if showsCoach { showsCoach = false }
        if showsActivity { showsActivity = false }
        if showsPlans { showsPlans = false }
    }

    func binding(for tab: RootView.Tab) -> Binding<Bool> {
        Binding(
            get: { self.isShowing(on: tab) },
            set: { self.setShowing($0, on: tab) }
        )
    }

    func signOut() {
        closeAll()
        onSignOutAction()
    }
}

/// Equatable shell around each tab root so changing `RootView.tab` never
/// re-evaluates the other tabs' bodies via non-equatable closure/Binding captures.
private struct IsolatedTabHost<Content: View>: View, Equatable {
    let tab: RootView.Tab
    let settings: RootTabSettingsModel
    let content: (Binding<Bool>, @escaping () -> Void) -> Content

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.tab == rhs.tab && lhs.settings === rhs.settings
    }

    var body: some View {
        content(settings.binding(for: tab), settings.signOut)
    }
}

struct RootView: View {
    var onSignOut: () -> Void

    enum Tab: Hashable {
        case home, coach, activity, plans

        /// The tab's name in `ScreenTracker`.
        var telemetryName: String {
            switch self {
            case .home: "today"
            case .coach: "coach"
            case .activity: "activity"
            case .plans: "plans"
            }
        }
    }
    @State private var tab: Tab = .home
    @State private var settingsModel = RootTabSettingsModel()
    @State private var navigation = AppNavigation()
    @Environment(\.api) private var api
    /// "What do you wear?" for a new person (no main device yet).
    @State private var showsDeviceOnboarding = false
    /// Device onboarding is due but waits for the What's new sheet to close:
    /// SwiftUI presents one modal at a time and drops the second.
    @State private var deviceOnboardingPending = false
    /// This build's notes, shown once when it first opens.
    @State private var whatsNew: WhatsNew?

    var body: some View {
        let _ = { settingsModel.onSignOutAction = onSignOut }()
        TabView(selection: $tab) {
            IsolatedTabHost(tab: .home, settings: settingsModel) { shows, signOut in
                DashboardView(showsSettings: shows, onSignOut: signOut)
            }
            .equatable()
            .tabItem { Label("Today", systemImage: "sun.max.fill") }
            .tag(Tab.home)

            IsolatedTabHost(tab: .coach, settings: settingsModel) { shows, signOut in
                CoachView(showsSettings: shows, onSignOut: signOut)
            }
            .equatable()
            .tabItem { Label("Coach", systemImage: "message.fill") }
            .tag(Tab.coach)

            IsolatedTabHost(tab: .activity, settings: settingsModel) { shows, signOut in
                ActivityView(showsSettings: shows, onSignOut: signOut)
            }
            .equatable()
            .tabItem { Label("Activity", systemImage: "chart.xyaxis.line") }
            .tag(Tab.activity)

            IsolatedTabHost(tab: .plans, settings: settingsModel) { shows, signOut in
                PlansView(showsSettings: shows, onSignOut: signOut)
            }
            .equatable()
            .tabItem { Label("Plans", systemImage: "dumbbell.fill") }
            .tag(Tab.plans)
        }
        // Hardware-keyboard commands go to the window in front, not to every window.
        .focusedSceneValue(\.keyboardCommandTarget, KeyboardCommandTarget(perform: perform))
        #if DEBUG
        .overlay(alignment: .topLeading) {
            if UIFixtures.probesOn { MainThreadStallLabel() }
        }
        .overlay(alignment: .topTrailing) {
            if UIFixtures.probesOn { UIProbeLabel() }
        }
        .overlay(alignment: .top) {
            if UIFixtures.fpsProbeOn { FrameRateProbeOverlay() }
        }
        #endif
        .environment(\.appNavigation, navigation)
        .fullScreenCover(isPresented: $showsDeviceOnboarding) {
            DeviceOnboardingView(mode: onboardingMode) {
                showsDeviceOnboarding = false
                NotificationCenter.default.post(name: .coachDevicesDidChange, object: nil)
            }
            .environment(\.api, api)
        }
        .task { await checkDeviceOnboarding() }
        .tint(Theme.Palette.accent)
        .background(Theme.Palette.bg0)
        .onAppear {
            ScreenTracker.shared.select(tab: tab.telemetryName)
            applyPendingPushRoute()
            showWhatsNewIfUpdated()
        }
        .sheet(item: $whatsNew) { notes in
            WhatsNewSheet(whatsNew: notes)
                .onAppear { if let bundled = BuildNotes.bundled { WhatsNewMemory().markSeen(bundled) } }
        }
        .onChange(of: whatsNew == nil) { _, closed in
            guard closed, deviceOnboardingPending else { return }
            deviceOnboardingPending = false
            showsDeviceOnboarding = true
        }
        .onChange(of: tab) { _, new in ScreenTracker.shared.select(tab: new.telemetryName) }
        .onReceive(NotificationCenter.default.publisher(for: .pushRouteRequested)) { _ in
            applyPendingPushRoute()
        }
        .onReceive(NotificationCenter.default.publisher(for: .coachComposeRequested)) { note in
            let request = CoachComposeRequest(draft: note.object as? String)
            navigation.composeRequest = request
            ChatOpeningSend.requested = CoachComposeRequest.sendsOnOpen(note) ? request.id : nil
            tab = .coach
        }
    }

    private var onboardingMode: DeviceOnboardingMode {
        #if DEBUG || COACH_LAB
        if DemoSession.isActive { return .demo }
        #endif
        return .live
    }

    /// A person with no main device is asked what they wear, once, unless they
    /// chose "I’ll do this later". A failed load changes nothing.
    @MainActor
    private func checkDeviceOnboarding() async {
        guard let devices = try? await DevicesService(api: api).load() else { return }
        guard DevicesPresentation.needsOnboarding(devices, skipped: DeviceOnboardingState.skipped) else { return }
        if whatsNew == nil {
            showsDeviceOnboarding = true
        } else {
            deviceOnboardingPending = true
        }
    }

    /// A hardware-keyboard command (`KeyboardCommands`) arrived.
    private func perform(_ command: KeyboardCommand) {
        switch command {
        case .today: tab = .home
        case .coach: tab = .coach
        case .activity: tab = .activity
        case .plans: tab = .plans
        case .newChat:
            navigation.composeRequest = CoachComposeRequest(draft: nil)
            tab = .coach
        case .settings: settingsModel.setShowing(true, on: tab)
        }
    }

    /// The changes in this build that haven't been shown yet, once per update.
    /// Builds without notes (local, Verify) and UI-test runs show nothing.
    private func showWhatsNewIfUpdated() {
        guard whatsNew == nil, !showsDeviceOnboarding, WhatsNewMemory.launchSheetAllowed else { return }
        whatsNew = WhatsNew.onLaunch(BuildNotes.bundled, lastSeen: WhatsNewMemory().lastSeen)
    }

    /// A tapped push (#287) can arrive before this view exists (cold launch),
    /// so the route waits in `PushRouter` until we drain it here.
    private func applyPendingPushRoute() {
        switch PushRouter.shared.consume() {
        case .whoopReconnect:
            // The Whoop page has the Reconnect button; Settings opens it.
            navigation.settingsRequest = .whoop
            settingsModel.setShowing(true, on: tab)
        case nil:
            break
        }
    }
}

/// The hardware-keyboard commands (iPad, and any iPhone with a keyboard),
/// with the titles the ⌘ overlay and the menu bar list.
enum KeyboardCommand: CaseIterable {
    case today, coach, activity, plans, newChat, settings

    /// The four tabs, in tab order.
    static let tabs: [KeyboardCommand] = [.today, .coach, .activity, .plans]

    var title: String {
        switch self {
        case .today: "Today"
        case .coach: "Coach"
        case .activity: "Activity"
        case .plans: "Plans"
        case .newChat: "New Chat"
        case .settings: "Settings…"
        }
    }

    var key: KeyEquivalent {
        switch self {
        case .today: "1"
        case .coach: "2"
        case .activity: "3"
        case .plans: "4"
        case .newChat: "n"
        case .settings: ","
        }
    }
}

/// The window that takes a keyboard command: its `RootView` publishes one as
/// a focused scene value, so with two Coach windows open on iPad a shortcut
/// acts in the key window only, and on sign-in (no `RootView`) there is none.
struct KeyboardCommandTarget {
    let perform: (KeyboardCommand) -> Void
}

private struct KeyboardCommandTargetKey: FocusedValueKey {
    typealias Value = KeyboardCommandTarget
}

extension FocusedValues {
    var keyboardCommandTarget: KeyboardCommandTarget? {
        get { self[KeyboardCommandTargetKey.self] }
        set { self[KeyboardCommandTargetKey.self] = newValue }
    }
}

/// The app's keyboard shortcuts, as scene commands. They used to be invisible
/// buttons behind the tab view, which put a second "Today", "Coach",
/// "Activity", "Plans", "New Chat" and "Settings" in every screen's
/// accessibility tree (hiding them did not remove them). Scene commands live
/// in the system's menu instead: the ⌘ overlay still lists them, and
/// VoiceOver, Switch Control and UI automation meet only the real controls.
struct KeyboardCommands: Commands {
    /// The window in front, or nil when it has no tabs to act on (sign-in).
    @FocusedValue(\.keyboardCommandTarget) private var target

    var body: some Commands {
        // ⌘N has always been New Chat here, so it takes the system's New
        // Window item's place; a second window still opens from the Dock and
        // the app's window menu.
        CommandGroup(replacing: .newItem) { item(.newChat) }
        CommandGroup(replacing: .appSettings) { item(.settings) }
        CommandMenu("Go") {
            ForEach(KeyboardCommand.tabs, id: \.self) { item($0) }
        }
    }

    private func item(_ command: KeyboardCommand) -> some View {
        Button(command.title) { target?.perform(command) }
            .keyboardShortcut(command.key, modifiers: .command)
            .disabled(target == nil)
    }
}
