import SwiftUI

/// Only a current, nonempty analysis of current readings can lead Today.
/// Older advice stays available separately, never as today's next action.
struct TodayBriefContent {
    /// What Today shows for the brief. Everything but `.current` is one compact row.
    enum Mode: Equatable {
        case current
        case fallback
        case writing
        case unavailable
    }

    let current: DashboardPayload.AIInsight?
    let previous: DashboardPayload.AIInsight?
    let isFallback: Bool
    let isRefreshing: Bool

    init(insight: DashboardPayload.AIInsight?, isFallback: Bool, isRefreshing: Bool = false) {
        let available = insight.flatMap { value in
            value.text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? value : nil
        }
        self.isFallback = isFallback
        self.isRefreshing = isRefreshing
        current = !isFallback && available?.isCurrent == true ? available : nil
        previous = current == nil ? available : nil
    }

    var mode: Mode {
        if current != nil { return .current }
        if isFallback { return .fallback }
        return isRefreshing ? .writing : .unavailable
    }

    /// A current brief leads Today; otherwise the readings do.
    var leadsToday: Bool { mode == .current }

    /// A brief being written sits under the header, above the readings, so it is
    /// visible and expands in place when it arrives. Other rows sit below them.
    var rowAboveReadings: Bool { mode == .writing }

    /// Only a brief that is genuinely being written is worth re-fetching for.
    var shouldPoll: Bool { mode == .writing }

    var message: String {
        switch mode {
        case .current: return "Your brief is ready."
        case .fallback: return "Today's readings haven't arrived."
        case .writing: return "Writing today's brief…"
        case .unavailable: return "Today's brief isn't available"
        }
    }

    var prompt: String {
        if isFallback {
            return "Help me understand my latest data and what is missing before suggesting today's training."
        }
        return current == nil
            ? "Review today's recovery, sleep and training. What should I focus on next, and why?"
            : AIInsightCardView.askCoachPrompt
    }
}
