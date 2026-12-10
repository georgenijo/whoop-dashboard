import SwiftUI

extension Notification.Name {
    /// Opens a new Coach draft. Posting never sends a message automatically.
    static let coachComposeRequested = Notification.Name("com.georgenijo.coach.composeRequested")
}

struct CoachComposeRequest: Equatable {
    let id = UUID()
    let draft: String?
}

/// A page under Settings that something outside it (a tapped push) asks for.
enum SettingsRequest: Equatable {
    case whoop
}

/// Keeps a compose request until the lazily created Coach tab can consume it.
/// A transient notification alone can arrive before that tab is mounted.
@MainActor
@Observable
final class AppNavigation {
    var composeRequest: CoachComposeRequest?
    /// A page Settings should open on top of itself, kept until it does.
    var settingsRequest: SettingsRequest?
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
