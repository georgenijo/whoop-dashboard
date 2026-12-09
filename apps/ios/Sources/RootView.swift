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
    @State private var showsSettings = false
    @State private var navigation = AppNavigation()
    @Environment(\.api) private var api
    /// "What do you wear?" for a new person (Multiple devices on, no main device).
    @State private var showsDeviceOnboarding = false

    var body: some View {
        TabView(selection: $tab) {
            DashboardView(showsSettings: $showsSettings, onSignOut: {
                showsSettings = false
                onSignOut()
            })
                .tabItem { Label("Today", systemImage: "sun.max.fill") }
                .tag(Tab.home)
            CoachView()
                .tabItem { Label("Coach", systemImage: "message.fill") }
                .tag(Tab.coach)
            ActivityView(onOpenSettings: {
                tab = .home
                showsSettings = true
            })
                .tabItem { Label("Activity", systemImage: "chart.xyaxis.line") }
                .tag(Tab.activity)
            PlansView()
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
            DeviceOnboardingView {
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
        }
        .onChange(of: tab) { _, new in ScreenTracker.shared.select(tab: new.telemetryName) }
        .onReceive(NotificationCenter.default.publisher(for: .pushRouteRequested)) { _ in
            applyPendingPushRoute()
        }
        .onReceive(NotificationCenter.default.publisher(for: .coachComposeRequested)) { note in
            navigation.composeRequest = CoachComposeRequest(draft: note.object as? String)
            tab = .coach
        }
    }

    /// A 404 means Multiple devices is off, so nothing changes. Otherwise a
    /// person with no main device is asked what they wear, once, unless they
    /// chose "I’ll do this later".
    @MainActor
    private func checkDeviceOnboarding() async {
        guard let devices = try? await DevicesService(api: api).load() else { return }
        if DevicesPresentation.needsOnboarding(devices, skipped: DeviceOnboardingState.skipped) {
            showsDeviceOnboarding = true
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
            Button("Settings") {
                tab = .home
                showsSettings = true
            }
            .keyboardShortcut(",", modifiers: .command)
        }
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
    }

    /// A tapped push (#287) can arrive before this view exists (cold launch),
    /// so the route waits in `PushRouter` until we drain it here.
    private func applyPendingPushRoute() {
        switch PushRouter.shared.consume() {
        case .whoopReconnect:
            // Settings hosts WhoopConnectorCard and its Reconnect button.
            tab = .home
            showsSettings = true
        case nil:
            break
        }
    }
}
