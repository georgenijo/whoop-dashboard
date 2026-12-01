import SwiftUI

/// Trends hub entry for Year in Review. It asks `/api/ios/year` for the current
/// year and renders only on success, so a 404 (`YEAR_REVIEW` off) — or any
/// failure — leaves the hub exactly as it was. The probed review is handed to
/// the destination so opening it needs no second request.
struct YearReviewHubEntry: View {
    @Environment(\.api) private var api
    @State private var review: YearReviewPayload?
    /// Only the newest probe may commit, so a slow 200 can't restore the card
    /// after a newer 404.
    @State private var generation = 0

    var body: some View {
        Group {
            if let review {
                NavigationLink(value: TrendsRoute.yearReview(review)) {
                    HStack(spacing: Theme.Spacing.sm) {
                        Image(systemName: "calendar")
                            .font(.system(size: 17, weight: .regular))
                            .foregroundStyle(Theme.Palette.hrv)
                            .frame(width: 28)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Year in Review")
                                .font(Theme.FontStyle.sans(17, weight: .semibold))
                                .foregroundStyle(Theme.Palette.fg0)
                            Text(YearReviewFormat.hubSummary(review))
                                .font(Theme.FontStyle.mono(12))
                                .foregroundStyle(Theme.Palette.fg2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                        TrendsChevron()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .glassCard()
                }
                .buttonStyle(TrendsCardPressStyle())
                .accessibilityElement(children: .combine)
                .accessibilityHint("Opens details")
            } else {
                // A concrete zero-height view so `.task` always has something
                // to attach to before the first probe answers.
                Color.clear
                    .frame(height: 0)
                    .accessibilityHidden(true)
            }
        }
        .task { await probe() }
        .onReceive(NotificationCenter.default.publisher(for: .coachDataDidSync)) { _ in
            Task { await probe() }
        }
        // Re-probe when a feature flag is toggled in Settings, so a flag
        // turned off hides this entry without leaving the hub.
        .onReceive(NotificationCenter.default.publisher(for: .coachFeatureFlagsDidChange)) { _ in
            Task { await probe() }
        }
    }

    @MainActor
    private func probe() async {
        generation += 1
        let mine = generation
        do {
            let payload = try await YearReviewService(api: api).load(year: nil)
            guard mine == generation else { return }
            review = payload
        } catch {
            guard mine == generation, !Task.isCancelled, !APIError.isCancellation(error) else { return }
            // Feature off: hide. Other failures keep whatever was last shown.
            if YearReviewService.isDisabled(error) { review = nil }
        }
    }
}
