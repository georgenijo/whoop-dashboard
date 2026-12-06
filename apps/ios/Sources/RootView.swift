import SwiftUI

struct RootView: View {
    var onSignOut: () -> Void

    enum Tab: Hashable { case home, coach, activity, plans }
    @State private var tab: Tab = .home
    @State private var showsSettings = false
    @State private var navigation = AppNavigation()

    var body: some View {
        TabView(selection: $tab) {
            DashboardView(onOpenSettings: { showsSettings = true })
                .tabItem { Label("Today", systemImage: "sun.max") }
                .tag(Tab.home)
            CoachView()
                .tabItem { Label("Coach", systemImage: "bubble.left.and.bubble.right") }
                .tag(Tab.coach)
            ActivityView()
                .tabItem { Label("Activity", systemImage: "chart.xyaxis.line") }
                .tag(Tab.activity)
            PlansView()
                .tabItem { Label("Plans", systemImage: "figure.strengthtraining.traditional") }
                .tag(Tab.plans)
        }
        .background { keyboardShortcuts }
        .environment(\.appNavigation, navigation)
        .tint(Theme.Palette.accent)
        .background(Theme.Palette.bg0)
        .sheet(isPresented: $showsSettings) {
            SettingsView(onSignOut: {
                showsSettings = false
                onSignOut()
            })
            .pageSizedSheet()
        }
        .onAppear { applyPendingPushRoute() }
        .onReceive(NotificationCenter.default.publisher(for: .pushRouteRequested)) { _ in
            applyPendingPushRoute()
        }
        .onReceive(NotificationCenter.default.publisher(for: .coachComposeRequested)) { note in
            navigation.composeRequest = CoachComposeRequest(draft: note.object as? String)
            tab = .coach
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
            Button("Settings") { showsSettings = true }.keyboardShortcut(",", modifiers: .command)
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

/// Each analytical destination is created only when selected. Visiting Today
/// should not fetch and render every historical chart in the background.
struct ActivityView: View {
    typealias Section = ActivityHeader.Section
    @State private var section: Section = .trends
    // Each segment keeps its own window: Trends reads recent days, Progress
    // needs enough months for the monthly chart to say anything.
    @State private var trendsRange: DateRange = .d30
    @State private var statsRange: DateRange = .d90
    @State private var trendsPath: [TrendsRoute] = []

    var body: some View {
        VStack(spacing: 0) {
            ActivityHeader(
                section: $section,
                range: section == .progress ? $statsRange : $trendsRange,
                showsRange: section == .progress || trendsPath.isEmpty
            )
            Group {
                switch section {
                case .trends: TrendsView(range: $trendsRange, path: $trendsPath)
                case .progress: StatsView(range: $statsRange)
                case .workouts: NavigationStack { WorkoutsView() }
                }
            }
        }
        .background(Theme.Palette.bg0)
        .measuresFold()
    }
}

private extension View {
    /// On iPad a default form sheet is a narrow column, too tight for
    /// Settings' two sections side by side. Page sizing gives it the larger
    /// sheet; on iPhone sheets are full width either way.
    @ViewBuilder
    func pageSizedSheet() -> some View {
        if #available(iOS 18.0, *) {
            presentationSizing(.page)
        } else {
            self
        }
    }
}
