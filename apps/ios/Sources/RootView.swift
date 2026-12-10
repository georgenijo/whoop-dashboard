import SwiftUI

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
    /// Settings is open. Set it from any tab: the page is pushed onto that
    /// tab's own stack (see `settingsHost`), so it is one tap from everywhere
    /// and Back returns to where the person was.
    @State private var showsSettings = false
    /// The tab Settings was opened on, held while it is open so that switching
    /// tabs leaves the page where it was pushed.
    @State private var settingsTab: Tab?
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
        TabView(selection: $tab) {
            DashboardView(showsSettings: settings(on: .home), onSignOut: signOut)
                .tabItem { Label("Today", systemImage: "sun.max.fill") }
                .tag(Tab.home)
            CoachView(showsSettings: settings(on: .coach), onSignOut: signOut)
                .tabItem { Label("Coach", systemImage: "message.fill") }
                .tag(Tab.coach)
            ActivityView(showsSettings: settings(on: .activity), onSignOut: signOut)
                .tabItem { Label("Activity", systemImage: "chart.xyaxis.line") }
                .tag(Tab.activity)
            PlansView(showsSettings: settings(on: .plans), onSignOut: signOut)
                .tabItem { Label("Plans", systemImage: "dumbbell.fill") }
                .tag(Tab.plans)
        }
        .background { keyboardShortcuts }
        #if DEBUG
        .overlay(alignment: .topLeading) {
            if UIFixtures.isOn { MainThreadStallLabel() }
        }
        .overlay(alignment: .topTrailing) {
            if UIFixtures.isOn { UIProbeLabel() }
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
        .onChange(of: showsSettings) { _, shown in
            settingsTab = shown ? settingsHost : nil
        }
        .onReceive(NotificationCenter.default.publisher(for: .pushRouteRequested)) { _ in
            applyPendingPushRoute()
        }
        .onReceive(NotificationCenter.default.publisher(for: .coachComposeRequested)) { note in
            navigation.composeRequest = CoachComposeRequest(draft: note.object as? String)
            tab = .coach
        }
    }

    /// The tab whose stack holds Settings: the one it was opened on, or, before
    /// that is recorded, the one in front.
    private var settingsHost: Tab { settingsTab ?? tab }

    /// `showsSettings` as one tab sees it: true only on the tab hosting the page.
    private func settings(on host: Tab) -> Binding<Bool> {
        Binding(
            get: { showsSettings && settingsHost == host },
            set: { shown in
                if shown {
                    settingsTab = host
                    showsSettings = true
                } else if settingsHost == host {
                    showsSettings = false
                }
            })
    }

    private func signOut() {
        showsSettings = false
        onSignOut()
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

    /// Hardware-keyboard commands (iPad, and any iPhone with a keyboard).
    /// Holding ⌘ lists them in the system shortcut overlay by these titles.
    private var keyboardShortcuts: some View {
        Group {
            Button("Today") { tab = .home }.keyboardShortcut("1", modifiers: .command)
            Button("Coach") { tab = .coach }.keyboardShortcut("2", modifiers: .command)
            Button("Activity") { tab = .activity }.keyboardShortcut("3", modifiers: .command)
            Button("Plans") { tab = .plans }.keyboardShortcut("4", modifiers: .command)
            Button("New Chat") {
                navigation.composeRequest = CoachComposeRequest(draft: nil)
                tab = .coach
            }
            .keyboardShortcut("n", modifiers: .command)
            Button("Settings") { showsSettings = true }
            .keyboardShortcut(",", modifiers: .command)
        }
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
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
            showsSettings = true
        case nil:
            break
        }
    }
}
