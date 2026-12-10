import SwiftUI

extension Notification.Name {
    /// Opens a new Coach chat with the posted draft. The draft waits in the
    /// composer unless the post carries `CoachComposeRequest.sendsOnOpen`.
    static let coachComposeRequested = Notification.Name("com.georgenijo.coach.composeRequested")
}

struct CoachComposeRequest: Equatable {
    let id = UUID()
    let draft: String?

    /// `userInfo` for a post whose button already made the request ("Review
    /// with Coach"): the chat sends the draft as it opens.
    static let sendsOnOpen: [AnyHashable: Any] = [sendsOnOpenKey: true]
    private static let sendsOnOpenKey = "sendsOnOpen"

    static func sendsOnOpen(_ note: Notification) -> Bool {
        note.userInfo?[sendsOnOpenKey] as? Bool == true
    }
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
    /// The compose request whose draft its chat sends as it opens, until
    /// that chat claims it.
    var sendOnOpen: UUID?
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
