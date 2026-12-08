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
/// opened are now Metric history. Health alerts, Health report and Data health
/// keep compiling against these until the Settings page hosts them.
enum TrendsRoute: Hashable {
    case metric(MetricKind)
    case healthAlerts(DateRange)
    case healthReport
    case dataHealth
}
