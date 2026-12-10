import SwiftUI

extension Notification.Name {
    /// Opens a new Coach draft. Posting never sends a message automatically.
    static let coachComposeRequested = Notification.Name("com.georgenijo.coach.composeRequested")
}

struct CoachComposeRequest: Equatable {
    let id = UUID()
    let draft: String?
}

/// Keeps a compose request until the lazily created Coach tab can consume it.
/// A transient notification alone can arrive before that tab is mounted.
@MainActor
@Observable
final class AppNavigation {
    var composeRequest: CoachComposeRequest?
    /// Set by a screen that wants Settings opened (the Coach sidebar's
    /// Settings row); the root view opens it and clears the flag.
    var settingsRequested = false
    nonisolated init() {}
}

private struct AppNavigationKey: EnvironmentKey {
    static let defaultValue = AppNavigation()
}

extension EnvironmentValues {
    var appNavigation: AppNavigation {
        get { self[AppNavigationKey.self] }
        set { self[AppNavigationKey.self] = newValue }
    }
}

/// Where the pages that left Activity still link to. The Trends hub, Weekly,
/// Training load and the other pages it listed are gone, and the charts they
/// opened are now Metric history.
enum TrendsRoute: Hashable {
    case metric(MetricKind)
}
