import Foundation

/// Which app this binary is. "Coach Lab" is the same source built under
/// bundle `com.georgenijo.coach.lab` with the `COACH_LAB` compile condition,
/// installed next to Coach to try flagged features. Lab-only behaviour hangs
/// off `isLab`; Coach never takes a lab branch.
enum BuildVariant {
    #if COACH_LAB
    static let isLab = true
    #else
    static let isLab = false
    #endif

    /// Feature flags a lab build forces on regardless of the server value.
    /// Server-side gates still apply to whatever the flag unlocks.
    static let labForcedFlags: Set<String> = ["MULTI_DEVICE"]

    /// The value a client should act on for a feature flag: the server's, except
    /// that Coach Lab forces `labForcedFlags` on.
    static func effectiveFlag(_ key: String, serverValue: Bool, isLab: Bool = BuildVariant.isLab) -> Bool {
        isLab && labForcedFlags.contains(key) ? true : serverValue
    }

    /// Unobtrusive label for Settings; nil in Coach.
    static func label(build: String?, isLab: Bool = BuildVariant.isLab) -> String? {
        guard isLab else { return nil }
        return "Coach Lab · build \(build ?? "—")"
    }

    /// Lab builds skip APNs: the server pushes with Coach's topic (its bundle
    /// ID), which APNs would reject for the lab bundle.
    static func registersForRemoteNotifications(isLab: Bool = BuildVariant.isLab) -> Bool { !isLab }
}
